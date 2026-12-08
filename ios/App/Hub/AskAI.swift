import AVFoundation
import Foundation
import HubKit
import SwiftUI
import UIKit

/// The watch's Ask AI (cmf-watch-sdk sdk/examples/askai): a question said on the watch, written down here
/// (Dictation), asked of the AI picked on this page with the person's own API key (HubKit AskAI), and a short answer
/// back to the watch; read aloud here too if they like (to AirPods when they're in). The keys stay in the Keychain.
@MainActor @Observable final class AskAIService: WatchService {
    static let app = "Ask AI"

    var provider: AskAI.Provider {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: "ask-provider") }
    }
    var speak: Bool {
        didSet { UserDefaults.standard.set(speak, forKey: "ask-speak") }
    }
    /// Questions and answers lately (newest first), on this page.
    private(set) var history: [(q: String, a: String, by: String)] = []
    var working = false

    /// The conversation on the watch (a follow-up keeps it; the app opened afresh starts a new one).
    @ObservationIgnored private var turns: [AskAI.Turn] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let voice = AVSpeechSynthesizer()

    init() {
        provider = AskAI.Provider(rawValue: UserDefaults.standard.string(forKey: "ask-provider") ?? "") ?? .gemini
        speak = UserDefaults.standard.bool(forKey: "ask-speak")
    }

    func key(_ p: AskAI.Provider) -> String { Keychain.get("ai-key|\(p.rawValue)") ?? "" }
    func setKey(_ p: AskAI.Provider, _ k: String) {
        let k = k.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set("ai-key|\(p.rawValue)", k.isEmpty ? nil : k)
    }
    func model(_ p: AskAI.Provider) -> String { UserDefaults.standard.string(forKey: "ask-model-\(p.rawValue)") ?? p.model }
    func setModel(_ p: AskAI.Provider, _ m: String) {
        let m = m.trimmingCharacters(in: .whitespaces)
        UserDefaults.standard.set(m.isEmpty || m == p.model ? nil : m, forKey: "ask-model-\(p.rawValue)")
    }

    /// The AI that answers: the one picked, if it has a key.
    private var ready: Bool { !key(provider).isEmpty }

    func receive(_ m: Data) {
        guard let ask = AskProto.parse(m) else { return }
        switch ask {
        case .ready:
            send([AskProto.hello(ready ? provider.name : "")])
        case .new:
            turns = []
        case .stop:
            task?.cancel()
            voice.stopSpeaking(at: .immediate)
        case .question(let q):
            task?.cancel()
            task = Task { await answer(q, toWatch: true) }
        }
    }

    /// Ask the AI; the answer to the watch (`toWatch`), the page and, if on, the speaker.
    func answer(_ q: String, toWatch: Bool) async {
        let p = provider, k = key(p)
        guard !k.isEmpty else {
            if toWatch { send([AskProto.error("Add your \(p.name) API key in CMF Map \u{203a} Ask AI")]) }
            return
        }
        working = true
        // a search can take longer than the watch's wake keeps CMF Map running
        let bg = UIApplication.shared.beginBackgroundTask(withName: "ask-ai")
        defer {
            working = false
            UIApplication.shared.endBackgroundTask(bg)
        }
        if toWatch { send([AskProto.thinking]) }
        turns.append(.init(user: true, q))
        // the last few turns: enough for "and the Pro?", short enough to stay quick
        let context = Array(turns.suffix(7))
        let place = TimeZone.current.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? "the UK"
        let system = AskAI.instructions(place: place)
        do {
            var text = try await ask(p, key: k, system: system, turns: context, extras: true)
            text = AskAI.tidy(text)
            guard !Task.isCancelled else { return }
            turns.append(.init(user: false, text))
            history.insert((q, text, p.name), at: 0)
            if history.count > 20 { history.removeLast() }
            if toWatch { send(AskProto.answer(text)) }
            if speak { say(text) }
        } catch {
            if turns.last?.user == true { turns.removeLast() }
            guard !Task.isCancelled else { return }
            let why = (error as? AskAI.Failure)?.message ?? error.localizedDescription
            history.insert((q, "\u{26A0}\u{FE0E} " + why, p.name), at: 0)
            if toWatch { send([AskProto.error(why)]) }
        }
    }

    /// One request; refused as asked (a model without web search or that thinking setting), asked again plainly.
    private func ask(_ p: AskAI.Provider, key: String, system: String, turns: [AskAI.Turn], extras: Bool) async throws -> String {
        let req = AskAI.request(p, key: key, model: model(p), system: system, turns: turns, extras: extras)
        let (d, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code != 200 else { return try AskAI.text(p, from: d) }
        // web search or the thinking setting refused (Gemini's free tier has no web-search quota on some models: a
        // 429 for the search alone): asked again plainly
        if extras, code == 400 || code == 429 {
            return try await ask(p, key: key, system: system, turns: turns, extras: false)
        }
        if code == 401 || code == 403 { throw AskAI.Failure(message: "\(p.name) refused the API key: check it in CMF Map") }
        // the AI's own words for what went wrong
        var why = "error \(code)"
        do { _ = try AskAI.text(p, from: d) } catch let f as AskAI.Failure { why = f.message } catch {}
        throw AskAI.Failure(message: "\(p.name): \(why)")
    }

    private func say(_ text: String) {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? s.setActive(true)
        voice.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier.replacingOccurrences(of: "_", with: "-"))
            ?? AVSpeechSynthesisVoice(language: "en-GB")
        voice.speak(u)
    }

    private func send(_ msgs: [Data]) {
        Task { for m in msgs { try? await Hub.shared.send(Self.app, m) } }
    }
}

/// Ask AI's page: which AI, its key, and the last questions; a question can be typed here too.
struct AskAIPage: View {
    @State private var ai = Hub.shared.askAI
    @State private var key = ""
    @State private var model = ""
    @State private var question = ""

    var body: some View {
        PageScroll(title: "Ask AI") {
            aiCard
            askCard
            if !ai.history.isEmpty { historyCard }
        }
        .onAppear(perform: load)
    }

    private func load() {
        key = ai.key(ai.provider)
        model = ai.model(ai.provider)
    }

    private var aiCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The AI that answers").font(.headline)
            Text("On the watch: open Ask AI and say your question. The answer comes back short, made for the small screen.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("AI", selection: Binding(get: { ai.provider }, set: { ai.provider = $0; load() })) {
                ForEach(AskAI.Provider.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            SecureField("\(ai.provider.name) API key", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of: key) { _, k in ai.setKey(ai.provider, k) }
            Link("Get a \(ai.provider.name) API key", destination: ai.provider.keyPage).font(.caption)
            HStack {
                Text("Model").font(.subheadline).foregroundStyle(.secondary)
                TextField(ai.provider.model, text: $model)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: model) { _, m in ai.setModel(ai.provider, m) }
            }
            Toggle("Read answers aloud on the phone", isOn: $ai.speak)
            Text("Keys stay on this iPhone, in the Keychain. The AI searches the web for anything current. Each question is billed to your key by \(ai.provider.name).")
                .font(.caption).foregroundStyle(.secondary)
        }
        .glassCard()
    }

    private var askCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try it here").font(.headline)
            TextField("Tell me about iPhone 17", text: $question)
                .onSubmit(send)
                .submitLabel(.send)
            if ai.working { Working(text: "Thinking…") }
        }
        .glassCard()
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lately").font(.headline)
            ForEach(Array(ai.history.enumerated()), id: \.offset) { _, h in
                VStack(alignment: .leading, spacing: 4) {
                    Text(h.q).font(.subheadline.bold()).foregroundStyle(TDColor.text)
                    Text(h.a).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                    Text(h.by).font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .glassCard()
    }

    private func send() {
        let q = question.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        question = ""
        Task { await ai.answer(q, toWatch: false) }
    }
}

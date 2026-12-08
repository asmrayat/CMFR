import Foundation

/// The watch's Ask AI app (cmf-watch-sdk sdk/examples/askai/src/proto.rs): a question said on the watch, a short
/// answer back. Every message ≤ 128 bytes.
public enum AskProto {
    public enum Ask: Equatable, Sendable {
        case ready, new, stop, question(String)
    }

    public static func parse(_ m: Data) -> Ask? {
        let b = [UInt8](m)
        switch (b.first, b.count) {
        case (UInt8(ascii: "R"), 1): return .ready
        case (UInt8(ascii: "N"), 1): return .new
        case (UInt8(ascii: "S"), 1): return .stop
        case (UInt8(ascii: "Q"), 2...): return .question(String(decoding: b.dropFirst(), as: UTF8.self))
        default: return nil
        }
    }

    /// `A name`: the AI that answers ("" none set up).
    public static func hello(_ name: String) -> Data { Data("A".utf8) + utf8(name, 24) }
    public static let thinking = Data("W".utf8)
    public static func error(_ t: String) -> Data { Data("E".utf8) + utf8(t, 120) }

    /// `T k piece…` (120 bytes at most each, whole characters), then `D`.
    public static func answer(_ text: String) -> [Data] {
        var pieces: [Data] = [], cur = Data()
        for ch in text {
            let c = Data(String(ch).utf8)
            if cur.count + c.count > 120 { pieces.append(cur); cur = Data() }
            cur += c
        }
        if !cur.isEmpty { pieces.append(cur) }
        return pieces.prefix(11).enumerated().map { Data([UInt8(ascii: "T"), UInt8($0.offset)]) + $0.element }
            + [Data("D".utf8)]
    }
}

/// The AIs Ask AI can use, with the person's own API key: the request each takes and the text of its answer.
public enum AskAI {
    public enum Provider: String, CaseIterable, Identifiable, Sendable {
        case gemini, openai, claude
        public var id: String { rawValue }
        public var name: String {
            switch self {
            case .gemini: "Gemini"
            case .openai: "ChatGPT"
            case .claude: "Claude"
            }
        }
        /// A fast model that can search the web (changeable on the page).
        public var model: String {
            switch self {
            case .gemini: "gemini-3.6-flash"
            case .openai: "gpt-5.4-mini"
            case .claude: "claude-haiku-5-5"
            }
        }
        /// Tried in turn when the model asked for is busy or out of quota (the free tier's limits are per model).
        public var fallbacks: [String] {
            switch self {
            case .gemini: ["gemini-3.5-flash", "gemini-2.5-flash", "gemini-3.5-flash-lite"]
            case .openai: ["gpt-5.4-nano"]
            case .claude: []
            }
        }
        public var keyPage: URL {
            switch self {
            case .gemini: URL(string: "https://aistudio.google.com/apikey")!
            case .openai: URL(string: "https://platform.openai.com/api-keys")!
            case .claude: URL(string: "https://console.anthropic.com/settings/keys")!
            }
        }
    }

    public struct Turn: Equatable, Sendable {
        public var user: Bool, text: String
        public init(user: Bool, _ text: String) { self.user = user; self.text = text }
    }

    /// What every answer is held to: a few short sentences a watch shows at once, the answer first.
    public static func instructions(now: Date = .now, place: String) -> String {
        let day = DateFormatter()
        day.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        return """
        You answer questions spoken to a small round smartwatch. The screen fits about 30 words, so:
        - Give the direct answer in the first sentence: the fact, the number, the yes or no.
        - Then at most one more short sentence if it really helps. 30 words in all, at most.
        - "Tell me about X": what X is, and the one or two facts people most want to know.
        - Plain text only: no markdown, lists, headings, emoji, links or citations.
        - No greeting, no restating the question, no follow-up offers, no disclaimers.
        - For anything that changes (news, products, prices, sport, weather, opening times, people in office), \
        search the web and give the latest facts, with the date when it matters.
        - If you are not sure, say so in a few words rather than guess.
        - The question was spoken and written down by speech recognition: read past small mistakes.
        - Use the units and currency of where the person is.
        It is \(day.string(from: now)). The person is in \(place).
        """
    }

    /// The request for an answer. `search`: the AI may search the web (Gemini 3's free tier has no search: a 429);
    /// `tuned`: thinking kept to a minimum for speed (a model without that setting refuses it: a 400).
    public static func request(_ p: Provider, key: String, model: String, system: String, turns: [Turn],
                               search: Bool = true, tuned: Bool = true) -> URLRequest {
        var r: URLRequest
        var body: [String: Any]
        switch p {
        case .gemini:
            let m = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):generateContent")!)
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            // room for the thinking as well as the answer (an answer cut off by the thinking comes back empty)
            var config: [String: Any] = ["maxOutputTokens": 8192]
            // the least thinking: a short spoken question wants a quick answer, not long reasoning
            if tuned { config["thinkingConfig"] = ["thinkingLevel": "minimal"] }
            let contents: [[String: Any]] = turns.map { t -> [String: Any] in
                ["role": t.user ? "user" : "model", "parts": [["text": t.text]]]
            }
            body = ["systemInstruction": ["parts": [["text": system]]], "contents": contents, "generationConfig": config]
            if search { body["tools"] = [["google_search": [String: Any]()]] }
        case .openai:
            r = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let input: [[String: Any]] = turns.map { t -> [String: Any] in ["role": t.user ? "user" : "assistant", "content": t.text] }
            body = ["model": model, "instructions": system, "max_output_tokens": 8192, "input": input]
            if search { body["tools"] = [["type": "web_search"]] }
            if tuned { body["reasoning"] = ["effort": "low"] }
        case .claude:
            r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let messages: [[String: Any]] = turns.map { t -> [String: Any] in ["role": t.user ? "user" : "assistant", "content": t.text] }
            body = ["model": model, "max_tokens": 1024, "system": system, "messages": messages]
            if search { body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": 3]] }
        }
        r.httpMethod = "POST"
        r.timeoutInterval = 45
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return r
    }

    public struct Failure: Error, Equatable {
        public var message: String
        public init(message: String) { self.message = message }
    }

    /// The answer's text from a response body (its error's message thrown).
    public static func text(_ p: Provider, from data: Data) throws -> String {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(message: "The AI's answer could not be read")
        }
        if let e = j["error"] as? [String: Any] {
            throw Failure(message: (e["message"] as? String) ?? "The AI said no")
        }
        var out: [String] = []
        switch p {
        case .gemini:
            let parts = ((j["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            out = parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }
        case .openai:
            for item in j["output"] as? [[String: Any]] ?? [] where item["type"] as? String == "message" {
                for c in item["content"] as? [[String: Any]] ?? [] where c["type"] as? String == "output_text" {
                    if let t = c["text"] as? String { out.append(t) }
                }
            }
        case .claude:
            out = (j["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
        }
        let t = out.joined()
        if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Failure(message: "No answer came") }
        return t
    }

    /// For the watch: markdown, citation marks and links gone, one paragraph, at most `max` characters (cut after a
    /// sentence when there is one).
    public static func tidy(_ s: String, max: Int = 600) -> String {
        var t = s
        // [text](url) → text; [1] and 【…】 citation marks gone
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\[\d+(,\s*\d+)*\]|【[^】]*】"#, with: "", options: .regularExpression)
        // headings and bullets at line starts, emphasis marks
        t = t.replacingOccurrences(of: #"(?m)^\s*(#{1,6}\s+|[-*•]\s+|\d+[.)]\s+)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*\*|__|\*|`"#, with: "", options: .regularExpression)
        // one paragraph: a line break ends a sentence
        let lines = t.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        t = lines.map { l in [".", "!", "?", ":", ";"].contains(String(l.last ?? ".")) ? l : l + "." }.joined(separator: " ")
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+([.,;:!?])"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard t.count > max else { return t }
        let cut = String(t.prefix(max))
        if let end = cut.lastIndex(where: { ".!?".contains($0) }), cut.distance(from: cut.startIndex, to: end) > max / 2 {
            return String(cut[...end])
        }
        return cut.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}

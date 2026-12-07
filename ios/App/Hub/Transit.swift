import CoreLocation
import Foundation
import HubKit

// The watch's Transit app (cmf-watch-sdk sdk/examples/transit; hosts/transithost.py is the reference): London
// journeys from where the phone is to a saved place, from TfL's Journey Planner, and live departures at the first
// stop. Powered by TfL Open Data. Only the two positions (here, the place) go to TfL; the places stay on this phone.

/// A saved place (Home, Work…), kept on this phone only.
struct SavedPlace: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var detail: String
    var lat: Double
    var lon: Double
}

@MainActor @Observable final class TransitService: WatchService {
    static let app = "Transit"
    private static let placesKey = "transit-places"
    private static let keyKey = "tfl-app-key"

    /// In the watch's order (8 at most).
    private(set) var places: [SavedPlace] = []
    /// An optional TfL app key (api-portal.tfl.gov.uk): without one TfL allows fewer asks a minute.
    var appKey: String = UserDefaults.standard.string(forKey: TransitService.keyKey) ?? "" {
        didSet { UserDefaults.standard.set(appKey.trimmingCharacters(in: .whitespaces), forKey: Self.keyKey) }
    }
    /// The last routes planned (the page shows them), to `to`.
    private(set) var journeys: [TransitJourney] = []
    private(set) var to: String?
    private(set) var plannedAt: Date?
    var status: String?
    var working: String?
    /// The place the watch asked for last (`F` plans it again).
    private var target: Int?
    private var planning = false

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.placesKey),
           let p = try? JSONDecoder().decode([SavedPlace].self, from: d) {
            places = p
        }
    }

    // --- the saved places

    func add(_ p: SavedPlace) {
        guard places.count < 8 else { status = "8 places at most: remove one first"; return }
        places.append(p)
        changed()
    }

    func remove(_ p: SavedPlace) {
        places.removeAll { $0.id == p.id }
        changed()
    }

    func move(_ p: SavedPlace, by d: Int) {
        guard let i = places.firstIndex(of: p), places.indices.contains(i + d) else { return }
        places.swapAt(i, i + d)
        changed()
    }

    private func changed() {
        if let d = try? JSONEncoder().encode(places) { UserDefaults.standard.set(d, forKey: Self.placesKey) }
        // Transit open on the watch: it shows them at once (else nothing happens)
        Task { await sendPlaces() }
    }

    // --- the watch

    func receive(_ m: Data) {
        switch TransitProto.parse(m) {
        case .places:
            Task { await sendPlaces() }
        case .plan(let i):
            target = i
            Task { await plan(i, toWatch: true) }
        case .again:
            if let target { Task { await plan(target, toWatch: true) } }
        case .live(let i):
            Task { await live(i, toWatch: true) }
        case nil:
            break
        }
    }

    private func sendPlaces() async {
        try? await Hub.shared.send(Self.app, TransitProto.places(places.map(\.name)))
    }

    private func say(_ s: String, toWatch: Bool) async {
        status = s
        if toWatch { try? await Hub.shared.send(Self.app, TransitProto.status(s)) }
    }

    /// Routes from here to place `i`: to the watch, and on the page.
    func plan(_ i: Int, toWatch: Bool) async {
        guard places.indices.contains(i) else {
            await say("That place is gone: pick it again", toWatch: toWatch)
            return
        }
        guard !planning else { return }
        planning = true
        defer { planning = false; working = nil }
        let p = places[i]
        working = "Finding routes to \(p.name)…"
        // an answer at once: the watch asks again every few seconds till one comes
        await say("Finding routes\u{2026}", toWatch: toWatch)
        guard let here = await Hub.shared.nav.here() else {
            await say(Hub.shared.nav.locationProblem, toWatch: toWatch)
            return
        }
        let url = Tfl.journeyURL(from: (here.coordinate.latitude, here.coordinate.longitude), to: (p.lat, p.lon),
                                 key: appKey)
        guard let (data, code) = await get(url) else {
            await say("No internet: couldn't reach TfL", toWatch: toWatch)
            return
        }
        let js = code == 200 ? Tfl.journeys(data, to: p.name) : []
        guard !js.isEmpty else {
            let why = code == 429 ? "TfL is busy: try again in a minute"
                : Tfl.problem(data).map { "TfL: \($0)" } ?? "No routes (TfL plans in and around London)"
            await say(why, toWatch: toWatch)
            return
        }
        journeys = js
        departures = [:]
        status = nil
        to = p.name
        plannedAt = .now
        if toWatch {
            do {
                try await Hub.shared.send(Self.app, TransitProto.journeys(js, to: p.name))
            } catch {
                status = "Routes found, but the watch didn't take them"
                return
            }
        }
        // live departures at each route's first stop
        for k in js.indices.prefix(3) { await live(k, toWatch: toWatch) }
    }

    /// The next departures of route k's first ride from its stop.
    func live(_ k: Int, toWatch: Bool) async {
        guard journeys.indices.contains(k),
              let s = journeys[k].steps.firstIndex(where: { $0.kind != "W" && $0.stopId != nil && $0.lineId != nil }),
              let url = Tfl.arrivalsURL(stop: journeys[k].steps[s].stopId!, key: appKey) else {
            // nothing to look up (a walk only): still an answer, so the watch stops asking
            if toWatch { try? await Hub.shared.send(Self.app, TransitProto.status("")) }
            return
        }
        var secs: [Int] = []
        if let (data, code) = await get(url), code == 200 { secs = Tfl.departures(data, for: journeys[k].steps[s]) }
        departures[k] = secs.isEmpty ? nil : (s, secs, .now)
        // an empty list clears old times on the watch (and answers it)
        if toWatch { try? await Hub.shared.send(Self.app, TransitProto.live(option: k, step: s, secs: secs)) }
    }

    /// Live departures by route: the step, seconds, when asked (the page shows them).
    private(set) var departures: [Int: (step: Int, secs: [Int], at: Date)] = [:]

    private func get(_ url: URL) async -> (Data, Int)? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("CMF Map (watch transit)", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req) else { return nil }
        return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

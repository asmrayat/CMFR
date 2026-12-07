import CoreLocation
import Foundation
import HubKit

// The watch's Transit app (cmf-watch-sdk sdk/examples/transit; hosts/transithost.py is the reference): as
// Citymapper does it, from where the phone is to where you say (on the watch, by voice) or type (here), or to a
// saved place: the routes from TfL's Journey Planner and the next live departures at the first stop. Powered by
// TfL Open Data. Only the two positions go to TfL (and the words, to the place search); places stay on this phone.

/// A place to go: saved (Home, Work…), recent, or found by a search.
struct SavedPlace: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var detail: String
    var lat: Double
    var lon: Double

    func same(_ o: SavedPlace) -> Bool { abs(lat - o.lat) < 0.0003 && abs(lon - o.lon) < 0.0003 }
}

@MainActor @Observable final class TransitService: WatchService {
    static let app = "Transit"
    private static let placesKey = "transit-places"
    private static let recentKey = "transit-recent"
    private static let keyKey = "tfl-app-key"

    /// Saved places, in the watch's order.
    private(set) var places: [SavedPlace] = []
    /// The last places gone to that aren't saved (newest first).
    private(set) var recent: [SavedPlace] = []
    /// An optional TfL app key (api-portal.tfl.gov.uk): without one TfL allows fewer asks a minute.
    var appKey: String = UserDefaults.standard.string(forKey: TransitService.keyKey) ?? "" {
        didSet { UserDefaults.standard.set(appKey.trimmingCharacters(in: .whitespaces), forKey: Self.keyKey) }
    }
    /// The last routes planned (the page shows them too), to `to`.
    private(set) var journeys: [TransitJourney] = []
    private(set) var to: String?
    /// Live departures by route: the step, seconds, when asked.
    private(set) var departures: [Int: (step: Int, secs: [Int], at: Date)] = [:]
    var status: String?
    var working: String?

    /// The list the watch shows (its `J i` picks from it), and the place planned last (`F` plans it again).
    private var shown: [SavedPlace] = []
    private var target: SavedPlace?
    private var planning = false

    init() {
        places = Self.load(Self.placesKey)
        recent = Self.load(Self.recentKey)
    }

    private static func load(_ key: String) -> [SavedPlace] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([SavedPlace].self, from: $0) } ?? []
    }

    private static func store(_ p: [SavedPlace], _ key: String) {
        if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: key) }
    }

    // --- the saved places

    func add(_ p: SavedPlace) {
        guard places.count < 8 else { status = "8 saved places at most: remove one first"; return }
        places.append(p)
        recent.removeAll { $0.same(p) }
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
        Self.store(places, Self.placesKey)
        Self.store(recent, Self.recentKey)
        // Transit open on the watch: the new list at once (else nothing happens)
        Task { await sendWhereTo() }
    }

    /// Saved first, then recent ones, 8 in all.
    private var whereTo: [SavedPlace] { Array((places + recent).prefix(8)) }

    private func remember(_ p: SavedPlace) {
        guard !places.contains(where: { $0.same(p) }) else { return }
        recent.removeAll { $0.same(p) }
        recent.insert(p, at: 0)
        recent = Array(recent.prefix(4))
        Self.store(recent, Self.recentKey)
    }

    // --- the watch

    func receive(_ m: Data) {
        switch TransitProto.parse(m) {
        case .places:
            Task { await sendWhereTo() }
        case .search(let q):
            Task { _ = await search(q) }
        case .plan(let i):
            guard shown.indices.contains(i) else {
                Task { await say("That list is old: pick again") }
                return
            }
            Task { await plan(shown[i]) }
        case .again:
            if let target { Task { await plan(target) } }
        case .live(let i):
            Task { await live(i) }
        case nil:
            break
        }
    }

    private func send(_ msgs: [Data]) async {
        try? await Hub.shared.send(Self.app, msgs)
    }

    private func sendWhereTo() async {
        shown = whereTo
        await send(TransitProto.places("Where to?", shown.map { (name: $0.name, detail: "") }))
    }

    private func say(_ s: String) async {
        status = s
        await send([TransitProto.status(s)])
    }

    /// Places matching `q` near here; the watch gets them as its list (it asked, or it is open).
    func search(_ q: String) async -> [SavedPlace] {
        await say("Searching\u{2026}")
        let found = await Place.search(q).prefix(8).map {
            SavedPlace(name: $0.name, detail: $0.detail, lat: $0.lat, lon: $0.lon)
        }
        status = found.isEmpty ? "Nothing found for \u{201c}\(q)\u{201d}" : nil
        shown = Array(found)
        await send(TransitProto.places(q, shown.map { (name: $0.name, detail: $0.detail) }))
        if found.isEmpty { await send([TransitProto.status(status ?? "")]) }
        return Array(found)
    }

    /// Routes from here to `p`: on the page, and to the watch (it asked, or it is open: then it shows them).
    func plan(_ p: SavedPlace) async {
        guard !planning else { return }
        planning = true
        defer { planning = false; working = nil }
        target = p
        working = "Finding routes to \(p.name)…"
        // an answer at once: the watch asks again every few seconds till one comes
        await say("Finding routes\u{2026}")
        guard let here = await Hub.shared.nav.here() else {
            await say(Hub.shared.nav.locationProblem)
            return
        }
        let url = Tfl.journeyURL(from: (here.coordinate.latitude, here.coordinate.longitude), to: (p.lat, p.lon),
                                 key: appKey)
        guard let (data, code) = await get(url) else {
            await say("No internet: couldn't reach TfL")
            return
        }
        let js = code == 200 ? Tfl.journeys(data, to: p.name) : []
        guard !js.isEmpty else {
            let why = code == 429 ? "TfL is busy: try again in a minute"
                : Tfl.problem(data).map { "TfL: \($0)" } ?? "No routes (TfL plans in and around London)"
            await say(why)
            return
        }
        journeys = js
        departures = [:]
        to = p.name
        status = nil
        remember(p)
        await send(TransitProto.journeys(js, to: p.name))
        // the next departures at each route's first stop: the watch lists them under each route
        for k in js.indices { await live(k) }
    }

    /// The next departures of route k's first ride from its stop.
    func live(_ k: Int) async {
        guard journeys.indices.contains(k),
              let s = journeys[k].steps.firstIndex(where: { $0.kind != "W" && $0.stopId != nil && $0.lineId != nil }),
              let url = Tfl.arrivalsURL(stop: journeys[k].steps[s].stopId!, key: appKey) else {
            // nothing to look up (a walk only): still an answer, so the watch stops asking
            await send([TransitProto.status("")])
            return
        }
        var secs: [Int] = []
        if let (data, code) = await get(url), code == 200 { secs = Tfl.departures(data, for: journeys[k].steps[s]) }
        departures[k] = secs.isEmpty ? nil : (s, secs, .now)
        // an empty list clears old times on the watch (and answers it)
        await send([TransitProto.live(option: k, step: s, secs: secs)])
    }

    private func get(_ url: URL) async -> (Data, Int)? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("CMF Map (watch transit)", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req) else { return nil }
        return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

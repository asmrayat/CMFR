import CoreLocation
import Foundation
import HubKit

// The watch's Transit app (cmf-watch-sdk sdk/examples/transit; hosts/transithost.py is the reference): as
// Citymapper does it, from where the phone is to where you type or say (on the watch or here), or to a saved place,
// by train, bus or any: the routes from TfL's Journey Planner with the next live departures, and one route in full
// (its walks, line and platform, the next trains and where they go, every stop, where to get off). Powered by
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

/// A place a search found, with a station's line colours.
struct Found: Identifiable {
    let place: SavedPlace
    let colours: [String]
    var id: UUID { place.id }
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
    /// Live departures at each route's first stop (by route), and when they were asked.
    private(set) var departures: [Int: [TransitDeparture]] = [:]
    private(set) var departuresAt = Date.distantPast
    /// Train, bus or any: the last asked.
    var mode: TransitMode = .any
    /// Where routes start (nil: where the phone is), as Citymapper's Start.
    private(set) var origin: SavedPlace?
    var status: String?
    var working: String?

    /// The list the watch shows (its `J i` picks from it), and the place planned last (`F` plans it again).
    private var shown: [SavedPlace] = []
    /// the station suggested while typing on the watch (`J8`), the words it is for, line colours by station
    private var suggested: SavedPlace?
    private var suggestFor = ""
    private var lineColours: [String: [String]] = [:]
    private var target: SavedPlace?
    /// the route shown in full (on the watch, and on the page), its lines
    private(set) var detailOf: Int?
    private(set) var detailLines: [TransitLine] = []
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
        case .suggest(let q):
            Task { await suggest(q) }
        case .track(let i):
            Task { await track(i) }
        case .untrack:
            untrack()
        case .origin(let i):
            let p: SavedPlace? = switch i {
            case nil: nil
            case 8?: suggested
            case let i?: shown.indices.contains(i) ? shown[i] : nil
            }
            Task { await setOrigin(p) }
        case .plan(8, let mode):
            guard let suggested else {
                Task { await say("Type it again") }
                return
            }
            self.mode = mode
            Task { await plan(suggested) }
        case .plan(let i, let mode):
            guard shown.indices.contains(i) else {
                Task { await say("That list is old: pick again") }
                return
            }
            self.mode = mode
            Task { await plan(shown[i]) }
        case .again:
            if let target { Task { await plan(target) } }
        case .detail(let i):
            Task { await detail(i) }
        case nil:
            break
        }
    }

    private func send(_ msgs: [Data]) async {
        try? await Hub.shared.send(Self.app, msgs)
    }

    /// Routes start from `p` (nil: where the phone is): the watch shows it, with the places to go to again.
    func setOrigin(_ p: SavedPlace?) async {
        origin = p
        await sendWhereTo()
    }

    private func sendWhereTo() async {
        await send([TransitProto.origin(origin?.name)])
        shown = whereTo
        await send(TransitProto.places("Where to?", shown.map { (name: $0.name, detail: "", colours: []) }))
    }

    private func say(_ s: String) async {
        status = s
        await send([TransitProto.status(s)])
    }

    /// Stations first (as Citymapper: what was typed, partly, finds them; their lines' colours), then other places
    /// matching `q` near here; the watch gets them as its list (it asked, or it is open).
    func search(_ q: String) async -> [Found] {
        await say("Searching\u{2026}")
        let sts = await stations(q)
        var found = sts.prefix(5).map {
            Found(place: SavedPlace(name: $0.name, detail: $0.detail, lat: $0.lat, lon: $0.lon), colours: $0.colours)
        }
        for p in await Place.search(q) where found.count < 8 {
            let sp = SavedPlace(name: p.name, detail: p.detail, lat: p.lat, lon: p.lon)
            // a station found twice (by TfL and the map): once
            guard !found.contains(where: { $0.place.same(sp) || Tfl.norm($0.place.name) == Tfl.norm(sp.name) }) else { continue }
            found.append(Found(place: sp, colours: []))
        }
        status = found.isEmpty ? "Nothing found for \u{201c}\(q)\u{201d}" : nil
        shown = found.map(\.place)
        await send(TransitProto.places(q, found.map { (name: $0.place.name, detail: $0.place.detail, colours: $0.colours) }))
        if found.isEmpty { await send([TransitProto.status(status ?? "")]) }
        return found
    }

    /// The best station for the words typed so far on the watch (the newest words win).
    private func suggest(_ q: String) async {
        suggestFor = q
        let st = await stations(q, colours: 1).first.flatMap { (s: TransitStation) -> TransitStation? in
            let n = Tfl.norm(s.name), t = Tfl.norm(q)
            return n.hasPrefix(t) || n.contains(" " + t) ? s : nil
        }
        guard suggestFor == q else { return }
        suggested = st.map { SavedPlace(name: $0.name, detail: $0.detail, lat: $0.lat, lon: $0.lon) }
        await send([TransitProto.suggest(q, st)])
    }

    /// TfL's stations for `q`, best first (only those whose name has the words, unless none has), the first
    /// `colours` with their lines' colours.
    private func stations(_ q: String, colours: Int = 4) async -> [TransitStation] {
        guard let url = Tfl.stationSearchURL(q, key: appKey), let (data, code) = await get(url), code == 200 else { return [] }
        var all = Tfl.stations(data, typed: q)
        let t = Tfl.norm(q)
        let named = all.filter { Tfl.norm($0.name).contains(t) }
        all = named.isEmpty ? Array(all.prefix(2)) : named
        for k in all.indices.prefix(colours) {
            let id = all[k].id
            if lineColours[id] == nil, let url = Tfl.stopURL(id, key: appKey), let (d, c) = await get(url), c == 200 {
                lineColours[id] = Tfl.lineColours(d)
            }
            all[k].colours = lineColours[id] ?? []
        }
        return all
    }

    /// Routes from here to `p`: on the page, and to the watch (it asked, or it is open: then it shows them).
    func plan(_ p: SavedPlace) async {
        target = p
        // a newer ask while one is planned: it goes next (another place, or train instead of bus)
        guard !planning else { rerun = true; return }
        planning = true
        repeat {
            rerun = false
            if let t = target { await planOnce(t) }
        } while rerun
        planning = false
        working = nil
    }

    private var rerun = false

    private func planOnce(_ p: SavedPlace) async {
        working = "Finding routes to \(p.name)…"
        // an answer at once: the watch asks again every few seconds till one comes
        await say("Finding routes\u{2026}")
        // from the start picked, else from where the phone is
        let start: (Double, Double)
        if let origin {
            start = (origin.lat, origin.lon)
        } else {
            guard let here = await Hub.shared.nav.here() else {
                await say(Hub.shared.nav.locationProblem)
                return
            }
            start = (here.coordinate.latitude, here.coordinate.longitude)
        }
        let url = Tfl.journeyURL(from: start, to: (p.lat, p.lon), mode: mode, key: appKey)
        guard let (data, code) = await get(url) else {
            await say("No internet: couldn't reach TfL")
            return
        }
        let js = code == 200 ? Tfl.journeys(data, to: p.name) : []
        guard !js.isEmpty else {
            let why = code == 429 ? "TfL is busy: try again in a minute"
                : Tfl.problem(data).map { "TfL: \($0)" } ?? (mode == .any ? "No routes (TfL plans in and around London)"
                    : "No \(mode == .bus ? "bus" : "train") routes: try Any")
            await say(why)
            return
        }
        journeys = js
        departures = [:]
        detailOf = nil
        detailLines = []
        to = p.name
        status = nil
        remember(p)
        await send(TransitProto.journeys(js, to: p.name, mode: mode))
        // the next departures at each route's first stop: the watch lists them under each route
        for k in js.indices {
            guard let s = js[k].firstRide else { continue }
            let d = await liveDepartures(js[k].steps[s])
            departures[k] = d
            if !d.isEmpty { await send([TransitProto.live(option: k, secs: d.map(\.secs))]) }
        }
        departuresAt = .now
    }

    /// Live departures of a ride's line from its stop, the right way ([] when TfL has none).
    private func liveDepartures(_ s: TransitStep) async -> [TransitDeparture] {
        guard let stop = s.stopId, s.lineId != nil, let url = Tfl.arrivalsURL(stop: stop, key: appKey),
              let (data, code) = await get(url), code == 200 else { return [] }
        return Tfl.departures(data, for: s)
    }

    /// Route k in full, its departures fresh: to the watch, and on the page.
    func detail(_ k: Int) async {
        guard journeys.indices.contains(k) else {
            await say("Those routes are old: update them")
            return
        }
        let j = journeys[k]
        var deps: [Int: [TransitDeparture]] = [:]
        for (i, s) in j.steps.enumerated() where s.ride {
            deps[i] = await liveDepartures(s)
        }
        detailOf = k
        detailLines = TransitProto.lines(j, departures: deps)
        await send(TransitProto.detail(option: k, detailLines))
    }

    // --- a trip followed on the watch

    /// The trip followed: its stops (the page shows them too).
    private(set) var trip: [TripStop] = []
    private var follower: TripFollower?
    private var locator: TripLocator?

    /// Follow route k: its stops with their times to the watch (it works out where you are from them, with no
    /// signal), then the phone's position while it is sure of it (above ground, stations' Wi-Fi).
    func track(_ k: Int) async {
        guard journeys.indices.contains(k) else {
            await say("Those routes are old: update them")
            return
        }
        let j = journeys[k]
        // the stops' positions (for their times by distance, and to know where you are)
        var pos: [String: (lat: Double, lon: Double)] = [:]
        let ids = Array(Set(j.steps.filter(\.ride).flatMap(\.stopIds).filter { !$0.isEmpty }))
        for chunk in stride(from: 0, to: ids.count, by: 20).map({ Array(ids[$0..<min($0 + 20, ids.count)]) }) {
            if let url = Tfl.stopsURL(chunk, key: appKey), let (d, c) = await get(url), c == 200 {
                pos.merge(Tfl.positions(d)) { a, _ in a }
            }
        }
        // the first ride's platform, from its live departures
        var platforms: [Int: String] = [:]
        if let f = j.firstRide, j.steps[f].kind != "B", let p = departures[k]?.first?.platform, !p.isEmpty {
            platforms[f] = p
        }
        let stops = TransitTrip.stops(j, positions: pos, platforms: platforms)
        trip = stops
        follower = TripFollower(stops: stops)
        await send(TransitProto.trip(stops, to: to ?? stops.last?.name ?? ""))
        startLocator(until: (j.end ?? .now).addingTimeInterval(20 * 60))
    }

    /// The trip ended (on the watch): the position isn't needed any more.
    func untrack() {
        locator?.stop()
        locator = nil
        follower = nil
    }

    private func startLocator(until end: Date) {
        locator?.stop()
        let l = TripLocator { [weak self] loc in self?.fix(loc, end: end) }
        locator = l
        l.start()
    }

    private func fix(_ loc: CLLocation, end: Date) {
        if Date.now > end {
            untrack()
            return
        }
        guard var f = follower else { return }
        let j = f.fix(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, accuracy: loc.horizontalAccuracy)
        follower = f
        if let j { Task { await send([TransitProto.at(j)]) } }
    }

    private func get(_ url: URL) async -> (Data, Int)? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("CMF Map (watch transit)", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req) else { return nil }
        return (d, (r as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

/// The phone's position while a trip is followed (in the background too: the app keeps location for that).
@MainActor final class TripLocator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let onFix: @MainActor (CLLocation) -> Void

    init(_ onFix: @escaping @MainActor (CLLocation) -> Void) {
        self.onFix = onFix
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 15
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        Task { @MainActor in for x in l { self.onFix(x) } }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

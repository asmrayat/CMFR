import Foundation

// The watch's Transit app (cmf-watch-sdk sdk/examples/transit/src/model.rs has the protocol; hosts/transithost.py
// is the reference): London journeys to saved places, from TfL's Unified API (open data, "Powered by TfL Open
// Data"). Everything here is plain Foundation so `swift test` checks it on a Mac.

/// One step of a route as the watch shows it.
public struct TransitStep: Sendable, Equatable {
    /// W walk, B bus, T Tube, E Elizabeth line, O Overground, D DLR, R National Rail, M tram, X other
    public var kind: String
    /// the line's colour, RRGGBB
    public var colour: String
    /// the badge: a bus number, a line's name, a walk's minutes
    public var label: String
    public var mins: Int
    public var start: Date?
    public var title: String
    public var detail: String
    /// where live departures are asked for: the stop (a bus stop's own id when TfL gives it), the line, which way
    public var stopId: String?
    public var lineId: String?
    public var towards: String?
    /// the stop's own id was given: its departures all go this way
    public var ownStop: Bool
    /// TfL's way along the line ("Inbound", "Outbound"): a station's departures that go this way
    public var direction: String?
    public var end: Date?
    /// where it starts and ends (names as short as the watch needs), a bus stop's letter
    public var from: String
    public var to: String
    public var letter: String?
    /// the stops it calls at, the last one where to get off, and their TfL ids (same order; "" when unknown)
    public var stops: [String]
    public var stopIds: [String] = []
    /// where it starts and ends
    public var fromAt: (lat: Double, lon: Double)?
    public var toAt: (lat: Double, lon: Double)?

    public init(kind: String, colour: String, label: String, mins: Int, start: Date?, title: String, detail: String,
                stopId: String? = nil, lineId: String? = nil, towards: String? = nil, ownStop: Bool = false,
                direction: String? = nil, end: Date? = nil, from: String = "", to: String = "", letter: String? = nil,
                stops: [String] = []) {
        self.kind = kind; self.colour = colour; self.label = label; self.mins = mins; self.start = start
        self.title = title; self.detail = detail; self.stopId = stopId; self.lineId = lineId; self.towards = towards
        self.ownStop = ownStop; self.direction = direction; self.end = end; self.from = from; self.to = to
        self.letter = letter; self.stops = stops
    }

    public var ride: Bool { kind != "W" }

    public static func == (a: TransitStep, b: TransitStep) -> Bool {
        a.kind == b.kind && a.colour == b.colour && a.label == b.label && a.mins == b.mins && a.start == b.start
            && a.title == b.title && a.detail == b.detail && a.stopId == b.stopId && a.lineId == b.lineId
            && a.towards == b.towards && a.ownStop == b.ownStop && a.direction == b.direction && a.end == b.end
            && a.from == b.from && a.to == b.to && a.letter == b.letter && a.stops == b.stops && a.stopIds == b.stopIds
    }
}

public struct TransitJourney: Sendable, Equatable {
    public var mins: Int
    public var start: Date?
    public var end: Date?
    public var disrupted: Bool
    public var steps: [TransitStep]

    /// the first train or bus
    public var firstRide: Int? { steps.firstIndex(where: \.ride) }
}

/// One live departure at a stop.
public struct TransitDeparture: Sendable, Equatable {
    public var destination: String
    public var secs: Int
    /// "Westbound - Platform 2", or a bus stop's letter
    public var platform: String

    public init(destination: String, secs: Int, platform: String) {
        self.destination = destination; self.secs = secs; self.platform = platform
    }
}

/// Train, bus or any: what TfL may plan with.
public enum TransitMode: String, Sendable {
    case train = "t", bus = "b", any = "a"

    public var modes: String {
        switch self {
        case .train: "tube,overground,elizabeth-line,dlr,national-rail,tram,walking"
        case .bus: "bus,walking"
        case .any: Tfl.modes
        }
    }
}

/// One line of a route in full (model.rs styles: W walk, H ride, T note, N next departure, B get on, S stop,
/// X how many stops, G get off, A arrive).
public struct TransitLine: Sendable, Equatable {
    public var style: String
    public var colour: String
    public var text: String
    public var right: String
}

/// A station TfL's search found.
public struct TransitStation: Sendable, Equatable {
    public var id: String
    public var name: String
    public var lat: Double
    public var lon: Double
    /// "1", "2+3"; nil outside London's zones
    public var zone: String?
    public var modes: [String]
    /// its lines' colours (RRGGBB), once looked up
    public var colours: [String] = []

    /// "Zone 1", else what it is
    public var detail: String {
        if let zone { return "Zone \(zone)" }
        return modes.contains("national-rail") ? "Rail" : (modes.first?.capitalized ?? "")
    }
}

public enum Tfl {
    public static let modes = "tube,bus,walking,overground,elizabeth-line,dlr,national-rail,tram"
    public static let attribution = "Powered by TfL Open Data"
    static let london = TimeZone(identifier: "Europe/London")!

    public static func journeyURL(from a: (Double, Double), to b: (Double, Double), mode: TransitMode = .any,
                                  key: String?) -> URL {
        var c = URLComponents(string: String(format: "https://api.tfl.gov.uk/Journey/JourneyResults/%.5f,%.5f/to/%.5f,%.5f",
                                             a.0, a.1, b.0, b.1))!
        c.queryItems = [.init(name: "mode", value: mode.modes), .init(name: "journeyPreference", value: "leasttime"),
                        .init(name: "walkingSpeed", value: "average")]
        if let key, !key.isEmpty { c.queryItems!.append(.init(name: "app_key", value: key)) }
        return c.url!
    }

    public static func arrivalsURL(stop: String, key: String?) -> URL? {
        guard let id = stop.addingPercentEncoding(withAllowedCharacters: .alphanumerics), !id.isEmpty,
              var c = URLComponents(string: "https://api.tfl.gov.uk/StopPoint/\(id)/Arrivals") else { return nil }
        if let key, !key.isEmpty { c.queryItems = [.init(name: "app_key", value: key)] }
        return c.url
    }

    /// Stations by name, partly typed ("earl" finds Earl's Court).
    public static func stationSearchURL(_ q: String, key: String?) -> URL? {
        guard let t = q.trimmingCharacters(in: .whitespaces).addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              !t.isEmpty, var c = URLComponents(string: "https://api.tfl.gov.uk/StopPoint/Search/\(t)") else { return nil }
        c.queryItems = [.init(name: "modes", value: "tube,overground,elizabeth-line,dlr,national-rail,tram"),
                        .init(name: "maxResults", value: "12")]
        if let key, !key.isEmpty { c.queryItems!.append(.init(name: "app_key", value: key)) }
        return c.url
    }

    /// A stop's own details (its lines).
    public static func stopURL(_ id: String, key: String?) -> URL? {
        guard let i = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              var c = URLComponents(string: "https://api.tfl.gov.uk/StopPoint/\(i)") else { return nil }
        if let key, !key.isEmpty { c.queryItems = [.init(name: "app_key", value: key)] }
        return c.url
    }

    /// "Earl's Court" as typed: lower case, letters, digits and single spaces ("&" and "'" dropped).
    public static func norm(_ s: String) -> String {
        let kept = s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : ($0 == " " || $0 == "-" ? " " : "") }.joined()
        return kept.split(separator: " ").joined(separator: " ")
    }

    /// The stations a StopPoint search found, best first, as Citymapper ranks them: the name starting with what
    /// was typed, then a word in it starting so, then anywhere; London's (with a zone) before the rest.
    public static func stations(_ data: Data, typed: String) -> [TransitStation] {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ms = j["matches"] as? [[String: Any]] else { return [] }
        let q = norm(typed)
        let found: [(score: Int, at: Int, s: TransitStation)] = ms.enumerated().compactMap { k, m in
            guard let id = m["id"] as? String, let name = m["name"] as? String,
                  let lat = m["lat"] as? Double, let lon = m["lon"] as? Double else { return nil }
            let zone = (m["zone"] as? String).flatMap { $0.isEmpty || $0 == "NA" ? nil : $0 }
            let st = TransitStation(id: id, name: stationName(name), lat: lat, lon: lon, zone: zone,
                                    modes: (m["modes"] as? [String] ?? []).filter { $0 != "bus" })
            let n = norm(st.name)
            var score = 0
            if n.hasPrefix(q) {
                score = 300
            } else if n.contains(q), wordStarts(n, q) {
                score = 200
            } else if n.contains(q) {
                score = 100
            }
            if zone != nil { score += 40 }
            if st.modes.contains(where: { ["tube", "elizabeth-line", "overground", "dlr"].contains($0) }) { score += 10 }
            return (score, k, st)
        }
        return found.sorted { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }.map(\.s)
    }

    /// The best station for words partly typed: only a strong match (its name, or a word in it, starts so).
    public static func suggestion(_ data: Data, typed: String) -> TransitStation? {
        guard let best = stations(data, typed: typed).first else { return nil }
        let n = norm(best.name), q = norm(typed)
        guard !q.isEmpty, n.hasPrefix(q) || wordStarts(n, q) else { return nil }
        return best
    }

    /// A word in `n` starts with what was typed (from its first word on: "court" in "earls court").
    static func wordStarts(_ n: String, _ q: String) -> Bool {
        let words = n.split(separator: " ").map(String.init)
        for k in words.indices where words[k...].joined(separator: " ").hasPrefix(q) {
            return true
        }
        return false
    }

    /// A stop's train lines' colours (not its buses), from its details.
    public static func lineColours(_ data: Data) -> [String] {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groups = j["lineModeGroups"] as? [[String: Any]] else { return [] }
        var out: [String] = []
        for g in groups {
            guard let mode = g["modeName"] as? String, mode != "bus", mode != "coach",
                  let ids = g["lineIdentifier"] as? [String] else { continue }
            for id in ids {
                let c = colour(mode: mode, line: id)
                if !out.contains(c) { out.append(c) }
            }
        }
        return Array(out.prefix(4))
    }

    /// "Earl's Court Underground Station" → "Earl's Court".
    static func stationName(_ s: String) -> String {
        var t = short(s)
        for suffix in [" Overground Station", " Tram Stop", " Station"] where t.hasSuffix(suffix) {
            t = String(t.dropLast(suffix.count))
        }
        return t.replacingOccurrences(of: "  ", with: " ")
    }

    /// Several stops' details at once (their positions), 20 at most a call.
    public static func stopsURL(_ ids: [String], key: String?) -> URL? {
        let list = ids.filter { !$0.isEmpty }.prefix(20).compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }
        guard !list.isEmpty, var c = URLComponents(string: "https://api.tfl.gov.uk/StopPoint/\(list.joined(separator: ","))") else { return nil }
        if let key, !key.isEmpty { c.queryItems = [.init(name: "app_key", value: key)] }
        return c.url
    }

    /// Stops' positions by id, from a StopPoint answer (one stop, or several).
    public static func positions(_ data: Data) -> [String: (lat: Double, lon: Double)] {
        guard let j = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        let list = (j as? [[String: Any]]) ?? ((j as? [String: Any]).map { [$0] } ?? [])
        var out: [String: (lat: Double, lon: Double)] = [:]
        for p in list {
            guard let la = p["lat"] as? Double, let lo = p["lon"] as? Double else { continue }
            for k in ["naptanId", "id"] { if let id = p[k] as? String { out[id] = (la, lo) } }
        }
        return out
    }

    /// TfL's reason when it planned nothing (outside London, too far…), short.
    public static func problem(_ data: Data) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let m = j["message"] as? String, !m.isEmpty { return String(m.prefix(70)) }
        return nil
    }

    /// The routes in a JourneyResults answer (5 at most), the last walk ending at `to`.
    public static func journeys(_ data: Data, to name: String) -> [TransitJourney] {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let js = j["journeys"] as? [[String: Any]] else { return [] }
        return js.prefix(5).map { journey($0, to: name) }
    }

    static func journey(_ jo: [String: Any], to name: String) -> TransitJourney {
        let legs = jo["legs"] as? [[String: Any]] ?? []
        let steps = legs.enumerated().map { k, l in
            step(l, next: k + 1 < legs.count ? legs[k + 1] : nil, last: k == legs.count - 1, to: name)
        }
        return TransitJourney(mins: int(jo["duration"]) ?? steps.reduce(0) { $0 + $1.mins },
                              start: date(jo["startDateTime"]), end: date(jo["arrivalDateTime"]),
                              disrupted: legs.contains { ($0["isDisrupted"] as? Bool) == true }, steps: steps)
    }

    static func step(_ l: [String: Any], next: [String: Any]?, last: Bool, to name: String) -> TransitStep {
        let mode = (l["mode"] as? [String: Any])?["id"] as? String ?? ""
        let mins = int(l["duration"]) ?? 0
        let ins = l["instruction"] as? [String: Any] ?? [:]
        let summary = ins["summary"] as? String ?? ""
        let detailed = (ins["detailed"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? summary
        let dep = l["departurePoint"] as? [String: Any] ?? [:]
        let arr = l["arrivalPoint"] as? [String: Any] ?? [:]
        let route = (l["routeOptions"] as? [[String: Any]])?.first ?? [:]
        let line = route["name"] as? String ?? ""
        let lineId = (route["lineIdentifier"] as? [String: Any])?["id"] as? String
        let towards = (route["directions"] as? [String])?.first.flatMap { $0.isEmpty ? nil : $0 }
        let stops = ((l["path"] as? [String: Any])?["stopPoints"] as? [Any])?.count ?? 0
        let to = short(arr["commonName"] as? String ?? "")
        let from = short(dep["commonName"] as? String ?? "")
        let start = date(l["departureTime"])
        let end = date(l["arrivalTime"])
        let direction = (route["direction"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let points = ((l["path"] as? [String: Any])?["stopPoints"] as? [[String: Any]] ?? []).filter { $0["name"] is String }
        let names = points.compactMap { ($0["name"] as? String).map { short($0) } }
        let ids = points.map { $0["id"] as? String ?? "" }
        let fromAt = (dep["lat"] as? Double).flatMap { la in (dep["lon"] as? Double).map { (lat: la, lon: $0) } }
        let toAt = (arr["lat"] as? Double).flatMap { la in (arr["lon"] as? Double).map { (lat: la, lon: $0) } }
        let k = kind(mode)
        let col = colour(mode: mode, line: lineId ?? line.lowercased())

        if k == "W" {
            let metres = int(l["distance"])
            let nextMode = ((next?["mode"] as? [String: Any])?["id"] as? String) ?? ""
            let letter = (next?["departurePoint"] as? [String: Any]).flatMap { letterOf($0) }
            let title: String
            var detail = to
            if last {
                title = "Walk to \(name)"
                detail = ""
            } else if nextMode == "bus", let letter {
                title = "Walk to stop \(letter)"
            } else {
                title = "Walk to \(to)"
                detail = ""
            }
            if let metres, metres > 0 {
                detail = detail.isEmpty ? "\(metres) m" : "\(detail) \u{b7} \(metres) m"
            }
            var w = TransitStep(kind: k, colour: col, label: "\(mins)", mins: mins, start: start, title: title,
                                detail: detail, end: end, from: from, to: last ? name : to)
            w.fromAt = fromAt
            w.toAt = toAt
            return w
        }
        let n = max(stops, 1)
        var detail = "Get off at \(to)"
        if stops > 0 { detail += " \u{b7} \(n) stop\(n == 1 ? "" : "s")" }
        var title = short(detailed)
        if k == "B", let letter = letterOf(dep) { title += " (stop \(letter))" }
        let own = (dep["individualStopId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let stop = own ?? (dep["naptanId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var r = TransitStep(kind: k, colour: col, label: label(mode: mode, line: line), mins: mins, start: start,
                            title: title, detail: detail, stopId: stop, lineId: lineId, towards: towards,
                            ownStop: own != nil, direction: direction, end: end, from: from, to: to,
                            letter: k == "B" ? letterOf(dep) : nil, stops: names.isEmpty ? [to] : names)
        r.stopIds = names.isEmpty ? [""] : ids
        r.fromAt = fromAt
        r.toAt = toAt
        return r
    }

    /// Live departures of `step`'s line from its stop, the right way, soonest first (`max` at most).
    public static func departures(_ data: Data, for step: TransitStep, max: Int = 4) -> [TransitDeparture] {
        guard let line = step.lineId,
              let a = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let towards = step.towards.map { firstWord(short($0)) }
        let way = step.direction?.lowercased()
        let ok = a.filter { p in
            guard (p["lineId"] as? String) == line else { return false }
            // a bus stop's own departures all go our way; at a station, those going the route's way (TfL's
            // direction), else those to where it says
            if step.ownStop { return true }
            if let way, let d = (p["direction"] as? String)?.lowercased(), !d.isEmpty { return d == way }
            guard let towards, let d = p["destinationName"] as? String else { return false }
            return firstWord(short(d)) == towards
        }
        return Array(ok.compactMap { p -> TransitDeparture? in
            guard let s = int(p["timeToStation"]), s >= 0 else { return nil }
            return TransitDeparture(destination: short(p["destinationName"] as? String ?? (p["towards"] as? String ?? "")),
                                    secs: s, platform: p["platformName"] as? String ?? "")
        }.sorted { $0.secs < $1.secs }.prefix(max))
    }

    // --- helpers

    static func int(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d.rounded()) }
        return nil
    }

    static func letterOf(_ p: [String: Any]) -> String? {
        for k in ["stopLetter", "platformName"] {
            if let s = p[k] as? String, (1...3).contains(s.count), !s.contains(" ") { return s }
        }
        return nil
    }

    static func firstWord(_ s: String) -> String {
        String(s.lowercased().split(separator: " ").first ?? "")
    }

    /// "2026-12-07T09:05:00", London time.
    static func date(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        let p = s.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        guard p.count >= 5 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = london
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: p[3], minute: p[4],
                                             second: p.count > 5 ? p[5] : 0))
    }

    /// Names as the watch has room for them.
    static func short(_ s: String) -> String {
        var t = s
        for suffix in [" Underground Station", " DLR Station", " Rail Station", " (London)", ", London", ", LONDON"] {
            t = t.replacingOccurrences(of: suffix, with: "")
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func kind(_ mode: String) -> String {
        switch mode {
        case "walking": "W"
        case "bus", "coach": "B"
        case "tube": "T"
        case "elizabeth-line": "E"
        case "overground": "O"
        case "dlr": "D"
        case "national-rail": "R"
        case "tram": "M"
        default: "X"
        }
    }

    static func label(mode: String, line: String) -> String {
        switch mode {
        case "tube":
            let l = line.lowercased()
            if l == "hammersmith & city" { return "H&C" }
            if l == "waterloo & city" { return "W&C" }
            return line
        case "elizabeth-line": return "Elizabeth"
        case "overground": return line.isEmpty ? "Overground" : line
        case "dlr": return "DLR"
        case "tram": return "Tram"
        case "national-rail": return line.isEmpty ? "Rail" : line
        default: return line.isEmpty ? mode.capitalized : line
        }
    }

    /// TfL's line colours (Northern's black lifted to show on the watch's black).
    public static func colour(mode: String, line: String) -> String {
        let lines: [String: String] = [
            "bakerloo": "B36305", "central": "E32017", "circle": "FFD300", "district": "00782A",
            "hammersmith-city": "F3A9BB", "jubilee": "A0A5A9", "metropolitan": "9B0056", "northern": "5A5A5A",
            "piccadilly": "003688", "victoria": "0098D4", "waterloo-city": "95CDBA", "elizabeth": "6950A1",
            "liberty": "61686B", "lioness": "FAA61A", "mildmay": "0077AD", "suffragette": "5BBD72",
            "weaver": "823A62", "windrush": "ED1B00",
        ]
        if let c = lines[line] { return c }
        switch mode {
        case "walking": return "8E8E93"
        case "bus", "coach": return "DC241F"
        case "elizabeth-line": return "6950A1"
        case "overground": return "EE7C0E"
        case "dlr": return "00A4A7"
        case "tram": return "5FB526"
        case "national-rail": return "4A6FD1"
        default: return "8E8E93"
        }
    }
}

/// One stop of a trip followed on the watch.
public struct TripStop: Sendable, Equatable {
    /// W walk to it, B get on there, S a stop passed, G get off there, A arrive
    public var kind: String
    public var colour: String
    public var at: Date
    public var name: String
    public var note: String
    public var lat: Double?
    public var lon: Double?

    public static func == (a: TripStop, b: TripStop) -> Bool {
        a.kind == b.kind && a.colour == b.colour && a.at == b.at && a.name == b.name && a.note == b.note
    }
}

/// Metres between two positions.
public func metres(_ a: (lat: Double, lon: Double), _ b: (lat: Double, lon: Double)) -> Double {
    let r = 6_371_000.0, p = Double.pi / 180
    let dl = (b.lat - a.lat) * p, dn = (b.lon - a.lon) * p
    let h = sin(dl / 2) * sin(dl / 2) + cos(a.lat * p) * cos(b.lat * p) * sin(dn / 2) * sin(dn / 2)
    return 2 * r * asin(min(1, sqrt(h)))
}

public enum TransitTrip {
    /// A route as stops to follow, Citymapper's way: each walk, where to get on (its platform or stop), every stop
    /// passed with when it is reached (the ride's time shared out by the distance between stops, as trains run;
    /// evenly when TfL gives no positions), where to get off, the arrival. 56 at most (long rides lose the stops
    /// passed first).
    public static func stops(_ j: TransitJourney, positions: [String: (lat: Double, lon: Double)],
                             platforms: [Int: String] = [:], max: Int = 56) -> [TripStop] {
        func build(passed: Bool) -> [TripStop] {
            var out: [TripStop] = []
            for (k, s) in j.steps.enumerated() {
                guard let start = s.start else { continue }
                if !s.ride {
                    guard s.mins > 0 || k == j.steps.count - 1 else { continue }
                    // (no position: where it goes is the next stop's)
                    out.append(TripStop(kind: "W", colour: s.colour, at: start, name: s.to, note: "Walk \(s.mins) min"))
                    continue
                }
                let end = s.end ?? start.addingTimeInterval(Double(s.mins * 60))
                var note = platforms[k] ?? ""
                if note.isEmpty, s.kind == "B", let l = s.letter { note = "Stop \(l) \u{b7} \(s.label)" }
                if note.isEmpty { note = s.towards.map { "\(s.label) to \(Tfl.short($0))" } ?? s.label }
                out.append(TripStop(kind: "B", colour: s.colour, at: start, name: s.from, note: note,
                                    lat: s.fromAt?.lat, lon: s.fromAt?.lon))
                // the stops' times: by distance from where it starts
                let at: [(lat: Double, lon: Double)?] = s.stopIds.map { positions[$0] }
                var cum: [Double] = []
                var total = 0.0
                var prev = s.fromAt
                var known = prev != nil
                for p in at {
                    if let a = prev, let b = p { total += metres(a, b) } else { known = false }
                    cum.append(total)
                    prev = p
                }
                let n = s.stops.count
                for (i, name) in s.stops.enumerated() {
                    let f = known && total > 0 && cum.count == n ? cum[i] / total : Double(i + 1) / Double(n)
                    let t = start.addingTimeInterval(end.timeIntervalSince(start) * f)
                    let last = i == n - 1
                    if !last && !passed { continue }
                    let p = i < at.count ? at[i] : nil
                    out.append(TripStop(kind: last ? "G" : "S", colour: s.colour, at: last ? end : t, name: name,
                                        note: "", lat: last ? (p?.lat ?? s.toAt?.lat) : p?.lat,
                                        lon: last ? (p?.lon ?? s.toAt?.lon) : p?.lon))
                }
            }
            if let end = j.end, let last = j.steps.last {
                out.append(TripStop(kind: "A", colour: "30D158", at: end, name: last.to, note: "",
                                    lat: last.toAt?.lat, lon: last.toAt?.lon))
            }
            return out
        }
        let all = build(passed: true)
        return all.count <= max ? all : Array(build(passed: false).prefix(max))
    }
}

/// Following a trip with the phone's position: the stop you are at, when it is close and sure, never back.
public struct TripFollower: Sendable {
    public let stops: [TripStop]
    /// the stop last said, and when
    public private(set) var last = -1
    private var saidAt = Date.distantPast

    public init(stops: [TripStop]) { self.stops = stops }

    /// A position: the stop to tell the watch you are at (nil: nothing new). Close means within 200 m (less where
    /// stops are near each other); a wait at a stop is said again each minute, so the times keep up with it.
    public mutating func fix(lat: Double, lon: Double, accuracy: Double, now: Date = .now) -> Int? {
        guard accuracy > 0, accuracy <= 150 else { return nil }
        var best: (i: Int, d: Double)?
        for (i, s) in stops.enumerated() where i >= max(last, 0) {
            guard let la = s.lat, let lo = s.lon else { continue }
            let d = metres((lat, lon), (la, lo))
            if d < (best?.d ?? .infinity) { best = (i, d) }
        }
        guard let b = best else { return nil }
        // within reach of it, and nearer it than its neighbours are to it
        var reach = 200.0
        for n in [b.i - 1, b.i + 1] where stops.indices.contains(n) {
            if let la = stops[n].lat, let lo = stops[n].lon, let a = stops[b.i].lat, let o = stops[b.i].lon {
                // (one place twice, as getting off and arriving: not a neighbour)
                let d = metres((la, lo), (a, o))
                if d > 50 { reach = min(reach, d / 2) }
            }
        }
        guard b.d <= reach else { return nil }
        if b.i > last || (b.i == last && now.timeIntervalSince(saidAt) >= 60) {
            last = b.i
            saidAt = now
            return b.i
        }
        return nil
    }
}

public enum TransitProto {
    public enum Ask: Equatable, Sendable {
        /// the saved and recent places
        case places
        /// a search for a place (the words typed or said on the watch)
        case search(String)
        /// the best station for the words typed so far
        case suggest(String)
        /// routes start from place i of the list shown (8: the station suggested); nil: from where you are
        case origin(Int?)
        /// follow route i (its stops, then where you are)
        case track(Int)
        /// the trip ended
        case untrack
        /// routes to place i of the list shown, by train, bus or any
        case plan(Int, TransitMode)
        /// the last routes again
        case again
        /// route i in full
        case detail(Int)
    }

    public static func parse(_ m: Data) -> Ask? {
        guard let t = m.first else { return nil }
        let rest = String(decoding: m.dropFirst(), as: UTF8.self)
        switch t {
        case UInt8(ascii: "R"): return .places
        case UInt8(ascii: "F"): return .again
        case UInt8(ascii: "O"): return Int(rest).map { .detail($0) }
        case UInt8(ascii: "J"):
            let f = rest.split(separator: "\t", omittingEmptySubsequences: false)
            guard let i = f.first.flatMap({ Int($0) }) else { return nil }
            return .plan(i, f.count > 1 ? TransitMode(rawValue: String(f[1])) ?? .any : .any)
        case UInt8(ascii: "Q"):
            let q = rest.trimmingCharacters(in: .whitespaces)
            return q.isEmpty ? nil : .search(q)
        case UInt8(ascii: "S"):
            return rest.isEmpty ? nil : .suggest(rest)
        case UInt8(ascii: "T"): return Int(rest).map { .track($0) }
        case UInt8(ascii: "U"): return .untrack
        case UInt8(ascii: "V"):
            return rest.isEmpty ? .origin(nil) : Int(rest).map { .origin($0) }
        default: return nil
        }
    }

    /// A text field: no tabs or line breaks, at most `n` bytes of whole characters.
    static func f(_ s: String, _ n: Int) -> Data {
        let clean = s.map { $0 == "\t" || $0.isNewline ? " " : String($0) }.joined()
        return utf8(clean, n)
    }

    static let tab = Data([9])

    /// A list for the watch to pick from: `title` ("Where to?", or what was searched for), then (name, detail,
    /// a station's line colours) each.
    public static func places(_ title: String, _ items: [(name: String, detail: String, colours: [String])]) -> [Data] {
        let items = Array(items.prefix(8))
        return [Data("P\(items.count)\t".utf8) + f(title, 31)] + items.enumerated().map { i, p in
            var m = Data("p\(i)\t".utf8) + f(p.name, 31)
            if !p.detail.isEmpty || !p.colours.isEmpty { m += tab + f(p.detail, 39) }
            if !p.colours.isEmpty { m += tab + Data(p.colours.prefix(4).joined(separator: ",").utf8) }
            return m
        }
    }

    /// The best station for `typed` (none: the chip goes).
    public static func suggest(_ typed: String, _ st: TransitStation?) -> Data {
        var m = Data("G".utf8) + f(typed, 39)
        if let st {
            m += tab + f(st.name, 31) + tab + f(st.detail, 39) + tab + Data(st.colours.prefix(4).joined(separator: ",").utf8)
        }
        return m
    }

    public static func status(_ s: String) -> Data { Data("E".utf8) + f(s, 71) }

    /// Where routes start (empty: where you are).
    public static func origin(_ name: String?) -> Data { Data("v".utf8) + f(name ?? "", 31) }

    /// Local minutes of the day (as the watch's clock, which the phone sets).
    public static func minute(_ d: Date?, in tz: TimeZone = .current) -> String {
        guard let d else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.hour, .minute], from: d)
        return "\((c.hour ?? 0) * 60 + (c.minute ?? 0))"
    }

    /// "08:05"
    public static func clock(_ d: Date?, in tz: TimeZone = .current) -> String {
        guard let d, let m = Int(minute(d, in: tz)) else { return "" }
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// `J`, then each route's `j` (its badges, when and where its first ride goes).
    public static func journeys(_ js: [TransitJourney], to: String, mode: TransitMode, tz: TimeZone = .current) -> [Data] {
        let js = Array(js.prefix(5))
        var out = [Data("J\(js.count)\t".utf8) + f(to, 31) + Data("\t\(mode.rawValue)".utf8)]
        for (i, j) in js.enumerated() {
            let first = j.firstRide.map { j.steps[$0] }
            var m = Data("j\(i)\t\(j.mins)\t\(minute(j.start, in: tz))\t\(minute(j.end, in: tz))\t\(minute(first?.start, in: tz))\t\(j.disrupted ? "d" : "")\t".utf8)
            m += f(first?.from ?? "", 27)
            // the badges: a walk under a minute (a change inside a station) is left out
            for s in j.steps.prefix(10) where !(s.kind == "W" && s.mins < 1) {
                let b = tab + Data("\(s.kind)\(s.colour)".utf8) + f(s.label, 11)
                if m.count + b.count > Rle.msgMax { break }
                m += b
            }
            out.append(m)
        }
        return out
    }

    /// Route `option`'s next departures at its first stop.
    public static func live(option: Int, secs: [Int]) -> Data {
        Data("l\(option)\t\(secs.prefix(3).map(String.init).joined(separator: ","))".utf8)
    }

    /// A route in full, Citymapper's way: each walk, then each ride's line and way, its platform or stop, the next
    /// departures and where they go, where to get on, every stop, where to get off; then the arrival. `departures`:
    /// by step. At most 64 lines (the stops of long rides go first).
    public static func lines(_ j: TransitJourney, departures: [Int: [TransitDeparture]], tz: TimeZone = .current) -> [TransitLine] {
        func build(stops: Bool) -> [TransitLine] {
            var out: [TransitLine] = []
            for (k, s) in j.steps.enumerated() {
                if !s.ride {
                    guard s.mins > 0 || k == j.steps.count - 1 else { continue }
                    out.append(.init(style: "W", colour: s.colour, text: s.title, right: "\(s.mins) min"))
                    if !s.detail.isEmpty { out.append(.init(style: "T", colour: s.colour, text: s.detail, right: "")) }
                    continue
                }
                let deps = departures[k] ?? []
                // the way: a station platform's ("Westbound - Platform 2" → Westbound), else where it goes
                let platform = deps.first?.platform ?? ""
                let way = platform.components(separatedBy: " - ").first.flatMap { $0.isEmpty || s.kind == "B" ? nil : $0 }
                let head = way.map { "\(s.label) \u{b7} \($0)" } ?? (s.towards.map { "\(s.label) to \(short($0))" } ?? s.title)
                out.append(.init(style: "H", colour: s.colour, text: head, right: clock(s.start, in: tz)))
                if s.kind == "B", let l = s.letter {
                    out.append(.init(style: "T", colour: s.colour, text: "Stop \(l), \(s.from)", right: ""))
                } else if !platform.isEmpty, s.kind != "B" {
                    out.append(.init(style: "T", colour: s.colour, text: platform, right: ""))
                }
                for d in deps.prefix(4) {
                    out.append(.init(style: "N", colour: s.colour, text: d.destination, right: "\(d.secs)"))
                }
                out.append(.init(style: "B", colour: s.colour, text: s.from, right: clock(s.start, in: tz)))
                let n = s.stops.count
                out.append(.init(style: "X", colour: s.colour, text: "\(n) stop\(n == 1 ? "" : "s") \u{b7} \(s.mins) min", right: ""))
                if stops {
                    for name in s.stops.dropLast() { out.append(.init(style: "S", colour: s.colour, text: name, right: "")) }
                }
                out.append(.init(style: "G", colour: s.colour, text: "Get off at \(s.to)", right: clock(s.end, in: tz)))
            }
            let to = j.steps.last?.to ?? ""
            out.append(.init(style: "A", colour: "30D158", text: to.isEmpty ? "Arrive" : "Arrive \(to)", right: clock(j.end, in: tz)))
            return out
        }
        let all = build(stops: true)
        return all.count <= 64 ? all : Array(build(stops: false).prefix(64))
    }

    static func short(_ s: String) -> String { Tfl.short(s) }

    /// Local seconds of the day (the watch's clock).
    public static func daySeconds(_ d: Date, in tz: TimeZone = .current) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.hour, .minute, .second], from: d)
        return (c.hour ?? 0) * 3600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
    }

    /// `K n to`, then the stops (`k j kind+colour at name note`).
    public static func trip(_ stops: [TripStop], to: String, tz: TimeZone = .current) -> [Data] {
        let stops = Array(stops.prefix(56))
        return [Data("K\(stops.count)\t".utf8) + f(to, 31)] + stops.enumerated().map { j, s in
            Data("k\(j)\t\(s.kind)\(s.colour)\t\(daySeconds(s.at, in: tz))\t".utf8) + f(s.name, 27) + tab + f(s.note, 27)
        }
    }

    /// You are at stop j now.
    public static func at(_ j: Int) -> Data { Data("Y\(j)".utf8) }

    /// `D i n`, then the lines (`d k style+colour text right`).
    public static func detail(option: Int, _ lines: [TransitLine]) -> [Data] {
        let lines = Array(lines.prefix(64))
        return [Data("D\(option)\t\(lines.count)".utf8)] + lines.enumerated().map { k, l in
            Data("d\(k)\t\(l.style)\(l.colour)\t".utf8) + f(l.text, 43) + tab + f(l.right, 11)
        }
    }
}

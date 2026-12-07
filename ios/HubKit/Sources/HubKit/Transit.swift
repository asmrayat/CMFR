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

    public init(kind: String, colour: String, label: String, mins: Int, start: Date?, title: String, detail: String,
                stopId: String? = nil, lineId: String? = nil, towards: String? = nil, ownStop: Bool = false) {
        self.kind = kind; self.colour = colour; self.label = label; self.mins = mins; self.start = start
        self.title = title; self.detail = detail; self.stopId = stopId; self.lineId = lineId; self.towards = towards
        self.ownStop = ownStop
    }
}

public struct TransitJourney: Sendable, Equatable {
    public var mins: Int
    public var start: Date?
    public var end: Date?
    public var disrupted: Bool
    public var steps: [TransitStep]
}

public enum Tfl {
    public static let modes = "tube,bus,walking,overground,elizabeth-line,dlr,national-rail,tram"
    public static let attribution = "Powered by TfL Open Data"
    static let london = TimeZone(identifier: "Europe/London")!

    public static func journeyURL(from a: (Double, Double), to b: (Double, Double), key: String?) -> URL {
        var c = URLComponents(string: String(format: "https://api.tfl.gov.uk/Journey/JourneyResults/%.5f,%.5f/to/%.5f,%.5f",
                                             a.0, a.1, b.0, b.1))!
        c.queryItems = [.init(name: "mode", value: modes), .init(name: "journeyPreference", value: "leasttime"),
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
        let start = date(l["departureTime"])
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
            return TransitStep(kind: k, colour: col, label: "\(mins)", mins: mins, start: start, title: title,
                               detail: detail)
        }
        let n = max(stops - 1, 1)
        var detail = "Get off at \(to)"
        if stops > 0 { detail += " \u{b7} \(n) stop\(n == 1 ? "" : "s")" }
        var title = short(detailed)
        if k == "B", let letter = letterOf(dep) { title += " (stop \(letter))" }
        let own = (dep["individualStopId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let stop = own ?? (dep["naptanId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return TransitStep(kind: k, colour: col, label: label(mode: mode, line: line), mins: mins, start: start,
                           title: title, detail: detail, stopId: stop, lineId: lineId, towards: towards,
                           ownStop: own != nil)
    }

    /// Live departures (seconds from now, 3 at most, soonest first) of `step`'s line from its stop, the right way.
    public static func departures(_ data: Data, for step: TransitStep) -> [Int] {
        guard let line = step.lineId,
              let a = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let towards = step.towards.map { firstWord(short($0)) }
        let ok = a.filter { p in
            guard (p["lineId"] as? String) == line else { return false }
            // a bus stop's own departures all go our way; at a station, only those to where the route says
            if step.ownStop { return true }
            guard let towards, let d = p["destinationName"] as? String else { return false }
            return firstWord(short(d)) == towards
        }
        return Array(ok.compactMap { int($0["timeToStation"]) }.filter { $0 >= 0 }.sorted().prefix(3))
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

public enum TransitProto {
    public enum Ask: Equatable, Sendable {
        /// the saved and recent places
        case places
        /// a search for a place (the words said on the watch)
        case search(String)
        /// journeys to place i
        case plan(Int)
        /// the last journeys again
        case again
        /// live departures for option i again
        case live(Int)
    }

    public static func parse(_ m: Data) -> Ask? {
        guard let t = m.first else { return nil }
        let n = Int(String(decoding: m.dropFirst(), as: UTF8.self))
        switch t {
        case UInt8(ascii: "R"): return .places
        case UInt8(ascii: "F"): return .again
        case UInt8(ascii: "J"): return n.map { .plan($0) }
        case UInt8(ascii: "A"): return n.map { .live($0) }
        case UInt8(ascii: "Q"):
            let q = String(decoding: m.dropFirst(), as: UTF8.self).trimmingCharacters(in: .whitespaces)
            return q.isEmpty ? nil : .search(q)
        default: return nil
        }
    }

    /// A text field: no tabs or line breaks, at most `n` bytes of whole characters.
    static func f(_ s: String, _ n: Int) -> Data {
        let clean = s.map { $0 == "\t" || $0.isNewline ? " " : String($0) }.joined()
        return utf8(clean, n)
    }

    static let tab = Data([9])

    /// A list for the watch to pick from: `title` ("Where to?", or what was searched for), then (name, detail) each.
    public static func places(_ title: String, _ items: [(name: String, detail: String)]) -> [Data] {
        let items = Array(items.prefix(8))
        return [Data("P\(items.count)\t".utf8) + f(title, 31)] + items.enumerated().map { i, p in
            let m = Data("p\(i)\t".utf8) + f(p.name, 31)
            return p.detail.isEmpty ? m : m + tab + f(p.detail, 39)
        }
    }

    public static func status(_ s: String) -> Data { Data("E".utf8) + f(s, 71) }

    /// Local minutes of the day (as the watch's clock, which the phone sets).
    public static func minute(_ d: Date?, in tz: TimeZone = .current) -> String {
        guard let d else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.hour, .minute], from: d)
        return "\((c.hour ?? 0) * 60 + (c.minute ?? 0))"
    }

    /// `J`, then each option's `j` and its steps' `s`.
    public static func journeys(_ js: [TransitJourney], to: String, tz: TimeZone = .current) -> [Data] {
        let js = Array(js.prefix(5))
        var out = [Data("J\(js.count)\t".utf8) + f(to, 31)]
        for (i, j) in js.enumerated() {
            let steps = Array(j.steps.prefix(10))
            var m = Data("j\(i)\t\(j.mins)\t\(minute(j.start, in: tz))\t\(minute(j.end, in: tz))\t\(steps.count)\t\(j.disrupted ? "d" : "")".utf8)
            // the badges: a walk under a minute (a change inside a station) is left out
            for s in steps where !(s.kind == "W" && s.mins < 1) {
                let b = tab + Data("\(s.kind)\(s.colour)".utf8) + f(s.label, 11)
                if m.count + b.count > Rle.msgMax { break }
                m += b
            }
            out.append(m)
            for (k, s) in steps.enumerated() {
                var m = Data("s\(i)\t\(k)\t\(s.kind)\(s.colour)\t\(s.mins)\t\(minute(s.start, in: tz))\t".utf8)
                let room = Rle.msgMax - m.count - 1
                let title = f(s.title, min(47, room - 1))
                m += title + tab + f(s.detail, min(55, room - title.count))
                out.append(m)
            }
        }
        return out
    }

    public static func live(option: Int, step: Int, secs: [Int]) -> Data {
        Data("l\(option)\t\(step)\t\(secs.prefix(3).map(String.init).joined(separator: ","))".utf8)
    }
}

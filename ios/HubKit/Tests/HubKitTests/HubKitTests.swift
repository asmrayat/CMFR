import Foundation
import Testing
import HubKit

@Test func matchesThePythonHosts() throws {
    let url = try #require(Bundle.module.url(forResource: "vectors", withExtension: "json"))
    let bad = try Checks.run(try Data(contentsOf: url))
    #expect(bad.isEmpty, "\(bad.joined(separator: "\n"))")
}

@Test func browserViewsAndRemove() {
    #expect(BrowserProto.parse(Data([0x56, 0])) == .view(mode: 0))
    #expect(BrowserProto.parse(Data([0x56, 1])) == .view(mode: 1))
    #expect(BrowserProto.parse(Data([0x56, 2])) == .view(mode: 2))
    #expect(BrowserProto.parse(Data([0x44, 3])) == .remove(3))
    #expect(BrowserProto.pageInfo(more: 4) == Data([0x79, 0, 0, 4]))
    #expect(BrowserProto.known(URL(string: "https://en.m.wikipedia.org/wiki/Colombo")))
    #expect(BrowserProto.known(URL(string: "https://www.google.com/search?q=x")))
    #expect(BrowserProto.known(URL(string: "https://starwars.fandom.com/wiki/Yoda")))
    #expect(BrowserProto.known(URL(string: "https://m.youtube.com/")))
    #expect(!BrowserProto.known(URL(string: "https://example.com/")))
}

@Test func layoutImageSources() {
    let json = #"{"bg":[1,2,3],"boxes":[],"frames":[],"texts":[],"imgs":[[0,0,10,10]],"srcs":[[0,0,10,10,"https://a/b.png"]],"canvas":0,"img":100,"video":0,"chars":0}"#
    let r = Layout.images(json: json)
    #expect(r.boxes.count == 1 && r.sources.count == 1 && r.sources[0].url == "https://a/b.png")
    #expect(Layout.background(json: json) == (1, 2, 3))
}

@Test func atlasWatchFix() {
    // Y lat_e7 lon_e7 alt_dm sats: 6.9271, 79.8612, 10 m, 8 satellites (the watch sim's bytes)
    let m = Data([0x59, 0xd8, 0xfd, 0x20, 0x04, 0x20, 0xda, 0x99, 0x2f, 0x64, 0, 0, 0, 8])
    guard case .watchFix(let lat, let lon, let alt, let sats) = AtlasProto.parse(m) else { Issue.record("no fix"); return }
    #expect(abs(lat - 6.9271) < 1e-7 && abs(lon - 79.8612) < 1e-7 && alt == 10 && sats == 8)
    #expect(AtlasProto.parse(Data("y".utf8)) == .watchGPSOff)
    #expect(AtlasProto.parse(Data("Y".utf8)) == .watchLooking)
    #expect(AtlasProto.usingWatchGPS(phone: true) == Data([0x79, 1]))
    #expect(AtlasProto.usingWatchGPS(phone: false) == Data([0x79, 0]))
}

@Test func offlineMapsPack() {
    // three levels, the frame's grid matching the watch's pack.rs (side x0 y0 cols rows min_k)
    let ls = VectorPack.levels(radiusKm: 10, detailKm: 3)
    #expect(ls.map(\.side) == [8000, 3000, 1500])
    #expect(ls.map(\.n) == [4, 8, 4])
    #expect(ls[2].x0 == -3000)
    let idx = VectorPack.index(ls, lat: 6.9271, lon: 79.8612)
    #expect(idx.count == 17 + 9 * 3)
    #expect(Array(idx.prefix(4)) == Array("WMV1".utf8))
    #expect(Array(idx[4..<8]) == [0xd8, 0xfd, 0x20, 0x04])
    #expect(VectorPack.cellName(level: 1, col: 12, row: 7) == "v1_12_7")
    // a line through a cell with no point in it is kept, cut at the sides
    let cut = VectorPack.clipLine([(-100, 50), (300, 50)], (0, 0), (100, 100))
    #expect(cut.count == 1 && cut[0].first! == (0, 50) && cut[0].last! == (100, 50))
    // out and back in: two pieces
    #expect(VectorPack.clipLine([(10, 10), (200, 10), (200, 90), (10, 90)], (0, 0), (100, 100)).count == 2)
    // a ring over a corner becomes the part inside
    let ring = VectorPack.clipRing([(-50, -50), (50, -50), (50, 50), (-50, 50)], (0, 0), (100, 100))
    #expect(Set(ring.map { "\(Int($0.0)),\(Int($0.1))" }) == ["0,0", "50,0", "50,50", "0,50"])
}

@Test func offlineMapsRoute() {
    // the watch sim's ask: D walk, 6.9271 79.8612, from (0, 0) to (202, 193)
    let m = Data([0x44, 0x02, 0xd8, 0xfd, 0x20, 0x04, 0x20, 0xda, 0x99, 0x2f, 0, 0, 0, 0, 0xca, 0, 0xc1, 0])
    guard let a = VectorPack.parseAsk(m) else { Issue.record("no ask"); return }
    #expect(a.walk && a.from! == (0, 0) && a.to == (202, 193))
    #expect(abs(a.origin.lat - 6.9271) < 1e-7)
    var far = m; far[10] = 0; far[11] = 0x80
    #expect(VectorPack.parseAsk(far)!.from == nil)  // i16.min: from where the phone is
    // G n metres secs, then g seq points (30 a message)
    let pts = (0..<70).map { (Double($0) * 10, Double($0 % 2) * 50) }
    let msgs = VectorPack.route(pts, metres: 700, secs: 500)
    #expect(msgs[0] == Data([0x47, 70, 0, 0xbc, 0x02, 0, 0, 0xf4, 0x01, 0, 0]))
    #expect(msgs.count == 4 && msgs[1][1] == 0 && msgs[3][1] == 2 && msgs[3].count == 2 + 10 * 4)
}

@Test func offlineMapsWaysAndNames() {
    var m = Data([0x44, 0x01]) + Data(repeating: 0, count: 16)
    #expect(VectorPack.parseAsk(m)?.mode == 1)
    m[1] = 7
    #expect(VectorPack.parseAsk(m)?.mode == 2)
    let w = VectorPack.ways(mode: 1, [(600, 4200), (720.4, 3900)])
    #expect(w[0] == Data([0x4F, 1, 2]))
    #expect(w[2] == Data([0x6F, 1, 1, 0xD0, 0x02, 0, 0, 0x3C, 0x0F, 0, 0]))
    #expect(VectorPack.ways(mode: 2, []) == [Data([0x4F, 2, 0])])
    // turns: S n, s k kind dir x y street
    let t = VectorPack.turns([.init(kind: 0, dir: 5, at: (10, -2), street: "Galle Rd"), .init(kind: 2, dir: 0, at: (300, 4), street: "")])
    #expect(t[0] == Data([0x53, 2]))
    #expect(t[1] == Data([0x73, 0, 0, 5, 10, 0, 0xFE, 0xFF]) + Data("Galle Rd".utf8))
    #expect(t[2] == Data([0x73, 1, 2, 0, 0x2C, 0x01, 4, 0]))
    #expect(VectorPack.osrmTurn("depart", "right") == nil)
    #expect(VectorPack.osrmTurn("turn", "slight left")! == (0, 1))
    #expect(VectorPack.osrmTurn("new name", "straight")! == (3, 0))
    #expect(VectorPack.osrmTurn("roundabout", "right")! == (1, 5))
    #expect(VectorPack.appleTurn("Turn right onto Galle Rd", last: false) == (0, 5))
    #expect(VectorPack.appleTurn("Keep left", last: false) == (4, 1))
    // the same name within 300 m once, places first; kind x y len text
    let f = VectorPack.namesFile([
        .init(kind: 20, x: 10, y: -5, name: "Galle Road"), .init(kind: 20, x: 100, y: 0, name: "galle road"),
        .init(kind: 0, x: -300, y: 2, name: "Kollupitiya"),
    ])
    #expect(f == Data("WMN1".utf8) + Data([0, 0xD4, 0xFE, 2, 0, 11]) + Data("Kollupitiya".utf8)
        + Data([20, 10, 0, 0xFB, 0xFF, 10]) + Data("Galle Road".utf8))
}

@Test func plainSearch() {
    let ddg = #"<a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa&amp;rut=x">Ex &amp; <b>ample</b></a><a class="result__snippet" href="x">Snip &#39;it&#39;</a>"#
    #expect(PlainSearch.parseDuckDuckGo(ddg) == [["Ex & ample", "https://example.com/a", "Snip 'it'"]])
    let wiki = Data(#"["colombo",["Colombo"],[""],["https://en.wikipedia.org/wiki/Colombo"]]"#.utf8)
    #expect(PlainSearch.parseWikipedia(wiki) == [["Colombo - Wikipedia", "https://en.wikipedia.org/wiki/Colombo", ""]])
}

@Test func transitJourneys() throws {
    // shaped as TfL's JourneyResults (Baker Street → Waterloo), trimmed
    let json = #"""
    {"journeys":[{"startDateTime":"2026-12-08T09:00:00","arrivalDateTime":"2026-12-08T09:28:00","duration":28,"legs":[
      {"duration":2,"distance":160.0,"isDisrupted":false,"mode":{"id":"walking"},"instruction":{"summary":"Walk to Baker Street Station","detailed":"Walk to Baker Street Station"},
       "departurePoint":{"commonName":"186 BAKER STREET, LONDON"},"arrivalPoint":{"commonName":"Baker Street Station"},"departureTime":"2026-12-08T09:00:00","routeOptions":[{"name":"","directions":[""]}],"path":{"stopPoints":[]}},
      {"duration":18,"isDisrupted":true,"mode":{"id":"bus"},"instruction":{"summary":"139 bus to Waterloo Station / Waterloo Road","detailed":"139 bus towards Waterloo Station"},
       "departurePoint":{"commonName":"Baker Street Underground Station","naptanId":"940GZZLUBST","individualStopId":"490000011B","platformName":"B","stopLetter":"B"},
       "arrivalPoint":{"commonName":"Waterloo Station / Waterloo Road"},"departureTime":"2026-12-08T09:02:00","arrivalTime":"2026-12-08T09:20:00",
       "routeOptions":[{"name":"139","directions":["Waterloo Station"],"direction":"Outbound","lineIdentifier":{"id":"139"}}],"path":{"stopPoints":[{"name":"Oxford Street"},{"name":"Trafalgar Square"},{"name":"Waterloo Station / Waterloo Road"}]}},
      {"duration":8,"distance":540,"mode":{"id":"walking"},"instruction":{"summary":"Walk to 1D BELVEDERE ROAD, LONDON"},
       "departurePoint":{"commonName":"Waterloo Station / Waterloo Road"},"arrivalPoint":{"commonName":"1D BELVEDERE ROAD, LONDON"},"departureTime":"2026-12-08T09:20:00"}]},
     {"startDateTime":"2026-12-08T09:03:00","arrivalDateTime":"2026-12-08T09:31:00","duration":28,"legs":[
      {"duration":11,"mode":{"id":"tube"},"instruction":{"summary":"Bakerloo line to Waterloo","detailed":"Bakerloo line towards Elephant & Castle"},
       "departurePoint":{"commonName":"Baker Street Underground Station","naptanId":"940GZZLUBST","platformName":""},"arrivalPoint":{"commonName":"Waterloo Underground Station"},
       "departureTime":"2026-12-08T09:09:00","arrivalTime":"2026-12-08T09:20:00",
       "routeOptions":[{"name":"Bakerloo","directions":["Elephant & Castle Underground Station"],"direction":"Inbound","lineIdentifier":{"id":"bakerloo"}}],
       "path":{"stopPoints":[{"name":"Regent's Park Underground Station"},{"name":"Oxford Circus Underground Station"},{"name":"Piccadilly Circus Underground Station"},{"name":"Charing Cross Underground Station"},{"name":"Embankment Underground Station"},{"name":"Waterloo Underground Station"}]}}]}]}
    """#
    let js = Tfl.journeys(Data(json.utf8), to: "Home")
    #expect(js.count == 2)
    let j = js[0]
    #expect(j.mins == 28 && j.disrupted && j.steps.count == 3 && j.firstRide == 1)
    #expect(j.steps[0].title == "Walk to stop B" && j.steps[0].detail == "Baker Street Station \u{b7} 160 m")
    #expect(j.steps[1].kind == "B" && j.steps[1].label == "139" && j.steps[1].colour == "DC241F" && j.steps[1].letter == "B")
    #expect(j.steps[1].stopId == "490000011B" && j.steps[1].ownStop && j.steps[1].stops.count == 3)
    #expect(j.steps[2].title == "Walk to Home" && j.steps[2].to == "Home")
    let t = js[1].steps[0]
    #expect(t.title == "Bakerloo line towards Elephant & Castle" && t.detail == "Get off at Waterloo \u{b7} 6 stops")
    #expect(t.stopId == "940GZZLUBST" && !t.ownStop && t.colour == "B36305" && t.direction == "Inbound")
    #expect(t.from == "Baker Street" && t.to == "Waterloo" && t.stops.first == "Regent's Park")

    let london = TimeZone(identifier: "Europe/London")!
    let msgs = TransitProto.journeys(js, to: "Home", mode: .bus, tz: london)
    #expect(msgs.allSatisfy { $0.count <= Rle.msgMax })
    #expect(String(decoding: msgs[0], as: UTF8.self) == "J2\tHome\tb")
    #expect(String(decoding: msgs[1], as: UTF8.self) == "j0\t28\t540\t568\t542\td\tBaker Street\tW8E8E932\tBDC241F139\tW8E8E938")

    #expect(TransitProto.parse(Data("J3\tt".utf8)) == .plan(3, .train) && TransitProto.parse(Data("J1".utf8)) == .plan(1, .any))
    #expect(TransitProto.parse(Data("O2".utf8)) == .detail(2))
    #expect(TransitProto.parse(Data("R".utf8)) == .places && TransitProto.parse(Data("F".utf8)) == .again)
    #expect(TransitProto.parse(Data("QKings Cross".utf8)) == .search("Kings Cross") && TransitProto.parse(Data("Q ".utf8)) == nil)
    #expect(TransitProto.places("Where to?", [("Home", "", []), ("Work\tplace", "1 Main St", []), ("Earl's Court", "Zone 1", ["00782A", "003688"])])
        .map { String(decoding: $0, as: UTF8.self) }
        == ["P3\tWhere to?", "p0\tHome", "p1\tWork place\t1 Main St", "p2\tEarl's Court\tZone 1\t00782A,003688"])
    #expect(TransitProto.parse(Data("SEarl".utf8)) == .suggest("Earl") && TransitProto.parse(Data("J8\tb".utf8)) == .plan(8, .bus))
    #expect(TransitProto.parse(Data("V".utf8)) == .origin(nil) && TransitProto.parse(Data("V2".utf8)) == .origin(2))
    #expect(TransitProto.origin("Home") == Data("vHome".utf8) && TransitProto.origin(nil) == Data("v".utf8))

    // stations, partly typed, ranked as Citymapper does (TfL's own order puts Bearley first, Box Hill before Oxford Circus)
    let earl = #"{"matches":[{"id":"910GBEARLEY","name":"Bearley Rail Station","modes":["national-rail"],"lat":52.24,"lon":-1.75},{"id":"910GERLFLD","name":"Earlsfield Rail Station","modes":["national-rail"],"zone":"3","lat":51.44,"lon":-0.19},{"id":"940GZZLUECT","name":"Earl's Court Underground Station","modes":["tube"],"zone":"1","lat":51.49,"lon":-0.19},{"id":"910GEARLSWD","name":"Earlswood (Surrey) Rail Station","modes":["national-rail"],"lat":51.23,"lon":-0.17}]}"#
    let st = Tfl.stations(Data(earl.utf8), typed: "earl")
    #expect(st.map(\.name) == ["Earl's Court", "Earlsfield", "Earlswood (Surrey)", "Bearley"])
    #expect(st[0].detail == "Zone 1" && st[2].detail == "Rail")
    #expect(Tfl.suggestion(Data(earl.utf8), typed: "earls c")?.name == "Earl's Court")
    #expect(Tfl.suggestion(Data(earl.utf8), typed: "arley") == nil)
    let ox = #"{"matches":[{"id":"910GBOXHAWH","name":"Box Hill & Westhumble Rail Station","modes":["national-rail","bus"],"zone":"NA","lat":51.25,"lon":-0.33},{"id":"940GZZLUOXC","name":"Oxford Circus Underground Station","modes":["tube"],"zone":"1","lat":51.51,"lon":-0.14}]}"#
    #expect(Tfl.stations(Data(ox.utf8), typed: "ox").map(\.name) == ["Oxford Circus", "Box Hill & Westhumble"])
    let ect = #"{"lineModeGroups":[{"modeName":"bus","lineIdentifier":["74","328"]},{"modeName":"tube","lineIdentifier":["district","piccadilly"]}]}"#
    #expect(Tfl.lineColours(Data(ect.utf8)) == ["00782A", "003688"])
    #expect(TransitProto.suggest("Earl", st[0]) == Data("GEarl\tEarl's Court\tZone 1\t".utf8))
    #expect(TransitProto.suggest("Zzz", nil) == Data("GZzz".utf8))

    // live: a station's departures the route's way (TfL's direction), with where they go and the platform
    let arr = #"[{"lineId":"bakerloo","direction":"inbound","destinationName":"Elephant & Castle Underground Station","platformName":"Southbound - Platform 4","timeToStation":300},{"lineId":"bakerloo","direction":"outbound","destinationName":"Harrow & Wealdstone Underground Station","platformName":"Northbound - Platform 3","timeToStation":60},{"lineId":"bakerloo","direction":"inbound","destinationName":"Lambeth North Underground Station","platformName":"Southbound - Platform 4","timeToStation":120},{"lineId":"jubilee","direction":"inbound","destinationName":"Stratford","timeToStation":30}]"#
    let deps = Tfl.departures(Data(arr.utf8), for: t)
    #expect(deps.map(\.secs) == [120, 300] && deps[0].destination == "Lambeth North" && deps[0].platform == "Southbound - Platform 4")
    #expect(TransitProto.live(option: 1, secs: [120, 300]) == Data("l1\t120,300".utf8))

    // the route in full
    let lines = TransitProto.lines(js[1], departures: [0: deps], tz: london)
    #expect(lines.map(\.style).joined() == "HTNNBXSSSSSGA")
    #expect(lines[0].text == "Bakerloo \u{b7} Southbound" && lines[0].right == "09:09" && lines[1].text == "Southbound - Platform 4")
    #expect(lines[2].text == "Lambeth North" && lines[2].right == "120" && lines[4].text == "Baker Street")
    #expect(lines[5].text == "6 stops \u{b7} 11 min" && lines[11].text == "Get off at Waterloo" && lines[11].right == "09:20")
    let d = TransitProto.detail(option: 1, lines)
    #expect(String(decoding: d[0], as: UTF8.self) == "D1\t13" && d.allSatisfy { $0.count <= Rle.msgMax })
    #expect(String(decoding: d[1], as: UTF8.self) == "d0\tHB36305\tBakerloo \u{b7} Southbound\t09:09")
    let bus = TransitProto.lines(js[0], departures: [:], tz: london)
    #expect(bus.map(\.style).joined() == "WTHTBXSSGWTA" && bus[3].text == "Stop B, Baker Street" && bus.last?.text == "Arrive Home")
}

@Test func transitTrip() throws {
    // a District ride: Plaistow 08:05 → (West Ham, Bromley-by-Bow) → Bow Road 08:11, then a walk
    let json = #"""
    {"journeys":[{"startDateTime":"2026-12-08T08:02:00","arrivalDateTime":"2026-12-08T08:15:00","duration":13,"legs":[
      {"duration":3,"mode":{"id":"walking"},"instruction":{"summary":"Walk to Plaistow Station"},"departurePoint":{"commonName":"15A High Street"},
       "arrivalPoint":{"commonName":"Plaistow Underground Station","lat":51.5312,"lon":0.0168},"departureTime":"2026-12-08T08:02:00"},
      {"duration":6,"mode":{"id":"tube"},"instruction":{"summary":"District line to Bow Road","detailed":"District line towards Ealing Broadway"},
       "departurePoint":{"commonName":"Plaistow Underground Station","naptanId":"940GZZLUPLW","lat":51.5312,"lon":0.0168},
       "arrivalPoint":{"commonName":"Bow Road Underground Station","lat":51.5269,"lon":-0.0251},
       "departureTime":"2026-12-08T08:05:00","arrivalTime":"2026-12-08T08:11:00",
       "routeOptions":[{"name":"District","directions":["Ealing Broadway Underground Station"],"direction":"Inbound","lineIdentifier":{"id":"district"}}],
       "path":{"stopPoints":[{"id":"940GZZLUWHM","name":"West Ham Underground Station"},{"id":"940GZZLUBBB","name":"Bromley-by-Bow Underground Station"},{"id":"940GZZLUBWR","name":"Bow Road Underground Station"}]}},
      {"duration":4,"mode":{"id":"walking"},"instruction":{"summary":"Walk to 1 Bow Road"},"departurePoint":{"commonName":"Bow Road Underground Station"},
       "arrivalPoint":{"commonName":"1 Bow Road, London","lat":51.5272,"lon":-0.0270},"departureTime":"2026-12-08T08:11:00"}]}]}
    """#
    let j = Tfl.journeys(Data(json.utf8), to: "Gym")[0]
    #expect(j.steps[1].stopIds == ["940GZZLUWHM", "940GZZLUBBB", "940GZZLUBWR"] && j.steps[1].fromAt?.lat == 51.5312)
    let pos = Tfl.positions(Data(#"[{"naptanId":"940GZZLUBBB","lat":51.5248,"lon":-0.0115},{"naptanId":"940GZZLUWHM","lat":51.5285,"lon":0.0056},{"naptanId":"940GZZLUBWR","lat":51.5269,"lon":-0.0251}]"#.utf8))
    #expect(pos.count == 3 && pos["940GZZLUWHM"]?.lon == 0.0056)
    let stops = TransitTrip.stops(j, positions: pos, platforms: [1: "Westbound - Platform 2"])
    #expect(stops.map(\.kind).joined() == "WBSSGWA")
    #expect(stops[1].name == "Plaistow" && stops[1].note == "Westbound - Platform 2" && stops[0].lat == nil)
    let london = TimeZone(identifier: "Europe/London")!
    let at = stops.map { TransitProto.daySeconds($0.at, in: london) }
    // board 08:05, off 08:11; West Ham ~0.9 km in, Bromley ~2.0 km, Bow Road ~2.9 km: by distance, not evenly
    #expect(at[1] == 29100 && at[4] == 29460 && at[6] == 29700)
    #expect(at[2] > 29100 && at[2] < 29280 && at[3] > at[2] && at[3] < at[4])
    let msgs = TransitProto.trip(stops, to: "Gym", tz: london)
    #expect(String(decoding: msgs[0], as: UTF8.self) == "K7\tGym" && msgs.count == 8)
    #expect(String(decoding: msgs[2], as: UTF8.self) == "k1\tB00782A\t29100\tPlaistow\tWestbound - Platform 2")
    #expect(TransitProto.parse(Data("T1".utf8)) == .track(1) && TransitProto.parse(Data("U".utf8)) == .untrack)
    #expect(TransitProto.at(3) == Data("Y3".utf8))

    // following it: near Plaistow (on the platform), a vague fix, West Ham, then back near Plaistow (not back)
    var f = TripFollower(stops: stops)
    let t0 = Date(timeIntervalSince1970: 0)
    #expect(f.fix(lat: 51.5313, lon: 0.0169, accuracy: 30, now: t0) == 1)
    #expect(f.fix(lat: 51.5313, lon: 0.0169, accuracy: 30, now: t0.addingTimeInterval(20)) == nil)
    #expect(f.fix(lat: 51.5313, lon: 0.0169, accuracy: 30, now: t0.addingTimeInterval(70)) == 1)
    #expect(f.fix(lat: 51.5285, lon: 0.0056, accuracy: 500, now: t0) == nil)
    #expect(f.fix(lat: 51.5286, lon: 0.0057, accuracy: 40, now: t0) == 2)
    #expect(f.fix(lat: 51.5313, lon: 0.0169, accuracy: 30, now: t0.addingTimeInterval(200)) == nil)
    // between stations: nothing
    #expect(f.fix(lat: 51.5266, lon: -0.0030, accuracy: 30, now: t0) == nil)
}

@Test func atlasPicture() throws {
    let side = AtlasPicture.side
    // left half red, right half blue; a green band across the middle
    var rgb = [UInt8](repeating: 0, count: side * side * 3)
    for y in 0..<side {
        for x in 0..<side {
            let i = (y * side + x) * 3
            if (112..<120).contains(y) { rgb[i + 1] = 255 } else if x < side / 2 { rgb[i] = 255 } else { rgb[i + 2] = 255 }
        }
    }
    let data = AtlasPicture.encode(rgb: rgb)
    #expect(data.count == AtlasPicture.bytes && data.count == 27_840)
    // as the watch reads it (picture.rs): band, its 16 colours, the row's nibbles
    func pixel(_ x: Int, _ y: Int) -> UInt16 {
        let band = y / 8, bandBytes = 32 + 8 * side / 2
        let at = band * bandBytes + 32 + (y % 8) * side / 2 + x / 2
        let c = Int(x % 2 == 0 ? data[at] >> 4 : data[at] & 15)
        let pal = band * bandBytes + 2 * c
        return UInt16(data[pal]) | UInt16(data[pal + 1]) << 8
    }
    #expect(pixel(10, 10) == Rle.rgb565(255, 0, 0))
    #expect(pixel(200, 230) == Rle.rgb565(0, 0, 255))
    #expect(pixel(100, 115) == Rle.rgb565(0, 255, 0))
    let msgs = AtlasPicture.messages(id: 7, data: data, me: (0, 0), centre: (10, -20), r: 466, kind: 2)
    #expect(msgs[0].count == 15 && msgs[0].first == UInt8(ascii: "S") && msgs[0].last == 2)
    // every chunk once, the first band's first
    let seqs = msgs.dropFirst().map { Int($0[2]) | Int($0[3]) << 8 }
    #expect(seqs.count == (27_840 + AtlasProto.chunk - 1) / AtlasProto.chunk && Set(seqs).count == seqs.count)
    #expect(seqs.first == 0 && AtlasPicture.order.count == AtlasPicture.bands && Set(AtlasPicture.order).count == AtlasPicture.bands)
    #expect(AtlasPicture.half(k: 128) == 466 && AtlasPicture.half(k: 512) == 116)
    #expect(AtlasProto.parse(Data([0x4D, 3, 0, 10, 0, 0xF6, 0xFF, 2, 0, 2])) == .picture(id: 3, round: (10, -10), layer: 2, k: 512))
    #expect(AtlasProto.parse(Data([0x4D, 4, 1, 0, 0, 0, 0, 1, 128, 0])) == .picture(id: 4, round: nil, layer: 1, k: 128))
    #expect(AtlasProto.parse(Data([0x56, 0])) == .layer(0))
    // London at the watch's default zoom: ~932 m across, zoom 15 tiles (3 m a px, the picture's 4 m), 2-3 a side
    let t = AtlasPicture.tiles(lat: 51.4920, lon: -0.1934, r: 466)
    #expect(t.z == 15 && (4...9).contains(t.tiles.count))
    // together they cover the picture, and no tile is far off it
    let s = Double(AtlasPicture.side)
    #expect(t.tiles.map { $0.rect.x }.min()! <= 0 && t.tiles.map { $0.rect.y }.min()! <= 0)
    #expect(t.tiles.map { $0.rect.x + $0.rect.side }.max()! >= s && t.tiles.map { $0.rect.y + $0.rect.side }.max()! >= s)
    #expect(t.tiles.allSatisfy { $0.rect.x < s && $0.rect.y < s && $0.rect.x + $0.rect.side > 0 && $0.rect.y + $0.rect.side > 0 })
}

@Test func askAI() throws {
    #expect(AskProto.parse(Data("QTell me about iPhone 17".utf8)) == .question("Tell me about iPhone 17"))
    #expect(AskProto.parse(Data("N".utf8)) == .new && AskProto.parse(Data("R".utf8)) == .ready)
    let long = String(repeating: "The iPhone 17 has a bigger screen. ", count: 12)
    let msgs = AskProto.answer(long)
    #expect(msgs.last == Data("D".utf8) && msgs.dropLast().allSatisfy { $0.count <= 122 && $0.first == UInt8(ascii: "T") })
    #expect(msgs.dropLast().map { $0.dropFirst(2) }.reduce(Data(), +) == Data(long.utf8))
    // the watch gets a plain paragraph
    #expect(AskAI.tidy("**iPhone 17** is out.\n\n- 6.3-inch screen\n- A19 chip [1]\nSee [Apple](https://apple.com)")
            == "iPhone 17 is out. 6.3-inch screen. A19 chip. See Apple.")
    #expect(AskAI.tidy(String(repeating: "Word word word. ", count: 80), max: 100).hasSuffix("."))
    // each provider's answer
    let gemini = #"{"candidates":[{"content":{"parts":[{"text":"thinking","thought":true},{"text":"Yes, "},{"text":"it is."}]}}]}"#
    #expect(try AskAI.text(.gemini, from: Data(gemini.utf8)) == "Yes, it is.")
    let openai = #"{"output":[{"type":"web_search_call"},{"type":"message","content":[{"type":"output_text","text":"Sunny, 12°C."}]}]}"#
    #expect(try AskAI.text(.openai, from: Data(openai.utf8)) == "Sunny, 12°C.")
    let claude = #"{"content":[{"type":"server_tool_use"},{"type":"text","text":"Paris."}]}"#
    #expect(try AskAI.text(.claude, from: Data(claude.utf8)) == "Paris.")
    #expect(throws: AskAI.Failure.self) { try AskAI.text(.openai, from: Data(#"{"error":{"message":"Incorrect API key"}}"#.utf8)) }
    let r = AskAI.request(.claude, key: "k", model: "m", system: "s", turns: [.init(user: true, "Hi")])
    #expect(r.url?.host == "api.anthropic.com" && r.value(forHTTPHeaderField: "x-api-key") == "k")
}

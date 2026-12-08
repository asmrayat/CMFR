import HubKit
import MapKit
import SwiftUI

// CMF Map's pages for the map watch apps: Maps, Navigation and Offline Maps (from CMFX's Hub views).

struct Working: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A button for slow work: a spinner and `busy` in its place until the work is done.
struct BusyButton: View {
    let title: String
    let busy: String
    var primary = true
    let action: () async -> Void
    @State private var running = false
    var body: some View {
        let b = Button {
            running = true
            Task { await action(); running = false }
        } label: {
            HStack(spacing: 8) {
                if running { ProgressView() }
                Text(running ? busy : title)
            }
        }
        .disabled(running)
        if primary { b.primaryButton() } else { b.secondaryButton() }
    }
}

struct Status: View {
    let text: String?
    var body: some View {
        if let text { Text(text).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
    }
}


struct MapsPage: View {
    @State private var m = Hub.shared.maps
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var centre = CLLocationCoordinate2D(latitude: 51.508, longitude: -0.128)
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var picked: String?
    @State private var confirmClean = false

    var body: some View {
        PageScroll(title: "Offline Maps") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(TDColor.muted)
                    TextField("Search a place", text: $query).onSubmit(search).submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = ""; results = [] } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(TDColor.muted)
                    }
                }
                if searching { Working(text: "Searching…") }
                ForEach(results) { p in
                    Button { show(p) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).foregroundStyle(TDColor.text)
                            Text(p.detail).font(.caption).foregroundStyle(TDColor.muted).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .glassCard()
            ZStack {
                Map(position: $camera) {
                    // what is saved: the whole area, and the streets round the centre
                    MapCircle(center: centre, radius: m.radiusKm * 1000)
                        .foregroundStyle(TDColor.accent.opacity(0.08)).stroke(TDColor.accent, lineWidth: 2)
                    MapCircle(center: centre, radius: min(m.detailKm, m.radiusKm) * 1000)
                        .foregroundStyle(TDColor.accent.opacity(0.12)).stroke(TDColor.accent.opacity(0.7), lineWidth: 1)
                }
                .onMapCameraChange(frequency: .continuous) { centre = $0.region.center }
                Circle().fill(TDColor.accent).frame(width: 8, height: 8).allowsHitTesting(false)
            }
            .frame(height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let picked { Text(picked).font(.footnote).foregroundStyle(TDColor.muted).padding(.horizontal, 6) }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Area")
                    Slider(value: $m.radiusKm, in: 1...VectorPack.maxRadiusKm, step: 1)
                    Text("\(Int(m.radiusKm)) km").monospacedDigit().frame(width: 60, alignment: .trailing)
                }
                HStack {
                    Text("Streets")
                    Slider(value: $m.detailKm, in: 1...VectorPack.maxDetailKm, step: 0.5)
                    Text(String(format: "%.1f km", min(m.detailKm, m.radiusKm))).monospacedDigit().frame(width: 60, alignment: .trailing)
                }
                Text("Main roads, water and towns reach \(Int(m.radiusKm)) km round the centre; streets and paths \(String(format: "%.1f", min(m.detailKm, m.radiusKm))) km. The watch draws the map itself, so it stays sharp at every zoom. \(m.cellCount) parts (empty ones are skipped). Open Offline Maps on the watch, then save.")
                    .font(.footnote).foregroundStyle(TDColor.muted)
                if let p = m.progress {
                    if let s = m.status { Working(text: s) }
                    ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                    Button("Stop", role: .destructive) { m.cancel() }.secondaryButton()
                } else {
                    Button("Save to watch") { m.build(at: centre) }.primaryButton()
                    Button("Clean storage on the watch", role: .destructive) { confirmClean = true }
                        .secondaryButton().disabled(m.cleaning)
                        .confirmationDialog("Delete everything Offline Maps keeps on the watch: the map, leftovers of older versions and the pins?",
                                            isPresented: $confirmClean, titleVisibility: .visible) {
                            Button("Clean storage", role: .destructive) { m.cleanWatch() }
                        }
                    if m.cleaning, let s = m.status { Working(text: s) } else { Status(text: m.status) }
                }
                Text("On the watch: the GPS is on while Offline Maps is open. Mark drops a pin where you are, Track records your path, Back leads you along it to the start, all with no phone. Hold the map or tap a pin for Walk or Drive route: the phone finds it once, then the watch follows it alone. Map data © OpenStreetMap contributors, OpenFreeMap.")
                    .font(.footnote).foregroundStyle(TDColor.muted)
            }
            .glassCard()
        }
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        Task {
            defer { searching = false }
            results = await Place.search(q)
        }
    }

    private func show(_ p: Place) {
        let c = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
        let span = m.radiusKm * 2400
        withAnimation { camera = .region(MKCoordinateRegion(center: c, latitudinalMeters: span, longitudinalMeters: span)) }
        centre = c
        picked = p.detail.isEmpty ? p.name : "\(p.name), \(p.detail)"
        results = []
        query = ""
    }
}

struct AtlasPage: View {
    @State private var a = Hub.shared.atlas
    var body: some View {
        PageScroll(title: "Maps") {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(symbol: "map", color: TDColor.accent,
                           title: a.nav.active ? (a.nav.destination?.name ?? "Navigating") : "Maps on the watch",
                           detail: "Open Maps on the watch. It works like Google Maps: search or pick a kind of place (food, fuel, hotels …) and the places come as pins with a sheet at the bottom (pull it up for the list); tap a pin for its card, hold the map to drop one; Directions shows car, bike and on foot and the routes to pick from; then Start, turn by turn. Search an area to move the map there. The button up left picks the layer: Map (OpenStreetMap's own map, every shop and stop), Sat (the satellite view with roads and names) or 2D (the watch draws the map itself from OpenStreetMap data). The crown zooms one step a turn. Map data © OpenStreetMap contributors, OpenFreeMap. Satellite imagery © Esri, Maxar, Earthstar Geographics.")
                if a.nav.active {
                    Button("Stop", role: .destructive) { a.nav.stop() }.primaryButton()
                }
                if let w = a.nav.working { Working(text: w) }
                Status(text: a.status ?? a.nav.status)
            }
            .glassCard()
        }
    }
}

struct NavPage: View {
    @State private var n = Hub.shared.nav
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    /// the next place searched for or pinned goes in as a stop
    @State private var addingStop = false
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    /// a place tapped on the map
    @State private var pin: CLLocationCoordinate2D?

    private var planned: Bool { !n.active && n.destination != nil && !n.coords.isEmpty }

    var body: some View {
        PageScroll(title: "Navigation") {
            if n.active { navigating }
            VStack(alignment: .leading, spacing: 12) {
                if !n.active {
                    Picker("Mode", selection: Binding(get: { n.walking }, set: { w in
                        n.walking = w
                        replan()
                    })) {
                        Text("Walk").tag(true)
                        Text("Drive").tag(false)
                    }
                    .pickerStyle(.segmented)
                }
                HStack {
                    TextField(addingStop ? "Add a stop…" : "Where to? (or a Google Maps link)", text: $query)
                        .onSubmit(search)
                    if addingStop {
                        Button("Cancel") { addingStop = false; results = [] }.font(.footnote)
                    }
                }
                if !addingStop && !planned {
                    PasteButton(payloadType: String.self) { texts in
                        guard let t = texts.first else { return }
                        Task { @MainActor in
                            query = t
                            await go(link: t)
                        }
                    }
                    .buttonBorderShape(.capsule)
                }
                if searching { Working(text: "Searching…") }
                if let w = n.working { Working(text: w) }
                ForEach(results) { p in
                    HStack {
                        // the row: the ways there to look at (or the stop added); ▶: off at once
                        Button { Task { await pick(p.item) } } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).foregroundStyle(TDColor.text)
                                Text(p.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if !addingStop && !n.active {
                            Button {
                                results = []
                                Task { await n.start(to: p.item) }
                            } label: {
                                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(TDColor.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Start now")
                        }
                    }
                    .disabled(n.working != nil)
                }
                Status(text: n.status)
            }
            .glassCard()
            map
            if planned { plan }
        }
    }

    // --- the map: the ways there, the stops, a pin where it is tapped

    private var map: some View {
        VStack(spacing: 8) {
            MapReader { proxy in
                Map(position: $camera) {
                    UserAnnotation()
                    if !n.active {
                        ForEach(Array(n.alternativeLines.enumerated()), id: \.offset) { k, line in
                            if k != n.chosen { MapPolyline(coordinates: line).stroke(.gray.opacity(0.7), lineWidth: 5) }
                        }
                    }
                    if !n.coords.isEmpty { MapPolyline(coordinates: n.coords).stroke(TDColor.accent, lineWidth: 6) }
                    ForEach(Array(n.stops.enumerated()), id: \.offset) { k, s in
                        Marker(s.name ?? "Stop \(k + 1)", systemImage: "\(k + 1).circle", coordinate: s.placemark.coordinate)
                            .tint(.orange)
                    }
                    if let d = n.destination { Marker(d.name ?? "There", coordinate: d.placemark.coordinate).tint(.red) }
                    if let pin { Marker("Pin", systemImage: "mappin", coordinate: pin).tint(.purple) }
                }
                .onTapGesture { p in
                    guard !n.active, let c = proxy.convert(p, from: .local) else { return }
                    pin = c
                }
            }
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let pin, !n.active {
                HStack {
                    Button("Route here") {
                        self.pin = nil
                        Task { await pick(pinned(pin), asStop: false) }
                    }
                    .buttonStyle(.borderedProminent)
                    if n.destination != nil {
                        Button("Add stop here") {
                            self.pin = nil
                            Task { await pick(pinned(pin), asStop: true) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(n.stops.count >= 3)
                    }
                    Spacer()
                    Button { self.pin = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            } else if !n.active && !planned {
                Text("Tap the map to drop a pin.").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // --- the plan: the ways (pick one), the stops, Start

    private var plan: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(n.destination?.name ?? "There").font(.headline)
                Spacer()
                Button { n.clearPlan(); camera = .userLocation(fallback: .automatic) } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            let rows = n.alternativeRows
            if rows.count >= 2 {
                ForEach(Array(rows.enumerated()), id: \.offset) { k, r in
                    Button { n.choose(k) } label: {
                        way(secs: r.secs, metres: r.metres, via: r.via, on: k == n.chosen)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                way(secs: n.expected, metres: n.length, via: nil, on: true)
            }
            ForEach(Array(n.stops.enumerated()), id: \.offset) { k, s in
                HStack {
                    Image(systemName: "\(k + 1).circle.fill").foregroundStyle(.orange)
                    Text(s.name ?? "Stop").lineLimit(1)
                    Spacer()
                    Button { removeStop(k) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundStyle(.red)
                }
            }
            HStack {
                Button { addingStop = true; results = []; query = "" } label: { Label("Add stop", systemImage: "plus") }
                    .buttonStyle(.bordered)
                    .disabled(n.stops.count >= 3 || n.working != nil)
                Button { Task { await n.startPlanned() } } label: {
                    Label("Start", systemImage: "location.north.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(n.working != nil)
            }
        }
        .glassCard()
    }

    private func way(secs: Double, metres: Double, via: String?, on: Bool) -> some View {
        HStack {
            Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? TDColor.accent : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Self.time(secs)) · \(Self.km(metres))").foregroundStyle(TDColor.text)
                Text("Arrive \(Date.now.addingTimeInterval(secs).formatted(date: .omitted, time: .shortened))"
                     + (via.map { " · via \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    static func time(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return m < 60 ? "\(max(m, 1)) min" : "\(m / 60) hr \(m % 60) min"
    }

    static func km(_ m: Double) -> String {
        m < 1000 ? "\(Int(m / 10) * 10) m" : String(format: "%.1f km", m / 1000)
    }

    private var navigating: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(symbol: "location.north.line.fill", color: TDColor.accent, title: n.destination?.name ?? "Navigating",
                       detail: "Turns go to the watch. Location stops when you arrive.")
            Button("Stop", role: .destructive) { n.end() }.primaryButton()
        }
        .glassCard()
    }

    // --- picking

    private func pinned(_ c: CLLocationCoordinate2D) -> MKMapItem {
        let i = MKMapItem(placemark: MKPlacemark(coordinate: c))
        i.name = "Dropped pin"
        return i
    }

    /// A place: a stop on the plan (adding one), else the ways there to look at (a new plan, no stops).
    private func pick(_ item: MKMapItem, asStop: Bool? = nil) async {
        results = []
        query = ""
        if asStop ?? addingStop, let d = n.destination {
            addingStop = false
            n.stops.append(item)
            if await n.plan(to: d) { camera = .automatic }
            return
        }
        addingStop = false
        n.stops = []
        if await n.plan(to: item) { camera = .automatic }
    }

    private func removeStop(_ k: Int) {
        guard n.stops.indices.contains(k) else { return }
        n.stops.remove(at: k)
        replan()
    }

    /// The plan again (a stop gone, walk or drive changed).
    private func replan() {
        guard planned, let d = n.destination else { return }
        Task { _ = await n.plan(to: d) }
    }

    /// A Google Maps link or "lat, lng": the ways there.
    private func go(link: String) async {
        n.status = "Reading the link…"
        guard let p = await MapsLink.place(in: link) else {
            n.status = "No place found in that link"
            return
        }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: p.coordinate))
        item.name = p.name
        n.status = nil
        await pick(item)
    }

    private func search() {
        if !addingStop, MapsLink.parse(query) != nil || MapsLink.firstURL(query) != nil {
            Task { await go(link: query) }
            return
        }
        let q = query
        searching = true
        Task {
            defer { searching = false }
            results = await Place.search(q)
            if results.isEmpty { n.status = "Nothing found for “\(q)”" } else { n.status = nil }
        }
    }
}


import CoreLocation
import HubKit
import SwiftUI

/// Transit's page: the saved places the watch lists (add, order, remove), routes to one from here to check them,
/// and the optional TfL key.
struct TransitPage: View {
    @State private var t = Hub.shared.transit
    @State private var name = ""
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false

    var body: some View {
        PageScroll(title: "Transit") {
            placesCard
            addCard
            if t.working != nil || t.status != nil || !t.journeys.isEmpty { routesCard }
            tflCard
        }
    }

    // --- the places

    private var placesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved places").font(.headline)
            Text("Open Transit on the watch and tap one: the routes from wherever you are, the stop, the line and when to leave.")
                .font(.caption).foregroundStyle(.secondary)
            if t.places.isEmpty {
                Text("None yet: add Home, Work or Uni below.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(Array(t.places.enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).foregroundStyle(TDColor.text)
                        if !p.detail.isEmpty {
                            Text(p.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { Task { await t.plan(i, toWatch: false) } } label: {
                        Image(systemName: "tram.fill").foregroundStyle(TDColor.accent)
                    }
                    .accessibilityLabel("Routes there from here")
                    Button { t.move(p, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(i == 0).accessibilityLabel("Move up")
                    Button(role: .destructive) { t.remove(p) } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Remove")
                }
                .buttonStyle(.plain)
                .disabled(t.working != nil)
                if i < t.places.count - 1 { Divider() }
            }
        }
        .glassCard()
    }

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a place").font(.headline)
            TextField("Its name on the watch (Home, Work…)", text: $name)
            TextField("Search an address or a place", text: $query)
                .onSubmit(search)
            Button {
                Task { await addHere() }
            } label: {
                Label("Use where I am now", systemImage: "location.fill")
            }
            .font(.subheadline)
            if searching { Working(text: "Searching…") }
            ForEach(results) { p in
                Button {
                    add(name: p.name, detail: p.detail, lat: p.lat, lon: p.lon)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).foregroundStyle(TDColor.text)
                        Text(p.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .glassCard()
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        Task {
            results = await Place.search(q)
            searching = false
        }
    }

    private func addHere() async {
        guard let here = await Hub.shared.nav.here() else {
            t.status = Hub.shared.nav.locationProblem
            return
        }
        add(name: "Here", detail: String(format: "%.4f, %.4f", here.coordinate.latitude, here.coordinate.longitude),
            lat: here.coordinate.latitude, lon: here.coordinate.longitude)
    }

    private func add(name found: String, detail: String, lat: Double, lon: Double) {
        let n = name.trimmingCharacters(in: .whitespaces)
        t.add(SavedPlace(name: n.isEmpty ? found : n, detail: n.isEmpty ? detail : found, lat: lat, lon: lon))
        name = ""
        query = ""
        results = []
    }

    // --- routes, as the watch gets them

    private var routesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t.to.map { "To \($0)" } ?? "Routes").font(.headline)
            if let w = t.working { Working(text: w) }
            Status(text: t.status)
            ForEach(Array(t.journeys.enumerated()), id: \.offset) { k, j in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(j.mins) min").font(.subheadline.bold())
                        Spacer()
                        if let s = j.start, let e = j.end {
                            Text("\(s.formatted(date: .omitted, time: .shortened)) – \(e.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if j.disrupted {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(TDColor.bad)
                        }
                    }
                    HStack(spacing: 4) {
                        ForEach(Array(j.steps.enumerated()), id: \.offset) { _, s in
                            if s.kind == "W" {
                                if s.mins > 0 {
                                    Label("\(s.mins)", systemImage: "figure.walk").font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                Text(s.label).font(.caption.bold())
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color(hex: s.colour), in: RoundedRectangle(cornerRadius: 5))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    if let d = t.departures[k] {
                        let mins = d.secs.map { max(0, $0 / 60) }.map { $0 == 0 ? "due" : "\($0)" }.joined(separator: " · ")
                        Text("Next: \(mins) min at \(j.steps[d.step].title)")
                            .font(.caption).foregroundStyle(TDColor.good).lineLimit(1)
                    }
                }
                if k < t.journeys.count - 1 { Divider() }
            }
        }
        .glassCard()
    }

    // --- TfL

    private var tflCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TfL").font(.headline)
            SecureField("App key (optional)", text: $t.appKey)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("Works without one. A free key from api-portal.tfl.gov.uk lets it ask more often.")
                .font(.caption).foregroundStyle(.secondary)
            Link(Tfl.attribution, destination: URL(string: "https://tfl.gov.uk/info-for/open-data-users/")!)
                .font(.caption)
        }
        .glassCard()
    }
}

private extension Color {
    /// "RRGGBB"
    init(hex: String) {
        let v = UInt32(hex, radix: 16) ?? 0x8E8E93
        self.init(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

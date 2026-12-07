import CoreLocation
import HubKit
import SwiftUI

/// Transit's page, Citymapper's way: type where to, pick the place, see the routes and the next departures (the
/// watch shows them too when Transit is open on it). Saved places (Home, Work…) are one tap there, on the watch too.
struct TransitPage: View {
    @State private var t = Hub.shared.transit
    @State private var query = ""
    @State private var results: [Found] = []
    @State private var searching = false
    /// a found place being saved, and its name
    @State private var saving: SavedPlace?
    @State private var name = ""

    var body: some View {
        PageScroll(title: "Transit") {
            whereCard
            if t.working != nil || t.status != nil || !t.journeys.isEmpty { routesCard }
            placesCard
            tflCard
        }
    }

    // --- where to

    private var whereCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where to?").font(.headline)
            Text("On the watch: open Transit and tap \u{201c}Where to?\u{201d} (\u{201c}From\u{201d} changes the start).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("From").font(.subheadline).foregroundStyle(.secondary)
                Text(t.origin?.name ?? "Current location").font(.subheadline.bold()).foregroundStyle(TDColor.text)
                Spacer()
                if t.origin != nil {
                    Button { Task { await t.setOrigin(nil) } } label: {
                        Label("Current location", systemImage: "location.fill").font(.caption)
                    }
                }
            }
            TextField("A station, a postcode, an address…", text: $query)
                .onSubmit(search)
                .submitLabel(.search)
            Picker("By", selection: $t.mode) {
                Text("Train").tag(TransitMode.train)
                Text("Bus").tag(TransitMode.bus)
                Text("Any").tag(TransitMode.any)
            }
            .pickerStyle(.segmented)
            if searching { Working(text: "Searching…") }
            ForEach(results) { r in
                let p = r.place
                HStack(spacing: 10) {
                    Button { go(p) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).foregroundStyle(TDColor.text)
                            HStack(spacing: 3) {
                                // a station: its lines' colours
                                ForEach(r.colours, id: \.self) { c in
                                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: c)).frame(width: 10, height: 12)
                                }
                                Text(p.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    Button { Task { await t.setOrigin(p) } } label: {
                        Text("From").font(.caption.bold()).foregroundStyle(TDColor.accent)
                    }
                    .accessibilityLabel("Start from here")
                    Button {
                        saving = p
                        name = ""
                    } label: {
                        Image(systemName: "star").foregroundStyle(TDColor.accent)
                    }
                    .accessibilityLabel("Save")
                }
                .buttonStyle(.plain)
                .disabled(t.working != nil)
                if saving?.id == p.id {
                    HStack {
                        TextField("Name on the watch (Home, Work…)", text: $name)
                        Button("Save") {
                            let n = name.trimmingCharacters(in: .whitespaces)
                            t.add(SavedPlace(name: n.isEmpty ? p.name : n, detail: n.isEmpty ? p.detail : p.name,
                                             lat: p.lat, lon: p.lon))
                            saving = nil
                        }
                        .font(.subheadline.bold())
                    }
                }
            }
        }
        .glassCard()
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        saving = nil
        Task {
            results = await t.search(q)
            searching = false
        }
    }

    private func go(_ p: SavedPlace) {
        results = []
        saving = nil
        Task { await t.plan(p) }
    }

    // --- routes, as the watch gets them

    private var routesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t.to.map { "To \($0)" } ?? "Routes").font(.headline)
            if let w = t.working { Working(text: w) }
            Status(text: t.status)
            ForEach(Array(t.journeys.enumerated()), id: \.offset) { k, j in
                Button { Task { await t.detail(k) } } label: { routeRow(k, j) }
                    .buttonStyle(.plain)
                if t.detailOf == k { detail }
                if k < t.journeys.count - 1 { Divider() }
            }
        }
        .glassCard()
    }

    private func routeRow(_ k: Int, _ j: TransitJourney) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(j.mins) min").font(.subheadline.bold()).foregroundStyle(TDColor.text)
                Spacer()
                if let e = j.end {
                    Text("Arrive \(e.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
                if j.disrupted {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(TDColor.bad)
                }
            }
            HStack(spacing: 4) {
                ForEach(Array(j.steps.enumerated()), id: \.offset) { _, s in
                    if !s.ride {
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
            if let d = t.departures[k], !d.isEmpty {
                let gone = Int(Date.now.timeIntervalSince(t.departuresAt))
                let mins = d.prefix(3).map { max(0, ($0.secs - gone) / 60) }.map { $0 == 0 ? "due" : "\($0)" }
                Text("Next \(mins.joined(separator: " · ")) min from \(j.firstRide.map { j.steps[$0].from } ?? "")")
                    .font(.caption).foregroundStyle(TDColor.good).lineLimit(1)
            } else if let f = j.firstRide, let at = j.steps[f].start {
                Text("\(at.formatted(date: .omitted, time: .shortened)) from \(j.steps[f].from)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The route in full, as the watch shows it.
    private var detail: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(t.detailLines.enumerated()), id: \.offset) { _, l in
                HStack(spacing: 8) {
                    Circle().fill(l.style == "W" || l.style == "T" ? Color.clear : Color(hex: l.colour))
                        .frame(width: l.style == "S" ? 6 : 10, height: l.style == "S" ? 6 : 10)
                        .frame(width: 14)
                    Text(l.text)
                        .font(["H", "B", "G", "A", "W"].contains(l.style) ? Font.subheadline.bold() : Font.caption)
                        .foregroundStyle(["S", "X", "T"].contains(l.style) ? Color.secondary : TDColor.text)
                    Spacer()
                    if l.style == "N" {
                        Text(Int(l.right).map { $0 < 60 ? "due" : "\($0 / 60) min" } ?? "")
                            .font(.caption.bold()).foregroundStyle(TDColor.good)
                    } else {
                        Text(l.right).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.leading, 6)
    }

    // --- saved and recent places

    private var placesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Saved places").font(.headline)
            Text("On the watch's first screen, one tap each. Save one with \u{2606} on a search result.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(t.places.enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 10) {
                    Button { go(p) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).foregroundStyle(TDColor.text)
                            if !p.detail.isEmpty {
                                Text(p.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    Button { t.move(p, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(i == 0).accessibilityLabel("Move up")
                    Button(role: .destructive) { t.remove(p) } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Remove")
                }
                .buttonStyle(.plain)
                .disabled(t.working != nil)
            }
            Button {
                Task { await saveHere() }
            } label: {
                Label("Save where I am now", systemImage: "location.fill")
            }
            .font(.subheadline)
            if !t.recent.isEmpty {
                Text("Recent").font(.subheadline.bold()).padding(.top, 6)
                ForEach(t.recent) { p in
                    Button { go(p) } label: {
                        Text(p.name).foregroundStyle(TDColor.text).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .glassCard()
    }

    private func saveHere() async {
        guard let here = await Hub.shared.nav.here() else {
            t.status = Hub.shared.nav.locationProblem
            return
        }
        t.add(SavedPlace(name: t.places.isEmpty ? "Home" : "Place \(t.places.count + 1)",
                         detail: String(format: "%.4f, %.4f", here.coordinate.latitude, here.coordinate.longitude),
                         lat: here.coordinate.latitude, lon: here.coordinate.longitude))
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

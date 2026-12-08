import CoreBluetooth
import CoreLocation
import SwiftUI
import WireKit

// CMF Map: the phone half of the CMF Watch Pro 2's map apps (Maps, Navigation, Offline Maps) and Transit (London, TfL), and nothing else.
// One page: the watch and what is on it, what keeps the maps working with the phone in a pocket, the map apps.

@main
struct CMFMapApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var watch = WatchModel.shared
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(watch)
                .tint(TDColor.accent)
                .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
                // voice typing in the watch's map search needs it, and the watch can't ask
                .task { Dictation.askPermission() }
        }
    }
}

/// Location access, as the map apps need it: "Always" keeps them working with CMF Map in the background.
@MainActor @Observable final class LocationAccess: NSObject, CLLocationManagerDelegate {
    static let shared = LocationAccess()
    private let manager = CLLocationManager()
    private(set) var status: CLAuthorizationStatus = .notDetermined

    override private init() {
        super.init()
        status = manager.authorizationStatus
        manager.delegate = self
    }

    var always: Bool { status == .authorizedAlways }

    /// iOS's prompts: "While Using" first, then the upgrade to "Always" (iOS shows it once; Settings after that).
    func ask() {
        switch status {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            if UserDefaults.standard.bool(forKey: "location-always-asked") { openSettings() } else {
                UserDefaults.standard.set(true, forKey: "location-always-asked")
                manager.requestAlwaysAuthorization()
            }
        default: openSettings()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            self.status = self.manager.authorizationStatus
            // "While Using" just granted, on screen: ask for "Always" straight away, as the maps need it
            if self.status == .authorizedWhenInUse, !UserDefaults.standard.bool(forKey: "location-always-asked") {
                UserDefaults.standard.set(true, forKey: "location-always-asked")
                self.manager.requestAlwaysAuthorization()
            }
        }
    }
}

func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
}

struct HomeView: View {
    @Environment(WatchModel.self) private var watch
    @Environment(\.scenePhase) private var phase
    @State private var setup = Setup.shared
    @State private var location = LocationAccess.shared
    @State private var hub = Hub.shared
    @State private var removing: (slot: Int, name: String)?

    var body: some View {
        NavigationStack {
            PageScroll(title: "CMF Map") {
                watchCard
                pocketCard
                appsCard
                NavigationLink { DeveloperView() } label: {
                    Label("Connection log", systemImage: "list.bullet.rectangle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .secondaryButton()
            }
        }
        // the watch is usually there: read it on opening and on coming back
        .task { if watch.phase == .idle { await watch.check() } }
        .onChange(of: phase) { _, p in if p == .active, !watch.isChecking { Task { await watch.check() } } }
        .alert("Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }) {
            Button("Remove", role: .destructive) {
                if let r = removing { Task { await setup.remove(slot: r.slot, watch) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It goes from the watch with what it saved. Install it again from here.") }
    }

    // --- the watch

    private var watchCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(symbol: "applewatch", color: TDColor.accent, title: watchTitle, detail: watchDetail)
            switch watch.phase {
            case .idle, .checking:
                Working(text: "Looking for the watch…")
            case .failed:
                Button("Try again") { Task { await watch.check() } }.primaryButton()
            case .checked(.none):
                Text("The watch runs stock firmware. Install the patched firmware from fmc.tools first, then open CMF Map again.")
                    .font(.footnote).foregroundStyle(.secondary)
            case .checked(let s?):
                row("App Loader", "square.grid.2x2", setup.loaderState(s), slot: nil) {
                    Task { await setup.installAll(watch) }
                }
                ForEach(BundledApp.all) { app in
                    let slot = s.apps.first(where: { $0.key < s.slots && $0.value.name == app.name })?.key
                    row(app.name, icon(app.name), setup.appState(app, s), slot: slot) {
                        Task { await setup.install(app, watch) }
                    }
                }
                if let w = setup.working {
                    Working(text: w)
                    if let p = setup.progress { ProgressView(value: p) }
                } else if setup.needsWork(s) {
                    // a new CMF Map brings new watch apps: one tap puts them on the watch
                    let fresh = setup.loaderState(s) == .missing || BundledApp.all.contains { setup.appState($0, s) == .missing }
                    Button(fresh ? "Set up the watch" : "Update the watch") { Task { await setup.installAll(watch) } }.primaryButton()
                    Text("Keep the watch on its watch face while it installs.").font(.footnote).foregroundStyle(.secondary)
                }
                Status(text: setup.error)
            }
        }
        .glassCard()
    }

    private var watchTitle: String {
        switch watch.phase {
        case .checked(.some): hub.linked ? "Watch connected" : "Watch found"
        case .checked(.none): "Stock firmware"
        case .failed: "Watch not found"
        default: "Watch"
        }
    }

    private var watchDetail: String {
        switch watch.phase {
        case .checked(let s?):
            let used = s.apps.keys.filter { $0 < s.slots }.count
            return "Patched firmware (stub \(s.stub.version)) · \(used) of \(s.slots) app slots used"
        case .failed(let e): return "\(e) Open Nothing X and check the watch is connected there."
        default: return "Nothing X keeps the watch paired; CMF Map talks to it alongside."
        }
    }

    private func icon(_ app: String) -> String {
        switch app {
        case NavService.app: "arrow.triangle.turn.up.right.diamond"
        case MapsService.app: "map.circle"
        default: "map"
        }
    }

    @ViewBuilder private func row(_ name: String, _ symbol: String, _ state: Setup.State, slot: Int?,
                                  install: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 24).foregroundStyle(TDColor.accent)
            Text(name)
            Spacer()
            switch state {
            case .current:
                Text("Installed").font(.caption.weight(.semibold)).foregroundStyle(TDColor.good)
                if let slot {
                    Button { removing = (slot, name) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(setup.working != nil)
                }
            case .update:
                Button("Update", action: install).buttonStyle(.bordered).controlSize(.small).disabled(setup.working != nil)
            case .missing:
                Button("Install", action: install).buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(setup.working != nil)
            }
        }
    }

    // --- working with the phone in a pocket

    private var pocketCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(symbol: "iphone.gen3", color: location.always ? TDColor.good : TDColor.warn,
                       title: location.always ? "Works with the phone in your pocket" : "Only works with CMF Map open",
                       detail: pocketDetail)
            if !location.always {
                Button(location.status == .notDetermined ? "Allow location" : "Set location to Always") { location.ask() }
                    .primaryButton()
                Text("iPhone Settings › CMF Map › Location › Always, with Precise Location on.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if CBManager.authorization != .allowedAlways, CBManager.authorization != .notDetermined {
                Button("Allow Bluetooth") { openSettings() }.secondaryButton()
            }
            if let app = hub.lastApp, let at = hub.lastHeard {
                Text("Last heard: \(app), \(at.formatted(.relative(presentation: .named)))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .glassCard()
    }

    private var pocketDetail: String {
        switch location.status {
        case .authorizedAlways:
            "Open a map app on the watch any time: CMF Map wakes and stays on in the background while it's in use, then stops."
        case .authorizedWhenInUse:
            "Location is \"While Using\": with CMF Map in the background iOS gives it no position, and the watch says location is off."
        case .notDetermined:
            "The map apps need where you are."
        default:
            "Location is off for CMF Map. Turn it on in Settings."
        }
    }

    // --- the map apps' pages

    private var appsCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Watch apps").font(.headline).padding(.bottom, 6)
            link("Maps", "map", "Search, places, routes and turn by turn on the watch") { AtlasPage() }
            Divider()
            link("Navigation", "arrow.triangle.turn.up.right.diamond", "Plan a route here or paste a Google Maps link") { NavPage() }
            Divider()
            link("Transit", "tram.fill", "Like Citymapper: where to, train or bus, the next trains, platform and stops") { TransitPage() }
            Divider()
            link("Ask AI", "sparkles", "Say a question on the watch, get a short answer (Gemini, ChatGPT or Claude)") { AskAIPage() }
            Divider()
            link("Offline Maps", "map.circle", "Save an area to the watch: it works without the phone") { MapsPage() }
        }
        .glassCard()
    }

    private func link<D: View>(_ title: String, _ symbol: String, _ detail: String,
                               @ViewBuilder _ dest: @escaping () -> D) -> some View {
        NavigationLink { dest() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24).foregroundStyle(TDColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(TDColor.text)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

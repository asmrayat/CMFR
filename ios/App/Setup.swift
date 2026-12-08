import Foundation
import Observation
import UIKit
import WireKit

// What CMF Map puts on the watch: the App Loader, the three map apps and Transit, all inside this build (CI builds them from
// cmf-watch-sdk source: ios/fetch-loader.sh, ios/fetch-apps.sh). Installed over K, with the listener paused.

/// The App Loader in this build.
enum BundledLoader {
    struct Info: Decodable { var tag: String }
    static let package: Data? = Bundle.main.url(forResource: "loader", withExtension: "wp2app").flatMap { try? Data(contentsOf: $0) }
    static let header: PackageHeader? = package.flatMap(parseHeader)
    static let info: Info? = Bundle.main.url(forResource: "loader", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
}

/// The map watch apps in this build (WatchApps/apps.json and its packages).
struct BundledApp: Identifiable {
    let file: String
    let name: String
    let package: Data
    var header: PackageHeader? { parseHeader(package) }
    var id: String { file }

    /// The watch apps, in the order the home page lists them.
    static let all: [BundledApp] = {
        struct Entry: Decodable { let file: String; let name: String }
        // the build copies App/WatchApps' files flat into the bundle
        guard let dir = Bundle.main.resourceURL,
              let list = Bundle.main.url(forResource: "apps", withExtension: "json").flatMap({ try? Data(contentsOf: $0) }),
              let entries = try? JSONDecoder().decode([Entry].self, from: list) else { return [] }
        let order = ["Maps", "Navigation", "Transit", "Ask AI", "Offline Maps"] // AtlasService, NavService, TransitService, AskAIService, MapsService .app
        return entries.compactMap { e in
            guard let pkg = try? Data(contentsOf: dir.appending(path: e.file)) else { return nil }
            return BundledApp(file: e.file, name: e.name, package: pkg)
        }.sorted { (order.firstIndex(of: $0.name) ?? 99) < (order.firstIndex(of: $1.name) ?? 99) }
    }()
}

@MainActor @Observable final class Setup {
    static let shared = Setup()

    /// What is being installed, and how far.
    private(set) var working: String?
    private(set) var progress: Double?
    private(set) var error: String?

    enum State { case missing, update, current }

    func loaderState(_ s: LoaderState?) -> State {
        guard let s, let want = BundledLoader.header else { return .missing }
        guard let have = s.loader else { return .missing }
        return have.crc == want.crc ? .current : .update
    }

    func appState(_ app: BundledApp, _ s: LoaderState?) -> State {
        guard let s, let want = app.header else { return .missing }
        guard let have = s.apps.first(where: { $0.key < s.slots && $0.value.name == want.name })?.value else { return .missing }
        return have.crc == want.crc ? .current : .update
    }

    /// Everything that is missing or older: the loader first (the apps run inside it), then the apps.
    func needsWork(_ s: LoaderState?) -> Bool {
        loaderState(s) != .current || BundledApp.all.contains { appState($0, s) != .current }
    }

    func installAll(_ watch: WatchModel) async {
        let s = watch.loader
        var todo: [(String, Data)] = []
        if loaderState(s) != .current, let l = BundledLoader.package { todo.append(("App Loader", l)) }
        for a in BundledApp.all where appState(a, s) != .current { todo.append((a.name, a.package)) }
        await install(todo, watch)
    }

    func install(_ app: BundledApp, _ watch: WatchModel) async { await install([(app.name, app.package)], watch) }

    private func install(_ items: [(String, Data)], _ watch: WatchModel) async {
        guard working == nil, !items.isEmpty else { return }
        error = nil
        defer { working = nil; progress = nil }
        for (i, (name, pkg)) in items.enumerated() {
            working = items.count > 1 ? "Installing \(name) (\(i + 1) of \(items.count))…" : "Installing \(name)…"
            progress = 0
            do {
                try await Self.k { s in
                    _ = try await WireKit.install(s, package: pkg) { p in Task { @MainActor in self.progress = p } }
                }
                DevLog.shared.log("\(name) installed (crc \(String(format: "%08x", parseHeader(pkg)?.crc ?? 0)))")
            } catch InstallError.busy {
                error = "An app or the Apps menu is open on the watch. Go back to the watch face, then try again."
                break
            } catch InstallError.noFreeSlot(let n) {
                error = "All \(n) app slots on the watch are taken. Remove an app you don't use, then try again."
                break
            } catch {
                self.error = "Couldn't install \(name): \(error.localizedDescription)"
                break
            }
        }
        await watch.check()
    }

    func remove(slot: Int, _ watch: WatchModel) async {
        guard working == nil else { return }
        working = "Removing…"
        defer { working = nil }
        do { try await Self.k { try await WireKit.remove($0, slot: slot) } } catch {
            self.error = "Couldn't remove it: \(error.localizedDescription)"
        }
        await watch.check()
    }

    /// One K session of its own on its own link; the listener holds K, so it pauses meanwhile.
    private static func k(_ body: @escaping @Sendable (any Requester) async throws -> Void) async throws {
        RPCListener.shared.stop()
        defer { RPCListener.shared.start() }
        // the transfer runs on with the phone locked: iOS gives the app this long to finish
        let bg = UIApplication.shared.beginBackgroundTask(withName: "install")
        defer { UIApplication.shared.endBackgroundTask(bg) }
        let link = BLELink()
        defer { link.disconnect() }
        try await link.connect()
        try await KLock.shared.run {
            let (session, _) = try await WatchModel.open(link)
            try await body(session)
        }
    }
}

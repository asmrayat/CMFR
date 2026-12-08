import CoreLocation
import Foundation
import HubKit
import UIKit

/// The watch Maps' Map and Satellite layers (HubKit AtlasPicture): the square round a point drawn from web map
/// tiles, as the watch's picture. Plain web requests, so they work with the phone in a pocket (Apple's own map
/// snapshots only come while CMF Map is on screen).
/// - Map: OpenStreetMap's standard map (every shop, stop and house number; https://www.openstreetmap.org/copyright).
/// - Satellite: Esri World Imagery, with Esri's roads and place names over it (as Google's satellite view).
/// Tiles are kept in Caches (unused for 30 days, they go), so a place seen once draws without the network.
actor MapPictures {
    static let map = ["https://tile.openstreetmap.org/{z}/{x}/{y}.png"]
    static let satellite = [
        "https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}",
        "https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}",
        "https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}",
    ]

    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("rtiles")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    init() {
        let fm = FileManager.default
        let old = Date.now.addingTimeInterval(-30 * 86400)
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentAccessDateKey])) ?? [] {
            if let d = try? u.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate, d < old {
                try? fm.removeItem(at: u)
            }
        }
    }

    /// The picture's RGB (AtlasPicture.side square, rows from the top) round `c`, `r` metres each way; `layer` 1 the
    /// map, 2 satellite. Nil when no tile came.
    func picture(_ c: CLLocationCoordinate2D, r: Double, layer: UInt8) async -> [UInt8]? {
        let sources = layer == 2 ? Self.satellite : Self.map
        let plan = AtlasPicture.tiles(lat: c.latitude, lon: c.longitude, r: r)
        // every tile of every source at once (a few dozen small images)
        var images: [Int: [Int: UIImage]] = [:]
        await withTaskGroup(of: (Int, Int, Data?).self) { g in
            for (s, src) in sources.enumerated() {
                for (i, t) in plan.tiles.enumerated() {
                    let url = src.replacingOccurrences(of: "{z}", with: String(plan.z))
                        .replacingOccurrences(of: "{x}", with: String(t.x)).replacingOccurrences(of: "{y}", with: String(t.y))
                    let key = "\(layer)-\(s)-\(plan.z)-\(t.x)-\(t.y)"
                    g.addTask { (s, i, await self.tile(url, key: key)) }
                }
            }
            for await (s, i, d) in g {
                if let d, let img = UIImage(data: d) { images[s, default: [:]][i] = img }
            }
        }
        guard images[0]?.isEmpty == false else { return nil }
        let side = AtlasPicture.side
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            // the ground under tiles that didn't come: the map's land, or dark
            (layer == 2 ? UIColor(white: 0.12, alpha: 1) : UIColor(red: 0.95, green: 0.94, blue: 0.91, alpha: 1)).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            ctx.cgContext.interpolationQuality = .high
            for s in sources.indices {
                for (i, t) in plan.tiles.enumerated() {
                    images[s]?[i]?.draw(in: CGRect(x: t.rect.x, y: t.rect.y, width: t.rect.side, height: t.rect.side))
                }
            }
        }
        guard let cg = drawn.cgImage else { return nil }
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let bc = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                     bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            bc.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard ok else { return nil }
        var rgb = [UInt8](repeating: 0, count: side * side * 3)
        for i in 0..<(side * side) {
            rgb[3 * i] = rgba[4 * i]
            rgb[3 * i + 1] = rgba[4 * i + 1]
            rgb[3 * i + 2] = rgba[4 * i + 2]
        }
        return rgb
    }

    /// A tile from Caches, else the web (kept); nil when it can't be had (none there: the sea, an overlay's gap).
    private func tile(_ url: String, key: String) async -> Data? {
        let file = dir.appendingPathComponent(key)
        if let d = try? Data(contentsOf: file) { return d }
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 15
        req.setValue("CMFR (watch maps; github.com/asmrayat/CMFR)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200, UIImage(data: d) != nil else { return nil }
        try? d.write(to: file)
        return d
    }
}

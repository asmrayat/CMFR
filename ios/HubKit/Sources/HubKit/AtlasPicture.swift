import Foundation

/// The watch Maps' Map and Satellite layers (cmf-watch-sdk sdk/examples/atlas/src/picture.rs): the map as a picture
/// Apple Maps drew on the phone, sent as a scene (AtlasProto.scene) whose `S` carries a 15th byte, its kind (1 map,
/// 2 satellite). The picture is `side` × `side` pixels over the scene's square, north up, in bands of `band` rows:
/// each band is its 16 colours (RGB565, little endian), then its rows, two pixels a byte (the left one high).
/// 16 colours a band rather than a picture: a satellite picture keeps its greens here and its greys there.
public enum AtlasPicture {
    public static let side = 232, band = 8
    static let row = side / 2
    static let bandBytes = 32 + band * row
    public static let bands = side / band
    /// 27 840: under the watch's 28 KiB scene buffer
    public static let bytes = bands * bandBytes

    /// The half side (metres) of the square a picture covers at the watch's zoom `k` (px a metre × 256): the
    /// panel's 466 px, as the watch works it out.
    public static func half(k: Int) -> Int { max(1, 466 * 128 / max(k, 1)) }

    /// The web map tiles (256 px, Web Mercator) a picture round `lat`, `lon`, `r` metres each way is drawn from: their
    /// zoom (tile pixels about the picture's), and each tile with where it goes in the picture (picture px, may
    /// reach past its edges).
    public static func tiles(lat: Double, lon: Double, r: Double, maxZoom: Int = 19)
        -> (z: Int, tiles: [(x: Int, y: Int, rect: (x: Double, y: Double, side: Double))]) {
        let perPx = 2 * r / Double(side)
        let ground = 156_543.034 * cos(lat * .pi / 180)
        let z = min(max(Int(log2(ground / perPx).rounded()), 1), maxZoom)
        let n = Double(1 << z)
        // the centre and the half side in the zoom's world pixels
        let cx = (lon + 180) / 360 * n * 256
        let sinLat = sin(lat * .pi / 180)
        let cy = (0.5 - log((1 + sinLat) / (1 - sinLat)) / (4 * .pi)) * n * 256
        let h = r / (ground / n)
        let scale = Double(side) / (2 * h)
        var out: [(x: Int, y: Int, rect: (x: Double, y: Double, side: Double))] = []
        for ty in Int(floor((cy - h) / 256))...Int(floor((cy + h) / 256)) where ty >= 0 && ty < 1 << z {
            for tx in Int(floor((cx - h) / 256))...Int(floor((cx + h) / 256)) {
                let wrapped = ((tx % (1 << z)) + (1 << z)) % (1 << z)
                out.append((wrapped, ty, ((Double(tx) * 256 - (cx - h)) * scale, (Double(ty) * 256 - (cy - h)) * scale, 256 * scale)))
            }
        }
        return (z, out)
    }

    /// `rgb`: side × side pixels, 3 bytes each, rows from the top.
    public static func encode(rgb: [UInt8]) -> Data {
        precondition(rgb.count == side * side * 3)
        var out = Data(capacity: bytes)
        for b in 0..<bands {
            let px = Array(rgb[(b * band * side * 3)..<((b + 1) * band * side * 3)])
            let (palette, idx) = Quantize.refined(rgb: px, colours: 16, rounds: 3)
            for k in 0..<16 {
                let c = k < palette.count ? palette[k] : (0, 0, 0)
                out.le(Rle.rgb565(c.0, c.1, c.2))
            }
            for y in 0..<band {
                for x in stride(from: 0, to: side, by: 2) {
                    let i = y * side + x
                    out.append(idx[i] << 4 | idx[i + 1] & 15)
                }
            }
        }
        return out
    }

    /// The bands in the order they go: every fourth, then the ones between, then the rest. The watch draws a band
    /// that hasn't come from its nearest neighbour, so the whole map is there early and sharpens.
    public static var order: [Int] {
        let first = Array(stride(from: 0, to: bands, by: 4))
        let second = Array(stride(from: 2, to: bands, by: 4))
        return first + second + (0..<bands).filter { $0 % 2 == 1 }
    }

    /// `S id total me cx cy r kind`, then the `d` chunks, band by band in `order`.
    public static func messages(id: UInt8, data: Data, me: (Double, Double), centre: (Double, Double), r: Int,
                                kind: UInt8) -> [Data] {
        let all = AtlasProto.scene(id: id, data: data, me: me, centre: centre, r: Double(r))
        let head = all[0] + Data([kind])
        let chunks = Array(all.dropFirst())
        var seen = Set<Int>(), out = [head]
        for b in order {
            let lo = b * bandBytes / AtlasProto.chunk, hi = ((b + 1) * bandBytes - 1) / AtlasProto.chunk
            for q in lo...hi where q < chunks.count && seen.insert(q).inserted { out.append(chunks[q]) }
        }
        return out
    }
}

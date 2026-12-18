import Foundation
import simd

// The same cover can be visible on the player, settings and fullscreen preview.
// Serialize cold analysis and retain only a few small thumbnails, never source URLs.
actor ArtworkPaletteCache {
    static let shared = ArtworkPaletteCache()
    private var entries: [([UInt8], ArtworkPalette)] = []

    func palette(for rgba: [UInt8]) throws -> ArtworkPalette {
        try Task.checkCancellation()
        if let index = entries.firstIndex(where: { $0.0 == rgba }) {
            let hit = entries.remove(at: index)
            entries.append(hit)
            return hit.1
        }
        let palette = ArtworkPalette(rgba: rgba)
        if entries.count == 6 { entries.removeFirst() }
        entries.append((rgba, palette))
        return palette
    }
}

struct ArtworkPalette: Sendable, Equatable {
    typealias Color = SIMD3<Float>
    private(set) var primary, secondary, accent, shadow: Color

    func mixed(with next: ArtworkPalette, fraction: Float) -> ArtworkPalette {
        if fraction <= 0 { return self }
        if fraction >= 1 { return next }
        var value = self
        value.primary += (next.primary - primary) * fraction
        value.secondary += (next.secondary - secondary) * fraction
        value.accent += (next.accent - accent) * fraction
        value.shadow += (next.shadow - shadow) * fraction
        return value
    }

    private struct Cluster {
        var weight: Float = 0
        var rgb = Color.zero
        var lab = Color.zero

        mutating func append(_ sample: Cluster) {
            weight += sample.weight
            rgb += sample.rgb * sample.weight
            lab += sample.lab * sample.weight
        }

        mutating func finish() {
            rgb /= weight
            lab /= weight
        }

        var chroma: Float { sqrt(lab.y * lab.y + lab.z * lab.z) }
        var score: Float {
            sqrt(weight) * (0.04 + chroma) * min(1, lab.x * 3)
        }
    }

    private static func okLab(_ rgb: Color) -> Color {
        func linear(_ x: Float) -> Float {
            x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4)
        }
        let v = Color(linear(rgb.x), linear(rgb.y), linear(rgb.z))
        let l = cbrtf(simd_dot(v, Color(0.41222147, 0.53633254, 0.05144599)))
        let m = cbrtf(simd_dot(v, Color(0.21190350, 0.68069955, 0.10739696)))
        let s = cbrtf(simd_dot(v, Color(0.08830246, 0.28171884, 0.62997870)))
        return Color(0.21045426*l + 0.79361779*m - 0.00407205*s,
                     1.97799850*l - 2.42859221*m + 0.45059371*s,
                     0.02590404*l + 0.78277177*m - 0.80867577*s)
    }

    private static func candidates(_ bytes: [UInt8]) -> [Cluster] {
        // Quantize only for histogram indexing. Use the actual mean for each occupied bin.
        var bins = [Cluster](repeating: Cluster(), count: 4096)
        for i in stride(from: 0, to: bytes.count - 3, by: 4) where bytes[i+3] > 0 {
            let r = Int(bytes[i]), g = Int(bytes[i+1]), b = Int(bytes[i+2])
            let index = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            bins[index].rgb += Color(Float(r), Float(g), Float(b)) / 255
            bins[index].weight += 1
        }
        let colors = bins.compactMap { bin -> Cluster? in
            guard bin.weight > 0 else { return nil }
            var c = bin
            c.finish()
            c.lab = okLab(c.rgb)
            if c.lab.x > 0.90 && c.chroma < 0.06 { c.weight *= 0.12 }
            return c
        }
        guard let first = colors.max(by: { $0.weight < $1.weight }) else { return [Cluster(weight: 1)] }
        var centers = [first]
        while centers.count < 6 {
            var best: Float = 0
            var next = first
            for c in colors {
                var distance = Float.greatestFiniteMagnitude
                for seed in centers { distance = min(distance, simd_distance_squared(c.lab, seed.lab)) }
                let score = distance * sqrt(c.weight)
                if score > best { best = score; next = c }
            }
            guard best > 0.0001 else { break }
            centers.append(next)
        }
        for _ in 0..<6 {
            var sums = [Cluster](repeating: Cluster(), count: centers.count)
            for c in colors {
                var index = 0
                var best = Float.greatestFiniteMagnitude
                for j in centers.indices {
                    let distance = simd_distance_squared(c.lab, centers[j].lab)
                    if distance < best { best = distance; index = j }
                }
                sums[index].append(c)
            }
            for j in sums.indices where sums[j].weight > 0 {
                sums[j].finish()
                centers[j] = sums[j]
            }
        }
        let minimum = centers.reduce(Float.zero) { $0 + $1.weight } * 0.008
        return centers.filter { $0.weight >= minimum }
    }

    init(rgba: [UInt8]) {
        let colors = Self.candidates(rgba)
        let main = colors.max { $0.score < $1.score } ?? Cluster()
        func distinct(from chosen: [Cluster]) -> Cluster {
            var best: Float = 0
            var result = main
            for c in colors {
                var distance = Float.greatestFiniteMagnitude
                for other in chosen { distance = min(distance, simd_distance(c.lab, other.lab)) }
                // Avoid letting near-white lettering or a black border become an accent.
                let score = c.score * min(distance, 0.32) * (0.12 + c.chroma)
                if distance > 0.06 && score > best { best = score; result = c }
            }
            return result
        }
        let second = distinct(from: [main])
        let third = distinct(from: [main, second])
        primary = main.rgb
        secondary = second.rgb
        accent = third.rgb
        shadow = (colors.min { $0.lab.x < $1.lab.x } ?? main).rgb
    }
}

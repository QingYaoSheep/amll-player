import MetalKit
import UIKit

/// Replaces the sharp main-glyph layers using their already evaluated geometry.
/// Parent row transforms and the canvas fade mask remain shared with SDR text.
@MainActor
final class LyricsHDRRow {
    struct Piece {
        var rect: CGRect
        var transform: CGAffineTransform
        var rtl: Bool
        var edge: Double
        var feather: Double
        var dark: Double
        var bright: Double
        var receivesHighlight = true
        var glowRadius: Double = 0
        var glowOpacity: Double = 0
        var sourcePaint: LyricsBlossomRunFill.Paint?
    }

    let layer: CAMetalLayer
    private let renderer: LyricsHDRRenderer
    private let atlas: MTLTexture
    private let atlasSize: CGSize
    private let padding: CGFloat
    private var emphasisScratch: LyricsHDRRenderer.EmphasisScratch?

    var estimatedBytes: Int {
        atlas.width * atlas.height * 4
            + Int(layer.drawableSize.width * layer.drawableSize.height) * 8 * 3
            + (emphasisScratch?.bytes ?? 0)
    }

    init?(renderer: LyricsHDRRenderer, image: CGImage, size: CGSize, scale: CGFloat, padding: CGFloat) {
        guard let texture = renderer.glyphTexture(image) else { return nil }
        self.renderer = renderer; atlas = texture; atlasSize = size; self.padding = padding
        layer = renderer.makeLayer(size: CGSize(width: size.width + padding * 2, height: size.height + padding * 2), scale: scale)
        layer.frame.origin = CGPoint(x: -padding, y: -padding)
        layer.allowsNextDrawableTimeout = true
    }

    func draw(pieces: [Piece], emphasis: [LyricsBlossomEmphasisPaint] = [], gain: Double, sharpWeight: Float) -> Bool {
        guard !pieces.isEmpty || !emphasis.isEmpty else { layer.isHidden = true; return false }
        var vertices: [LyricsHDRRenderer.Vertex] = []
        vertices.reserveCapacity(pieces.count * 12)
        let rowViewport = CGRect(x: -padding, y: -padding, width: layer.bounds.width, height: layer.bounds.height)
        func position(_ point: CGPoint, in viewport: CGRect) -> SIMD2<Float> {
            .init(Float((point.x - viewport.minX) / viewport.width * 2 - 1),
                  Float(1 - (point.y - viewport.minY) / viewport.height * 2))
        }
        let corners: [(Double, Double)] = [(0, 0), (0, 1), (1, 0), (1, 0), (0, 1), (1, 1)]
        func append(_ piece: Piece, shadow: Bool, viewport: CGRect) {
            let rect = piece.rect
            let extra = shadow ? piece.glowRadius * 3 : 0
            let extent = rect.insetBy(dx: -extra, dy: -extra)
            let crop = SIMD4<Float>(Float(rect.minX / atlasSize.width), Float(rect.minY / atlasSize.height),
                                    Float(rect.maxX / atlasSize.width), Float(rect.maxY / atlasSize.height))
            for (u, v) in corners {
                let x = extent.minX + u * extent.width
                let y = extent.minY + v * extent.height
                let point = CGPoint(x: x - rect.midX, y: y - rect.midY).applying(piece.transform)
                let alpha = shadow ? piece.glowOpacity : 1
                let source = shadow ? nil : piece.sourcePaint
                vertices.append(.init(
                    position: position(CGPoint(x: point.x + rect.midX, y: point.y + rect.midY), in: viewport),
                    uv: .init(Float(x / atlasSize.width), Float(y / atlasSize.height)),
                    mask: .init(Float(piece.rtl ? rect.maxX - x : x - rect.minX), Float(piece.edge)),
                    appearance: .init(Float(max(0.0001, piece.feather)), source?.back.alpha ?? Float(piece.dark * alpha),
                                      source?.front.alpha ?? Float(piece.bright * alpha), Float(shadow || !piece.receivesHighlight ? 1 : gain)),
                    crop: crop,
                    glow: shadow ? .init(Float(piece.glowRadius / atlasSize.width), Float(piece.glowRadius / atlasSize.height)) : .zero,
                    sourceInk: source.map { .init($0.back.gray, $0.front.gray) } ?? .init(repeating: -1)
                ))
            }
        }
        for piece in pieces where piece.glowRadius > 0 && piece.glowOpacity > 0 {
            append(piece, shadow: true, viewport: rowViewport)
        }
        for piece in pieces {
            append(piece, shadow: false, viewport: rowViewport)
        }
        let base = vertices.indices
        var passes: [LyricsHDRRenderer.EmphasisPass] = []
        if !emphasis.isEmpty {
            let scale = layer.contentsScale
            let extents = emphasis.map { word in
                let margin = word.glow > 0 ? ceil(word.sigma * 3) : 0
                return word.bounds.insetBy(dx: -margin, dy: -margin)
            }
            let width = Int(ceil((extents.map(\.width).max() ?? 0) * scale)) + 2
            let height = Int(ceil((extents.map(\.height).max() ?? 0) * scale)) + 2
            if emphasisScratch.map({ $0.paint.width < width || $0.paint.height < height }) ?? true {
                emphasisScratch = renderer.emphasisScratch(size: .init(width: width, height: height))
            }
            guard let scratch = emphasisScratch else { layer.isHidden = true; return false }
            let size = CGSize(width: CGFloat(scratch.paint.width) / scale, height: CGFloat(scratch.paint.height) / scale)
            for (word, extent) in zip(emphasis, extents) {
                let viewport = CGRect(origin: CGPoint(x: floor(extent.minX * scale) / scale,
                    y: floor(extent.minY * scale) / scale), size: size)
                let start = vertices.count
                for stamp in word.stamps {
                    append(.init(rect: stamp.rect, transform: stamp.transform, rtl: word.rtl, edge: stamp.rect.width,
                                 feather: 0, dark: 1, bright: 1, receivesHighlight: false), shadow: false, viewport: viewport)
                }
                let silhouette = start ..< vertices.count
                func rectangle(_ rect: CGRect, in destination: CGRect, operation: Float, argument: Float) -> Range<Int> {
                    let start = vertices.count
                    let ink = word.ink(gain: gain)
                    for (u, v) in corners {
                        let point = CGPoint(x: rect.minX + u * rect.width, y: rect.minY + v * rect.height)
                        let maskX = word.rtl ? word.bounds.maxX - point.x : point.x - word.bounds.minX
                        vertices.append(.init(position: position(point, in: destination),
                            uv: .init(Float((point.x - viewport.minX) / viewport.width), Float((point.y - viewport.minY) / viewport.height)),
                            mask: .init(Float(maskX), Float(word.edge)),
                            appearance: .init(Float(word.feather), ink.back.alpha, ink.front.alpha, Float(gain)),
                            sourceInk: word.hasRunPaint ? .init(ink.back.gray, ink.front.gray) : .init(repeating: -1),
                            composition: .init(operation, argument)))
                    }
                    return start ..< vertices.count
                }
                let paint = rectangle(word.bounds, in: viewport, operation: 1, argument: Float(word.base))
                let shadow = word.glow > 0 ? rectangle(extent, in: rowViewport, operation: 3, argument: Float(word.glow)) : 0..<0
                let output = rectangle(word.bounds, in: rowViewport, operation: 2, argument: 0)
                passes.append(.init(silhouette: silhouette, paint: paint, shadow: shadow, output: output,
                                    sigma: word.glow > 0 ? Float(word.sigma * scale) : 0))
            }
        }
        guard renderer.render(vertices: vertices, glyphs: atlas, layer: layer, base: base,
                              emphasis: passes, scratch: emphasisScratch) != nil else {
            layer.isHidden = true; return false
        }
        layer.opacity = sharpWeight
        layer.wantsExtendedDynamicRangeContent = gain > 1
        layer.isHidden = false
        return true
    }
}

import QuartzCore
import UIKit

struct LyricsBlossomEmphasisPaint {
    struct Stamp {
        var rect: CGRect
        var transform: CGAffineTransform
    }

    /// The mask stays in line coordinates while glyphs move beneath it.
    var bounds: CGRect
    var edge: Double
    var feather: Double
    var rtl: Bool
    var front: Double
    var back: Double
    var base: Double
    var hasRunPaint: Bool
    var forced: Bool
    var glow: Double
    var sigma: Double
    var stamps: [Stamp]

    func ink(gain: Double) -> LyricsBlossomRunFill.Paint {
        .init(front: front, back: back, brightness: hasRunPaint ? gain : 1, forced: forced)
    }

    func coverage(aboveBase alpha: Double) -> Double { base + alpha * (1 - base) }

    static func glowOpacity(_ amount: Double, paintAlpha: Double) -> Double {
        guard Float(amount) > Float(0.01), Float(paintAlpha) > Float(0.01) else { return 0 }
        return Double((Float(amount) * 255).rounded(.towardZero)) / 255
    }

    static func standardDeviation(uiScale: Double, pixelsPerPoint: Double) -> Double {
        5 * max(1, uiScale) / max(1, pixelsPerPoint)
    }
}

/// All transformed ink is composited before the stationary gradient and halo.
/// Reuse the same atlas and stamp layers as the word animates.
@MainActor
final class LyricsBlossomEmphasisLayer {
    let layer = CALayer()
    private let ink = CALayer()
    private let gradient = CAGradientLayer()
    private var stamps: [CALayer] = []

    init() {
        layer.name = "blossomEmphasis"
        layer.shadowColor = UIColor.white.cgColor
        layer.shadowOffset = .zero
        ink.name = "blossomEmphasisInk"
        ink.mask = gradient
        layer.addSublayer(ink)
    }

    func apply(_ paint: LyricsBlossomEmphasisPaint, image: UIImage, atlas: CGSize, opacity: Float) {
        layer.frame = paint.bounds
        layer.isHidden = false
        layer.opacity = opacity
        layer.shadowRadius = paint.sigma
        layer.shadowOpacity = Float(paint.glow)
        ink.frame = layer.bounds
        gradient.frame = ink.bounds
        let stops = paint.ink(gain: 1)
        let front = paint.coverage(aboveBase: Double(stops.front.alpha))
        let back = paint.coverage(aboveBase: Double(stops.back.alpha))
        gradient.colors = [UIColor.white.withAlphaComponent(front).cgColor,
                           UIColor.white.withAlphaComponent(back).cgColor]
        let width = max(0.0001, paint.bounds.width)
        let start = paint.edge / width, end = (paint.edge + paint.feather) / width
        gradient.startPoint = CGPoint(x: paint.rtl ? 1 - start : start, y: 0.5)
        gradient.endPoint = CGPoint(x: paint.rtl ? 1 - end : end, y: 0.5)
        for (index, stamp) in paint.stamps.enumerated() {
            if index == stamps.count {
                let piece = CALayer()
                piece.contents = image.cgImage
                piece.contentsScale = image.scale
                ink.addSublayer(piece)
                stamps.append(piece)
            }
            let piece = stamps[index], rect = stamp.rect
            piece.contentsRect = CGRect(x: rect.minX / atlas.width, y: rect.minY / atlas.height,
                                        width: rect.width / atlas.width, height: rect.height / atlas.height)
            piece.bounds = CGRect(origin: .zero, size: rect.size)
            piece.position = CGPoint(x: rect.midX - paint.bounds.minX, y: rect.midY - paint.bounds.minY)
            piece.setAffineTransform(stamp.transform)
        }
        while stamps.count > paint.stamps.count { stamps.removeLast().removeFromSuperlayer() }
    }
}

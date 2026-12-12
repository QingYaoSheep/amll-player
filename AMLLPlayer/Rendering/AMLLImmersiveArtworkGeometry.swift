import CoreGraphics

enum AMLLArtworkDisplayPolicy {
    static func fadesImmersiveBottom(reflectionEnabled: Bool, reduceTransparency: Bool) -> Bool {
        !reflectionEnabled && !reduceTransparency
    }

    static func usesStaticLyricsCover(isPhone: Bool, showsLyrics: Bool) -> Bool {
        isPhone && showsLyrics
    }

    static func mountsImmersive(enabled: Bool, reduceMotion: Bool, staticLyricsCover: Bool,
                                selectedImmersive: Bool, portraitViewport: Bool,
                                kind: ArtworkAsset.Kind?, currentTrack: Bool, hasURL: Bool) -> Bool {
        enabled && !reduceMotion && !staticLyricsCover && selectedImmersive && portraitViewport
            && kind == .portraitVideo && currentTrack && hasURL
    }

    static func mountsSquare(enabled: Bool, reduceMotion: Bool, staticLyricsCover: Bool,
                             kind: ArtworkAsset.Kind?, currentTrack: Bool, hasURL: Bool) -> Bool {
        enabled && !reduceMotion && !staticLyricsCover && kind == .squareVideo && currentTrack && hasURL
    }
}

/// Keep the complete portrait frame visible in the page's background viewport.
enum AMLLImmersiveArtworkGeometry {
    static let overlapFraction: CGFloat = 0.34
    static let maximumBlur: CGFloat = 32
    /// Keep the shortened upper fade; the lower region now extends to the viewport edge.
    static let transitionTopInsetFraction: CGFloat = 0.15
    static func transitionFadeStops(solidStart: Double) -> [(location: Double, alpha: Double)] {
        (0 ... 32).map { sample in
            let t = Double(sample) / 32
            let ramp = min(1, t / max(0.001, solidStart))
            return (t, ramp * ramp * (3 - 2 * ramp))
        }
    }

    static let bottomFadeStops: [(location: Double, alpha: Double)] = (0 ... 32).map { sample in
        let t = Double(sample) / 32
        return (t, 1 - t * t * (3 - 2 * t))
    }

    /// The original video fade stays independent of the continuous background blur.
    static let videoFadeStops: [(location: Double, alpha: Double)] = [(0, 1)] + (0 ... 16).map { sample in
        let t = Double(sample) / 16
        return (1 - Double(overlapFraction) + t * Double(overlapFraction), 1 - t * t * (3 - 2 * t))
    }

    static func frame(viewport: CGSize, video: CGSize) -> CGRect {
        guard viewport.width > 0, viewport.height > 0 else { return .zero }
        let source = video.width > 0 && video.height > 0 ? video : CGSize(width: 9, height: 16)
        let scale = min(viewport.width / source.width, viewport.height / source.height)
        let width = source.width * scale
        let height = source.height * scale
        return CGRect(x: (viewport.width - width) / 2, y: 0, width: width, height: height)
    }

    /// Debug width/height resize the container, while the complete video remains aspect-fit.
    /// Reflection and blur must use the visible content rect, not its letterboxing.
    static func fittedFrame(container: CGRect, source: CGSize) -> CGRect {
        guard container.width > 0, container.height > 0, source.width > 0, source.height > 0 else { return .zero }
        let scale = min(container.width / source.width, container.height / source.height)
        let size = CGSize(width: source.width * scale, height: source.height * scale)
        return CGRect(x: container.midX - size.width / 2, y: container.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    static func transitionFrame(video: CGRect, viewportHeight: CGFloat? = nil) -> CGRect {
        let halfHeight = transitionHalfHeight(videoHeight: video.height)
        let top = video.maxY - halfHeight
        let bottom = max(video.maxY, viewportHeight ?? (video.maxY + halfHeight))
        return CGRect(x: video.minX, y: top, width: video.width, height: max(1, bottom - top))
    }

    static func bottomFadeFrame(video: CGRect, viewport: CGSize) -> CGRect {
        let top = video.maxY - transitionHalfHeight(videoHeight: video.height)
        return CGRect(x: 0, y: top, width: viewport.width, height: max(1, viewport.height - top))
    }

    /// Standard Apple Music portrait animated artwork aspect ratio (`motionDetailTall`, 3:4).
    static let portraitReferenceAspect = CGSize(width: 3, height: 4)

    /// Keep the blur transition vertical span consistent with a 3:4 portrait animated cover
    /// when displaying a square or shorter static cover in the same viewport.
    static func blurTransitionReferenceHeight(video: CGRect, viewport: CGSize) -> CGFloat {
        let portraitHeight = frame(viewport: viewport, video: portraitReferenceAspect).height
        return max(video.height, portraitHeight)
    }

    static func transitionHalfHeight(videoHeight: CGFloat) -> CGFloat {
        videoHeight * overlapFraction * (1 - transitionTopInsetFraction)
    }
}

/// Calibrated product constants for the immersive lyrics artwork composition.
enum ImmersiveArtworkPreset {
    static let dimmingOpacity: Double = 0.18
    static let reflectionYOffset: CGFloat = -30
    static let reflectionHeightScale: CGFloat = 0.78
    static let reflectionOpacity: Float = 1.0
    static let blurRadius: CGFloat = 16
    static let topFeatherLength: CGFloat = 0
    static let transitionYOffset: CGFloat = 184
    static let transitionHeightScale: CGFloat = 1.6
    static let transitionOpacity: Double = 1.0

    static func reflectionFrame(cover: CGRect, viewportHeight: CGFloat) -> CGRect {
        let base = ArtworkReflectionGeometry.frame(cover: cover, viewportHeight: viewportHeight)
        guard base.width > 0, base.height > 0 else { return .zero }
        let height = base.height * reflectionHeightScale
        return CGRect(x: base.minX,
                      y: base.midY + reflectionYOffset - height / 2,
                      width: base.width,
                      height: height)
    }
}

/// One continuous background blur region. Its lower area stays at full
/// strength; only the extension above the video/background junction ramps down.
struct ImmersiveBackgroundBlurProfile: Equatable, Sendable {
    let frame: CGRect
    let fullStrengthY: CGFloat

    static func extendingBackground(video: CGRect, viewport: CGSize,
                                    yOffset: CGFloat = ImmersiveArtworkPreset.transitionYOffset,
                                    heightScale: CGFloat = ImmersiveArtworkPreset.transitionHeightScale) -> Self {
        guard viewport.width > 0, viewport.height > 0 else { return .init(frame: .zero, fullStrengthY: 0) }
        let junction = min(viewport.height, max(0, video.maxY))
        let referenceHeight = AMLLImmersiveArtworkGeometry.blurTransitionReferenceHeight(video: video, viewport: viewport)
        let gradientLength = AMLLImmersiveArtworkGeometry.transitionHalfHeight(videoHeight: referenceHeight) * heightScale
        let fullStrengthY = junction + yOffset
        let top = min(viewport.height, max(0, fullStrengthY - gradientLength))
        let height = max(0, viewport.height - top)
        return .init(frame: CGRect(x: 0, y: top, width: viewport.width, height: height),
                     fullStrengthY: fullStrengthY)
    }

    static func extendingBackground(video: CGRect, viewport: CGSize,
                                    adjustment: ImmersiveArtworkLayerAdjustment) -> Self {
        guard viewport.width > 0, viewport.height > 0 else { return .init(frame: .zero, fullStrengthY: 0) }
        let adjustment = adjustment.validated()
        let junction = min(viewport.height, max(0, video.maxY))
        let referenceHeight = AMLLImmersiveArtworkGeometry.blurTransitionReferenceHeight(video: video, viewport: viewport)
        let gradientLength = AMLLImmersiveArtworkGeometry.transitionHalfHeight(videoHeight: referenceHeight) * adjustment.height
        let fullStrengthY = junction + adjustment.y
        let top = min(viewport.height, max(0, fullStrengthY - gradientLength))
        let height = max(0, viewport.height - top)
        let width = viewport.width * adjustment.width
        return .init(frame: CGRect(x: (viewport.width - width) / 2 + adjustment.x,
                                   y: top,
                                   width: width,
                                   height: height),
                     fullStrengthY: fullStrengthY)
    }

    func backgroundOnly(viewportHeight: CGFloat) -> Self {
        .init(frame: CGRect(x: frame.minX, y: 0, width: frame.width, height: max(1, viewportHeight)), fullStrengthY: 0)
    }

    func strength(at y: CGFloat) -> CGFloat {
        let end = max(frame.minY, fullStrengthY)
        guard end > frame.minY else { return 1 }
        return Self.smoothstep((y - frame.minY) / (end - frame.minY))
    }

    /// Only the short upper extension feathers. A full-background blur has no
    /// video junction to reveal and must retain its original opacity.
    func effectiveTopFeatherLength(_ requested: CGFloat) -> CGFloat {
        guard requested.isFinite, requested > 0, frame.minY.isFinite,
              frame.maxY.isFinite, fullStrengthY.isFinite else { return 0 }
        let extensionHeight = max(0, fullStrengthY - frame.minY)
        return min(requested, extensionHeight)
    }

    func topFeatherOpacity(at y: CGFloat, length requested: CGFloat) -> CGFloat {
        let length = effectiveTopFeatherLength(requested)
        guard length > 0 else { return 1 }
        return Self.smoothstep((y - frame.minY) / length)
    }

    private static func smoothstep(_ progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, progress))
        return t * t * (3 - 2 * t)
    }
}

enum ImmersiveArtworkLayer: String, CaseIterable, Identifiable, Codable, Sendable {
    case background, dimming, video, reflection, transition, bottomFade
    var id: String { rawValue }
}

struct ImmersiveArtworkLayerAdjustment: Codable, Equatable, Sendable {
    var enabled = true
    var x = 0.0
    var y = 0.0
    var width = 1.0
    var height = 1.0
    var opacity = 1.0

    func frame(_ original: CGRect) -> CGRect {
        CGRect(x: original.midX + x - original.width * width / 2,
               y: original.midY + y - original.height * height / 2,
               width: original.width * width, height: original.height * height)
    }

    func validated() -> Self {
        var value = self
        func finite(_ value: Double, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
        }
        value.x = finite(x, 0, -1200 ... 1200)
        value.y = finite(y, 0, -1200 ... 1200)
        value.width = finite(width, 1, 0.1 ... 2)
        value.height = finite(height, 1, 0.1 ... 2)
        value.opacity = finite(opacity, 1, 0 ... 1)
        return value
    }
}

/// Calibrated layer composition for the portrait immersive artwork stack.
struct ImmersiveArtworkComposition: Equatable, Sendable {
    var layers: [String: ImmersiveArtworkLayerAdjustment] = [:]
    var blurRadius = 32.0
    var order: [ImmersiveArtworkLayer]?
    var topFeatherLength: Double?

    static var calibratedDefault: Self {
        var value = Self()
        value.blurRadius = Double(ImmersiveArtworkPreset.blurRadius)
        value.topFeatherLength = Double(ImmersiveArtworkPreset.topFeatherLength)
        value[.dimming].opacity = ImmersiveArtworkPreset.dimmingOpacity
        value[.bottomFade] = .init(enabled: false, y: -224, height: 0.17)
        value[.reflection] = .init(
            y: Double(ImmersiveArtworkPreset.reflectionYOffset),
            height: Double(ImmersiveArtworkPreset.reflectionHeightScale),
            opacity: Double(ImmersiveArtworkPreset.reflectionOpacity)
        )
        value[.transition] = .init(
            y: Double(ImmersiveArtworkPreset.transitionYOffset),
            height: Double(ImmersiveArtworkPreset.transitionHeightScale),
            opacity: ImmersiveArtworkPreset.transitionOpacity
        )
        for layer in ImmersiveArtworkLayer.allCases { value[layer] = value[layer] }
        value.order = [.transition, .reflection, .bottomFade, .video, .dimming, .background]
        return value
    }

    var orderedLayers: [ImmersiveArtworkLayer] {
        var result: [ImmersiveArtworkLayer] = []
        for layer in (order ?? Array(ImmersiveArtworkLayer.allCases.reversed())) where !result.contains(layer) {
            result.append(layer)
        }
        for layer in ImmersiveArtworkLayer.allCases.reversed() where !result.contains(layer) {
            result.append(layer)
        }
        return result
    }

    func isBelow(_ layer: ImmersiveArtworkLayer, _ other: ImmersiveArtworkLayer) -> Bool {
        let current = orderedLayers
        guard let layerIndex = current.firstIndex(of: layer),
              let otherIndex = current.firstIndex(of: other) else { return false }
        return layerIndex > otherIndex
    }

    subscript(_ layer: ImmersiveArtworkLayer) -> ImmersiveArtworkLayerAdjustment {
        get {
            var fallback = ImmersiveArtworkLayerAdjustment()
            if layer == .reflection { fallback.opacity = 0.32 }
            if layer == .dimming { fallback.opacity = 0.16 }
            return (layers[layer.rawValue] ?? fallback).validated()
        }
        set { layers[layer.rawValue] = newValue.validated() }
    }

    var validatedBlur: Double { blurRadius.isFinite ? min(80, max(0, blurRadius)) : 32 }

    var validatedTopFeatherLength: Double {
        guard let value = topFeatherLength, value.isFinite else { return 24 }
        return min(80, max(0, value))
    }

    func enablingReflection() -> Self {
        guard !self[.reflection].enabled else { return self }
        var value = self
        value[.reflection].enabled = true
        return value
    }
}

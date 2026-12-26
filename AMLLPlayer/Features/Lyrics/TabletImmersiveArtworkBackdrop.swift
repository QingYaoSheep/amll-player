import AVFoundation
import CoreGraphics
import Foundation
import QuartzCore
import SwiftUI
import UIKit

enum TabletImmersiveEdge: CaseIterable, Hashable, Sendable {
    case top
    case bottom
    case left
    case right
}

/// Pure geometry and 2D blur-ramp profile for iPad `regularExtended` immersive
/// artwork with mirror reflections and variable blur extending on all four edges.
struct TabletImmersiveEdgeProfile: Equatable, Sendable {
    static let defaultBlurRadius: CGFloat = 22
    static let defaultSeamOverlap: CGFloat = 20

    let visibleCover: CGRect
    let viewport: CGSize
    let showsLyrics: Bool
    let rtl: Bool
    var blurRadius: CGFloat = Self.defaultBlurRadius
    var topFadeSpan: CGFloat
    var bottomFadeSpan: CGFloat
    var leftFadeSpan: CGFloat
    var rightFadeSpan: CGFloat

    static func resolve(
        visibleCover: CGRect,
        viewport: CGSize,
        showsLyrics: Bool,
        rtl: Bool = false,
        blurRadius: CGFloat = Self.defaultBlurRadius
    ) -> Self {
        let w = max(1, viewport.width)
        let h = max(1, viewport.height)
        let topSpan = max(44, visibleCover.minY + 32)
        let bottomSpan = max(180, h - visibleCover.maxY + 48)
        let leadingSpan = max(52, visibleCover.minX + 36)
        let trailingSpan: CGFloat
        if showsLyrics {
            let rightEdge = rtl ? visibleCover.minX : visibleCover.maxX
            let distanceFromEdge = rtl ? rightEdge : (w * 0.56 - rightEdge)
            trailingSpan = max(120, min(w * 0.22, max(0, distanceFromEdge) + 96))
        } else {
            let rightGap = w - visibleCover.maxX
            trailingSpan = max(72, min(w * 0.16, max(0, rightGap) + 40))
        }
        let leftSpan = rtl && showsLyrics ? trailingSpan : leadingSpan
        let rightSpan = rtl && showsLyrics ? leadingSpan : trailingSpan
        return Self(
            visibleCover: visibleCover,
            viewport: CGSize(width: w, height: h),
            showsLyrics: showsLyrics,
            rtl: rtl,
            blurRadius: blurRadius.isFinite ? max(0, blurRadius) : Self.defaultBlurRadius,
            topFadeSpan: topSpan,
            bottomFadeSpan: bottomSpan,
            leftFadeSpan: leftSpan,
            rightFadeSpan: rightSpan
        )
    }

    var coreRect: CGRect {
        let insetX = min(visibleCover.width * 0.14, 34)
        let insetY = min(visibleCover.height * 0.14, 34)
        let rightBias = showsLyrics && !rtl ? min(visibleCover.width * 0.08, 28) : 0
        let leftBias = showsLyrics && rtl ? min(visibleCover.width * 0.08, 28) : 0
        let bottomBias = min(visibleCover.height * 0.08, 28)
        let minX = visibleCover.minX + insetX + leftBias
        let maxX = visibleCover.maxX - insetX - rightBias
        let minY = visibleCover.minY + insetY
        let maxY = visibleCover.maxY - insetY - bottomBias
        let safeMaxX = max(minX + 1, maxX)
        let safeMaxY = max(minY + 1, maxY)
        return CGRect(x: minX, y: minY, width: safeMaxX - minX, height: safeMaxY - minY)
    }

    var coverFeatherInsets: (x: CGFloat, y: CGFloat) {
        let overlap = min(Self.defaultSeamOverlap, min(visibleCover.width, visibleCover.height) * 0.25)
        return (
            x: max(10, min(overlap, visibleCover.width * 0.1)),
            y: max(10, min(overlap, visibleCover.height * 0.1))
        )
    }

    func reflectionFrame(for edge: TabletImmersiveEdge) -> CGRect {
        let overlap = min(Self.defaultSeamOverlap, min(visibleCover.width, visibleCover.height) * 0.25)
        switch edge {
        case .top:
            let bottom = min(viewport.height, visibleCover.minY + overlap)
            return CGRect(x: visibleCover.minX, y: 0, width: max(1, visibleCover.width), height: max(1, bottom))
        case .bottom:
            let top = max(0, visibleCover.maxY - overlap)
            return CGRect(
                x: visibleCover.minX,
                y: top,
                width: max(1, visibleCover.width),
                height: max(1, viewport.height - top)
            )
        case .left:
            let right = min(viewport.width, visibleCover.minX + overlap)
            return CGRect(x: 0, y: visibleCover.minY, width: max(1, right), height: max(1, visibleCover.height))
        case .right:
            let left = max(0, visibleCover.maxX - overlap)
            let right = min(viewport.width, visibleCover.maxX + rightFadeSpan)
            return CGRect(
                x: left,
                y: visibleCover.minY,
                width: max(1, right - left),
                height: max(1, visibleCover.height)
            )
        }
    }

    func blurStrength(at point: CGPoint) -> CGFloat {
        let core = coreRect
        let topEnd = max(0, visibleCover.minY - topFadeSpan * 0.35)
        let bottomEnd = min(viewport.height, visibleCover.maxY + bottomFadeSpan * 0.45)
        let leftEnd = max(0, visibleCover.minX - leftFadeSpan * 0.35)
        let rightEnd = min(viewport.width, visibleCover.maxX + rightFadeSpan * 0.55)

        let topT = point.y < core.minY ? Self.smoothstep((core.minY - point.y) / max(1, core.minY - topEnd)) : 0
        let bottomT = point.y > core.maxY
            ? Self.smoothstep((point.y - core.maxY) / max(1, bottomEnd - core.maxY)) : 0
        let leftT = point.x < core.minX ? Self.smoothstep((core.minX - point.x) / max(1, core.minX - leftEnd)) : 0
        let rightT = point.x > core.maxX
            ? Self.smoothstep((point.x - core.maxX) / max(1, rightEnd - core.maxX)) : 0

        let clearFraction = (1 - topT) * (1 - bottomT) * (1 - leftT) * (1 - rightT)
        return min(1, max(0, 1 - clearFraction))
    }

    func scrimFrame() -> CGRect {
        let top = viewport.height * 0.56
        let height = max(1, viewport.height - top)
        if showsLyrics {
            let width = min(viewport.width * 0.58, max(visibleCover.maxX + 48, viewport.width * 0.5))
            let x = rtl ? max(0, viewport.width - width) : 0
            return CGRect(x: x, y: top, width: width, height: height)
        }
        let width = min(viewport.width, max(visibleCover.width + 120, viewport.width * 0.62))
        return CGRect(x: (viewport.width - width) / 2, y: top, width: width, height: height)
    }

    private static func smoothstep(_ progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, progress))
        return t * t * (3 - 2 * t)
    }
}

/// Compact 2D RGBA8 mask builders for `CAFilter("variableBlur")` and soft 4-edge cover feathering.
enum TabletImmersiveVariableBlurMask {
    static func make(profile: TabletImmersiveEdgeProfile, resolution: Int = 96) -> CGImage? {
        let size = max(4, resolution)
        guard profile.viewport.width > 0, profile.viewport.height > 0 else { return nil }
        return makeRGBAImage(width: size, height: size) { col, row in
            let x = (CGFloat(col) + 0.5) / CGFloat(size) * profile.viewport.width
            let y = (CGFloat(row) + 0.5) / CGFloat(size) * profile.viewport.height
            return profile.blurStrength(at: CGPoint(x: x, y: y))
        }
    }

    static func makeCoverEdgeFeather(
        size: CGSize,
        insetX: CGFloat,
        insetY: CGFloat,
        resolution: Int = 96
    ) -> CGImage? {
        let dim = max(4, resolution)
        guard size.width > 0, size.height > 0 else { return nil }
        let fx = max(1, min(size.width * 0.45, insetX))
        let fy = max(1, min(size.height * 0.45, insetY))
        return makeRGBAImage(width: dim, height: dim) { col, row in
            let x = (CGFloat(col) + 0.5) / CGFloat(dim) * size.width
            let y = (CGFloat(row) + 0.5) / CGFloat(dim) * size.height
            let left = smoothstep(x / fx)
            let right = smoothstep((size.width - x) / fx)
            let top = smoothstep(y / fy)
            let bottom = smoothstep((size.height - y) / fy)
            return min(1, max(0, left * right * top * bottom))
        }
    }

    private static func smoothstep(_ progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, progress))
        return t * t * (3 - 2 * t)
    }

    private static func makeRGBAImage(width: Int, height: Int, sample: (Int, Int) -> CGFloat) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0 ..< height {
            for col in 0 ..< width {
                let alpha = min(1, max(0, sample(col, row)))
                let byte = UInt8(clamping: Int((alpha * 255).rounded()))
                let offset = (row * width + col) * 4
                bytes[offset] = byte
                bytes[offset + 1] = byte
                bytes[offset + 2] = byte
                bytes[offset + 3] = byte
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(
                rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

/// WindowServer `CABackdropLayer` 2D variable blur driven by `TabletImmersiveEdgeProfile`.
@MainActor
final class TabletImmersiveBlurView: UIVisualEffectView {
    private struct ProfileKey: Equatable {
        let vx: Int
        let vy: Int
        let vw: Int
        let vh: Int
        let w: Int
        let h: Int
        let showsLyrics: Bool
        let rtl: Bool

        init(_ profile: TabletImmersiveEdgeProfile) {
            vx = Int((profile.visibleCover.minX * 2).rounded())
            vy = Int((profile.visibleCover.minY * 2).rounded())
            vw = Int((profile.visibleCover.width * 2).rounded())
            vh = Int((profile.visibleCover.height * 2).rounded())
            w = Int((profile.viewport.width * 2).rounded())
            h = Int((profile.viewport.height * 2).rounded())
            showsLyrics = profile.showsLyrics
            rtl = profile.rtl
        }
    }

    private var currentProfile: TabletImmersiveEdgeProfile?
    private var currentMaskImage: CGImage?
    private var maskKey: ProfileKey?
    private var blurRadius: CGFloat = TabletImmersiveEdgeProfile.defaultBlurRadius
    private var appliedRadius: CGFloat = -1
    private var activeFilter: NSObject?
    private var activeMode: ImmersiveBackdropBlurView.Mode = .systemMaterialFallback
    private var reassertScheduled = false

    init() {
        super.init(effect: UIBlurEffect(style: .regular))
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
    }

    required init?(coder _: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyFilter(forceReassert: true)
        scheduleDeferredReassert()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let mask, !bounds.isEmpty, mask.frame != bounds {
            mask.frame = bounds
        }
        applyFilter(forceReassert: true)
        scheduleDeferredReassert()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyFilter(forceReassert: true)
        scheduleDeferredReassert()
    }

    func configure(profile: TabletImmersiveEdgeProfile, hidden: Bool) {
        currentProfile = profile
        blurRadius = profile.blurRadius
        isHidden = hidden
        alpha = 1
        if hidden { return }
        applyFilter(forceReassert: false)
    }

    func stop() {
        currentProfile = nil
        currentMaskImage = nil
        maskKey = nil
        appliedRadius = -1
        activeFilter = nil
        reassertScheduled = false
        mask = nil
        if let backdrop = findBackdropLayer(in: layer) {
            backdrop.filters = []
        }
    }

    private func scheduleDeferredReassert() {
        guard !isHidden, window != nil, currentProfile != nil, !reassertScheduled else { return }
        reassertScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.reassertScheduled = false
            self.applyFilter(forceReassert: false)
        }
    }

    private func applyFilter(forceReassert: Bool) {
        guard !isHidden, let profile = currentProfile else { return }
        let nextKey = ProfileKey(profile)
        let maskChanged = nextKey != maskKey
        let radiusChanged = abs(appliedRadius - blurRadius) > 0.01

        guard let backdrop = findBackdropLayer(in: layer) else {
            activeFilter = nil
            activeMode = .systemMaterialFallback
            applyFallbackMask(profile: profile, rebuild: maskChanged)
            maskKey = nextKey
            appliedRadius = blurRadius
            return
        }

        let currentFilters = backdrop.filters as? [NSObject] ?? []
        let filtersDrifted = blurRadius > 0
            && (activeMode == .variableBlur || activeMode == .gaussianBlurFallback)
            && (activeFilter == nil || currentFilters.count != 1 || currentFilters.first !== activeFilter)
        let overlaysDrifted = hasVisibleSystemOverlay(keeping: backdrop)

        guard forceReassert || maskChanged || radiusChanged || filtersDrifted || overlaysDrifted else { return }

        neutralizeSystemOverlays(keeping: backdrop)

        if blurRadius <= 0 {
            backdrop.filters = []
            activeFilter = nil
            mask = nil
            currentMaskImage = nil
            maskKey = nextKey
            appliedRadius = 0
            return
        }

        if maskChanged || currentMaskImage == nil {
            currentMaskImage = TabletImmersiveVariableBlurMask.make(profile: profile)
            maskKey = nextKey
        }

        if let maskImage = currentMaskImage,
           let filter = makeCAFilter(type: "variableBlur")
        {
            filter.setValue(blurRadius as NSNumber, forKey: "inputRadius")
            filter.setValue(maskImage, forKey: "inputMaskImage")
            filter.setValue(true as NSNumber, forKey: "inputNormalizeEdges")
            backdrop.filters = [filter]
            if backdrop.responds(to: NSSelectorFromString("setScale:")) {
                backdrop.setValue(1.0 as NSNumber, forKey: "scale")
            }
            activeFilter = filter
            activeMode = .variableBlur
            appliedRadius = blurRadius
            mask = nil
            return
        }

        if let filter = makeCAFilter(type: "gaussianBlur") {
            filter.setValue(blurRadius as NSNumber, forKey: "inputRadius")
            filter.setValue(true as NSNumber, forKey: "inputNormalizeEdges")
            backdrop.filters = [filter]
            activeFilter = filter
            activeMode = .gaussianBlurFallback
            appliedRadius = blurRadius
            applyFallbackMask(profile: profile, rebuild: maskChanged)
            return
        }

        activeFilter = nil
        activeMode = .systemMaterialFallback
        applyFallbackMask(profile: profile, rebuild: maskChanged)
        appliedRadius = blurRadius
    }

    private func applyFallbackMask(profile: TabletImmersiveEdgeProfile, rebuild: Bool) {
        if rebuild || currentMaskImage == nil {
            currentMaskImage = TabletImmersiveVariableBlurMask.make(profile: profile)
        }
        guard let maskImage = currentMaskImage else { mask = nil; return }
        let imageView = (mask as? UIImageView) ?? UIImageView()
        if rebuild || imageView.image == nil {
            imageView.image = UIImage(cgImage: maskImage)
        }
        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = false
        imageView.frame = bounds.isEmpty ? CGRect(origin: .zero, size: profile.viewport) : bounds
        if rebuild || mask !== imageView {
            mask = imageView
        }
    }

    private func findBackdropLayer(in root: CALayer) -> CALayer? {
        if String(describing: type(of: root)).contains("BackdropLayer") {
            return root
        }
        for sublayer in root.sublayers ?? [] {
            if let found = findBackdropLayer(in: sublayer) {
                return found
            }
        }
        return nil
    }

    private func hasVisibleSystemOverlay(keeping backdropLayer: CALayer) -> Bool {
        subviews.contains { subview in
            !ImmersiveBackdropBlurView.layerTree(subview.layer, contains: backdropLayer)
                && (!subview.isHidden || subview.alpha > 0)
        }
    }

    private func neutralizeSystemOverlays(keeping backdropLayer: CALayer) {
        for subview in subviews {
            let hostsBackdrop = ImmersiveBackdropBlurView.layerTree(subview.layer, contains: backdropLayer)
            subview.alpha = hostsBackdrop ? 1 : 0
            subview.isHidden = !hostsBackdrop
            subview.isUserInteractionEnabled = false
        }
    }

    private func makeCAFilter(type: String) -> NSObject? {
        ImmersiveBackdropBlurView.makeCAFilter(type: type)
    }
}

/// iPad `regularExtended` immersive artwork surface: full-screen dynamic backdrop,
/// single shared-player cover mirrored smoothly onto all four edges (top, bottom,
/// left, right), 2D variable blur haze, and a subtle bottom readability scrim.
struct TabletImmersiveArtworkView: UIViewRepresentable {
    let video: AnimatedArtwork?
    let visibleCover: CGRect
    let viewport: CGSize
    let showsLyrics: Bool
    let rtl: Bool
    let presentsFrame: Bool
    let reduceTransparency: Bool
    let backgroundDimming: Double
    let background: AMLLBackground
    let still: ImmersiveStillFrame?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context _: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        view.configure(
            video: video,
            visibleCover: visibleCover,
            viewport: viewport,
            showsLyrics: showsLyrics,
            rtl: rtl,
            presentsFrame: presentsFrame,
            reduceTransparency: reduceTransparency,
            backgroundDimming: backgroundDimming,
            background: background,
            still: still,
            animation: context.transaction.animation,
            reduceMotion: reduceMotion
        )
    }

    static func dismantleUIView(_ view: Surface, coordinator _: ()) { view.dismantle() }

    final class EdgeReflectionView: UIView {
        let edge: TabletImmersiveEdge
        let contentView = UIView()
        let videoView = ImmersiveArtworkMedia.ReflectionPlayerView()
        let stillView = UIImageView()
        let fadeMask = CAGradientLayer()

        init(edge: TabletImmersiveEdge) {
            self.edge = edge
            super.init(frame: .zero)
            isOpaque = false
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            clipsToBounds = true

            contentView.isOpaque = false
            contentView.isUserInteractionEnabled = false
            addSubview(contentView)

            let flip: CGAffineTransform
            switch edge {
            case .top, .bottom:
                flip = CGAffineTransform(scaleX: 1, y: -1)
            case .left, .right:
                flip = CGAffineTransform(scaleX: -1, y: 1)
            }
            videoView.transform = flip
            stillView.contentMode = .scaleAspectFit
            stillView.transform = flip
            contentView.addSubview(videoView)
            contentView.addSubview(stillView)

            let stops = ArtworkReflectionStyle.fadeStops
            fadeMask.colors = stops.map { UIColor(white: 1, alpha: CGFloat($0.alpha * 0.92)).cgColor }
            fadeMask.locations = stops.map { NSNumber(value: $0.location) }
            switch edge {
            case .top:
                fadeMask.startPoint = CGPoint(x: 0.5, y: 1)
                fadeMask.endPoint = CGPoint(x: 0.5, y: 0)
            case .bottom:
                fadeMask.startPoint = CGPoint(x: 0.5, y: 0)
                fadeMask.endPoint = CGPoint(x: 0.5, y: 1)
            case .left:
                fadeMask.startPoint = CGPoint(x: 1, y: 0.5)
                fadeMask.endPoint = CGPoint(x: 0, y: 0.5)
            case .right:
                fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
                fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
            }
            layer.mask = fadeMask
        }

        required init?(coder _: NSCoder) { nil }

        func layoutReflection(frame: CGRect, cover: CGRect) {
            self.frame = frame
            fadeMask.frame = bounds
            contentView.frame = bounds

            let localCenterX: CGFloat
            let localCenterY: CGFloat
            switch edge {
            case .top:
                localCenterX = cover.midX - frame.minX
                localCenterY = (cover.minY - frame.minY) - cover.height / 2
            case .bottom:
                localCenterX = cover.midX - frame.minX
                localCenterY = (cover.maxY - frame.minY) + cover.height / 2
            case .left:
                localCenterX = (cover.minX - frame.minX) - cover.width / 2
                localCenterY = cover.midY - frame.minY
            case .right:
                localCenterX = (cover.maxX - frame.minX) + cover.width / 2
                localCenterY = cover.midY - frame.minY
            }
            for media in [videoView, stillView] {
                media.bounds = CGRect(origin: .zero, size: cover.size)
                media.center = CGPoint(x: localCenterX, y: localCenterY)
            }
        }
    }

    final class Surface: UIView {
        private var storedVideoSurface: AnimatedArtwork.Surface?
        private var videoSurface: AnimatedArtwork.Surface {
            if let storedVideoSurface { return storedVideoSurface }
            let view = AnimatedArtwork.Surface()
            storedVideoSurface = view
            coverPlane.insertSubview(view, belowSubview: stillSurface)
            return view
        }

        private let backgroundSurface = UIView()
        private let dimmingSurface = UIView()
        private let reflectionPlanes: [EdgeReflectionView] = TabletImmersiveEdge.allCases.map {
            EdgeReflectionView(edge: $0)
        }
        private let coverPlane = UIView()
        private let stillSurface = UIImageView()
        private let coverFeatherMask = UIImageView()
        private let blurSurface = TabletImmersiveBlurView()
        private let scrimSurface = UIView()
        private let scrimLayer = CAGradientLayer()

        private var backgroundHost: UIHostingController<AMLLBackground>?
        private var configuredURL: URL?
        private var stillFrame: ImmersiveStillFrame?
        private var hasVideo = false
        private var configuredVideo = false
        private var appliedProfile: TabletImmersiveEdgeProfile?
        private var appliedFeatherKey: String?
        private var outgoingView: UIView?
        private var outgoingRevision = 0
        private var dismantled = false

        private struct State {
            let video: AnimatedArtwork?
            let visibleCover: CGRect
            let viewport: CGSize
            let showsLyrics: Bool
            let rtl: Bool
            let presentsFrame: Bool
            let reduceTransparency: Bool
            let backgroundDimming: Double
            let background: AMLLBackground
            let still: ImmersiveStillFrame?
            let animation: Animation?
            let reduceMotion: Bool
        }
        private var lastState: State?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = false
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            clipsToBounds = true

            backgroundSurface.isOpaque = false
            backgroundSurface.isUserInteractionEnabled = false
            addSubview(backgroundSurface)

            dimmingSurface.isOpaque = false
            dimmingSurface.isUserInteractionEnabled = false
            addSubview(dimmingSurface)

            for plane in reflectionPlanes {
                addSubview(plane)
            }

            coverPlane.isOpaque = false
            coverPlane.isUserInteractionEnabled = false
            stillSurface.contentMode = .scaleAspectFit
            coverPlane.addSubview(stillSurface)
            coverFeatherMask.contentMode = .scaleToFill
            coverFeatherMask.isUserInteractionEnabled = false
            coverPlane.mask = coverFeatherMask
            addSubview(coverPlane)

            addSubview(blurSurface)

            scrimSurface.isOpaque = false
            scrimSurface.isUserInteractionEnabled = false
            scrimLayer.startPoint = CGPoint(x: 0.5, y: 0)
            scrimLayer.endPoint = CGPoint(x: 0.5, y: 1)
            scrimLayer.colors = [
                UIColor.black.withAlphaComponent(0.0).cgColor,
                UIColor.black.withAlphaComponent(0.16).cgColor,
                UIColor.black.withAlphaComponent(0.34).cgColor,
            ]
            scrimLayer.locations = [0, 0.45, 1]
            scrimSurface.layer.addSublayer(scrimLayer)
            addSubview(scrimSurface)
        }

        required init?(coder _: NSCoder) { nil }

        func configure(
            video: AnimatedArtwork?,
            visibleCover: CGRect,
            viewport: CGSize,
            showsLyrics: Bool,
            rtl: Bool,
            presentsFrame: Bool,
            reduceTransparency: Bool,
            backgroundDimming: Double,
            background: AMLLBackground,
            still: ImmersiveStillFrame?,
            animation: Animation?,
            reduceMotion: Bool
        ) {
            guard !dismantled else { return }
            lastState = State(
                video: video,
                visibleCover: visibleCover,
                viewport: viewport,
                showsLyrics: showsLyrics,
                rtl: rtl,
                presentsFrame: presentsFrame,
                reduceTransparency: reduceTransparency,
                backgroundDimming: backgroundDimming,
                background: background,
                still: still,
                animation: animation,
                reduceMotion: reduceMotion
            )
            applyState()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachBackgroundController()
            applyState()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            applyState()
        }

        private func attachBackgroundController() {
            guard window != nil, let host = backgroundHost, host.parent == nil else { return }
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController {
                    controller.addChild(host)
                    host.didMove(toParent: controller)
                    return
                }
                responder = current.next
            }
        }

        private func applyState() {
            guard !dismantled, let state = lastState else { return }
            guard window != nil, bounds.width > 0, bounds.height > 0 else { return }

            let changesMedia = appliedProfile != nil
                && (configuredURL != state.video?.url || (stillFrame != nil && stillFrame?.image !== state.still?.image))
            if changesMedia {
                triggerOutgoingCrossfade(reduceMotion: state.reduceMotion)
            }

            configuredURL = state.video?.url
            hasVideo = state.video != nil

            if stillFrame?.image !== state.still?.image {
                stillFrame = state.still
                let uiImage = state.still.map { UIImage(cgImage: $0.image) }
                stillSurface.image = uiImage
                for plane in reflectionPlanes {
                    plane.stillView.image = uiImage
                }
            }

            if let host = backgroundHost {
                host.rootView = state.background
            } else {
                let host = UIHostingController(rootView: state.background)
                host.safeAreaRegions = []
                host.view.backgroundColor = .clear
                host.view.isOpaque = false
                backgroundSurface.addSubview(host.view)
                backgroundHost = host
                attachBackgroundController()
            }

            if let video = state.video {
                videoSurface.onFailure = video.onFailure
                videoSurface.onState = video.onState
                videoSurface.onFirstFrame = video.onFirstFrame
            }

            let profile = TabletImmersiveEdgeProfile.resolve(
                visibleCover: state.visibleCover,
                viewport: bounds.size,
                showsLyrics: state.showsLyrics,
                rtl: state.rtl
            )
            let animate = appliedProfile != nil && state.animation != nil && !state.reduceMotion
            let applyLayout = {
                self.backgroundSurface.frame = self.bounds
                self.backgroundHost?.view.frame = self.backgroundSurface.bounds

                let isApple = state.background.mode.isAppleBackdrop
                self.dimmingSurface.frame = self.bounds
                self.dimmingSurface.isHidden = isApple || state.backgroundDimming <= 0
                self.dimmingSurface.backgroundColor = UIColor.black.withAlphaComponent(
                    CGFloat(max(0, min(1, state.backgroundDimming)))
                )

                self.coverPlane.frame = profile.visibleCover
                self.storedVideoSurface?.frame = self.coverPlane.bounds
                self.stillSurface.frame = self.coverPlane.bounds
                self.stillSurface.isHidden = self.stillFrame == nil
                self.stillSurface.alpha = self.hasVideo && state.presentsFrame ? 0 : 1
                self.storedVideoSurface?.isHidden = !self.hasVideo

                let insets = profile.coverFeatherInsets
                let featherKey = "\(Int(profile.visibleCover.width))x\(Int(profile.visibleCover.height))-\(Int(insets.x))-\(Int(insets.y))"
                if featherKey != self.appliedFeatherKey {
                    self.appliedFeatherKey = featherKey
                    if let cg = TabletImmersiveVariableBlurMask.makeCoverEdgeFeather(
                        size: profile.visibleCover.size,
                        insetX: insets.x,
                        insetY: insets.y
                    ) {
                        self.coverFeatherMask.image = UIImage(cgImage: cg)
                    }
                }
                self.coverFeatherMask.frame = self.coverPlane.bounds

                let presentsMedia = state.presentsFrame || self.stillFrame != nil
                for plane in self.reflectionPlanes {
                    plane.isHidden = !presentsMedia
                    plane.stillView.isHidden = self.stillFrame == nil
                    plane.stillView.alpha = self.hasVideo && state.presentsFrame ? 0 : 1
                    plane.videoView.isHidden = !self.hasVideo
                    plane.videoView.playerLayer.videoGravity = .resizeAspect
                    plane.layoutReflection(
                        frame: profile.reflectionFrame(for: plane.edge),
                        cover: profile.visibleCover
                    )
                }

                self.blurSurface.frame = self.bounds
                self.blurSurface.configure(
                    profile: profile,
                    hidden: state.reduceTransparency || !presentsMedia || profile.blurRadius <= 0
                )

                self.scrimSurface.frame = profile.scrimFrame()
                self.scrimLayer.frame = self.scrimSurface.bounds
                self.scrimSurface.isHidden = state.reduceTransparency || !presentsMedia
            }

            if animate, let animation = state.animation {
                UIView.animate(animation) { applyLayout() }
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                applyLayout()
                CATransaction.commit()
            }
            appliedProfile = profile

            if let video = state.video {
                configuredVideo = true
                videoSurface.configure(
                    url: video.url,
                    active: video.active,
                    allowCellular: video.allowCellular,
                    gravity: .resizeAspect,
                    fadesBottom: false
                )
                for plane in reflectionPlanes {
                    videoSurface.attachReflection(to: plane.videoView.playerLayer)
                }
            } else if configuredVideo {
                if let storedVideoSurface {
                    for plane in reflectionPlanes {
                        storedVideoSurface.detachReflection(plane.videoView.playerLayer)
                    }
                    storedVideoSurface.stop()
                    storedVideoSurface.removeFromSuperview()
                }
                for plane in reflectionPlanes {
                    plane.videoView.playerLayer.player = nil
                }
                storedVideoSurface = nil
                configuredVideo = false
            }
        }

        private func triggerOutgoingCrossfade(reduceMotion: Bool) {
            clearOutgoing()
            guard !reduceMotion, window != nil else { return }
            guard let snapshot = coverPlane.snapshotView(afterScreenUpdates: false) else { return }
            snapshot.frame = coverPlane.bounds
            snapshot.isUserInteractionEnabled = false
            outgoingRevision &+= 1
            let ticket = outgoingRevision
            outgoingView = snapshot
            coverPlane.addSubview(snapshot)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.outgoingRevision == ticket else { return }
                    self.clearOutgoing()
                }
            }
            snapshot.layer.opacity = 0
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = Float(1)
            animation.toValue = Float(0)
            animation.duration = LyricsPageMotion.contentDuration
            animation.timingFunction = LyricsPageMotion.contentTimingFunction
            snapshot.layer.add(animation, forKey: "tabletImmersiveOutgoing")
            CATransaction.commit()
        }

        private func clearOutgoing() {
            outgoingRevision &+= 1
            outgoingView?.layer.removeAnimation(forKey: "tabletImmersiveOutgoing")
            outgoingView?.removeFromSuperview()
            outgoingView = nil
        }

        func stop() {
            clearOutgoing()
            configuredURL = nil
            lastState = nil
            appliedProfile = nil
            appliedFeatherKey = nil
            if let storedVideoSurface {
                for plane in reflectionPlanes {
                    storedVideoSurface.detachReflection(plane.videoView.playerLayer)
                }
                storedVideoSurface.stop()
                storedVideoSurface.removeFromSuperview()
            }
            storedVideoSurface = nil
            for plane in reflectionPlanes {
                plane.videoView.playerLayer.player = nil
                plane.stillView.image = nil
            }
            configuredVideo = false
            hasVideo = false
            stillFrame = nil
            stillSurface.image = nil
            blurSurface.stop()
            if let host = backgroundHost {
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
            }
            backgroundHost = nil
        }

        func dismantle() {
            dismantled = true
            stop()
        }
    }
}

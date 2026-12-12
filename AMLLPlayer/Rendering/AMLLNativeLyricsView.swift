import CoreImage
import CryptoKit
import SwiftUI
import UIKit

/// Native AMLL lyric canvas used by the real lyric page and the deterministic
/// Debug preview. The legacy renderer remains available as a comparison path.
struct AMLLNativeLyricsView: UIViewRepresentable {
    var document: LyricsDocument
    var documentVersion: Int? = nil
    var configuration: LyricsRenderConfiguration
    var input: AMLLPlayerInput
    var position: () -> Double
    var playbackFrame: (() -> LyricsPlaybackFrame)? = nil
    var interaction: (AMLLInteraction) -> Void
    var canSeek = true
    var active = true
    var targetFPS = 120
    var resumeToken = 0
    var fadeTop: CGFloat?
    var created: (AMLLNativeCanvas) -> Void = { _ in }
    var browsing: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func makeUIView(context _: Context) -> AMLLNativeCanvas {
        let view = AMLLNativeCanvas()
        DispatchQueue.main.async { created(view) }
        return view
    }

    func updateUIView(_ view: AMLLNativeCanvas, context _: Context) {
        view.position = position
        view.playbackFrame = playbackFrame
        view.onInteraction = interaction
        view.onBrowsing = browsing
        view.fadeTop = fadeTop
        view.setFrameRate(targetFPS)
        view.configure(document: document, documentVersion: documentVersion, configuration: configuration, input: input, active: active,
                       reduceMotion: reduceMotion, reduceTransparency: reduceTransparency, canSeek: canSeek)
        view.resumeFollowing(token: resumeToken)
    }

    static func dismantleUIView(_ view: AMLLNativeCanvas, coordinator _: ()) {
        view.stop()
    }
}

@MainActor
final class AMLLNativeCanvas: UIView {
    var drivesFramesExternally = false
    var exportRasterScale: CGFloat = 1
    private var desktopSettings: DesktopLyricsSettings?
    private var rasterScale: CGFloat { drivesFramesExternally ? exportRasterScale : (window?.screen.scale ?? 2) }
    private var rendersOffscreenOrAttached: Bool { drivesFramesExternally || window != nil }

    var fadeTop: CGFloat? {
        didSet {
            if oldValue != fadeTop {
                setNeedsLayout()
            }
        }
    }

    private let viewportFade = CAGradientLayer()
    private let viewportUpperFade = CAGradientLayer()
    @MainActor private final class LinkTarget: NSObject {
        weak var owner: AMLLNativeCanvas?
        @objc func tick(_ link: CADisplayLink) {
            owner?.tick(link)
        }
    }

    var position: () -> Double = { 0 }
    var playbackFrame: (() -> LyricsPlaybackFrame)?
    private let canvasID = UUID()
    private var playbackReanchorRequired = false
    private var sampledConfirmation: PlaybackSeekConfirmation?
    var onInteraction: (AMLLInteraction) -> Void = { _ in }
    var onBrowsing: (Bool) -> Void = { _ in }
    private var source: LyricsDocument?
    private var sourceVersion: Int?
    private var display: AMLLDisplayDocument?
    private var configuration = LyricsRenderConfiguration()
    private lazy var auxiliaryFade: LyricsAuxiliaryFade = {
        let fade = LyricsAuxiliaryFade()
        fade.didFinish = { [weak self, weak fade] in
            guard let self, let fade else { return }
            self.dirty = self.dirty || self.lastLayoutKey?.settings != Self.layoutSettings(fade.layoutConfiguration(self.configuration))
            self.needsFrame = true; self.setNeedsLayout(); self.syncLink()
        }
        return fade
    }()
    private var input = AMLLPlayerInput(position: 0, playing: false)
    private var engine: AMLLFrameEngine?
    struct RowLayouts {
        var original: AMLLCoreTextLayout
        var romanization: AMLLCoreTextLayout?
        var romanizationCue: RomanizationTTMLTrack.Cue?
        var alignedRomanization: Bool
        var projectedRomanizationLine: LyricLine? = nil
        var romanizationLine: LyricLine? { projectedRomanizationLine ?? romanizationCue?.line }
        var hidesInlineRomanization: Bool { alignedRomanization || projectedRomanizationLine != nil }
        var usesLegacyOverlay: Bool { alignedRomanization && projectedRomanizationLine == nil }
        @MainActor var auxiliarySlots: [LyricsAuxiliaryKind: CGFloat] {
            var result = original.auxiliaryRegions.compactMapValues { rects in rects.map(\.minY).min().map { $0 - original.mainOrigin.y } }
            if romanization != nil, let y = original.romanizationSlotY { result[.romanization] = y - original.mainOrigin.y }
            return result
        }
    }
    private var layouts: [Int: RowLayouts] = [:]
    private var romanizationCues: [Int: RomanizationTTMLTrack.Cue] = [:]
    private var heights: [Double] = []
    private var rowViews: [Int: AMLLCompositeRow] = [:]
    private var auxiliaryBlurStarters: [Int: LyricsAuxiliaryBlurStarter] = [:]
    private var auxiliaryLayoutPreparation: UUID?
    private let auxiliaryReflow = LyricsAuxiliaryReflow()
    private let auxiliarySlotReflow = LyricsAuxiliaryReflow()
    private var targetMainOrigins: [Int: CGPoint] = [:]
    private var targetAuxiliarySlots: [Int: [LyricsAuxiliaryKind: CGFloat]] = [:]
    #if DEBUG
        var auxiliaryNormalPreparationDelay = 0.0
        var auxiliaryVisibilitySnapshot: (translation: Double, waiting: Bool) {
            (auxiliaryFade.value(.translation), auxiliaryFade.isWaiting(.translation))
        }
        var auxiliaryRowMainPositions: [Int: CGFloat] { rowViews.mapValues { $0.modelMainPosition(in: layer) } }
        var auxiliaryRowSlots: [Int: [LyricsAuxiliaryKind: CGFloat]] { rowViews.mapValues(\.renderedAuxiliarySlots) }
    #endif
    private var retainedRows: [Int: AMLLCompositeRow] = [:]
    private var retainedOrder: [Int] = []
    private var preparedRows: [Int: AMLLPreparedCompositeImages] = [:]
    private var preparedOrder: [Int] = []
    private var preparingRows = Set<Int>()
    private var prewarmGeneration = 0
    private var prewarmTask: Task<Void, Never>?
    private var blurTask: Task<Void, Never>?

    private func invalidateRasterWork() {
        prewarmGeneration &+= 1
        prewarmTask?.cancel()
        prewarmTask = nil
        blurTask?.cancel()
        blurTask = nil
        blurRefreshInFlight = false
    }
    private var blurRefreshInFlight = false
    private var blurLevelChangedAt = -Double.infinity
    private var lastVisibleCenter: Int?
    private var link: CADisplayLink?
    private var linkTarget: LinkTarget?
    private var lastTick = 0.0
    private var dirty = true
    private var lastLayoutKey: LayoutKey?
    private var needsFrame = true
    private var lastHeadroom = 1.0
    private var lastHeadroomCheck = 0.0
    private var fadeSize = CGSize.zero
    private var appliedFadeTop: CGFloat?
    private var active = true
    private var canSeek = true
    private var reduceMotion = false
    private var reduceTransparency = false
    private var lastTranslation: CGFloat = 0
    private var resumeToken = 0
    private var targetFPS = 120
    private var framesInSample = 0
    private var sampleDuration = 0.0
    private var sampleWork = 0.0
    var performanceRecordingEnabled = false {
        didSet { if performanceRecordingEnabled != oldValue { performanceRecorder.reset() } }
    }
    private let performanceRecorder = AMLLFramePerformanceRecorder()
    private var pendingLayoutMilliseconds = 0.0
    private var pendingRasterMilliseconds = 0.0
    private(set) var layoutBuildCount = 0
    private var hasDuet = false
    private let dots = AMLLInterludeDotsView()
    private lazy var hdrRenderer = LyricsHDRRenderer()
    private var hdrTime: Double?
    private var hdrSeekRevision = 0
    private var hdrWasPlaying = false
    private var hdrOffset = 0.0
    #if DEBUG
        var hdrCapabilitiesOverride: LyricsHDRCapabilities?
        private(set) var hdrFrameState: LyricsHDRFrameState?
        private var controlledReplay = false
    #endif
    private(set) var frameState: AMLLFrameState?
    #if DEBUG
        var frameObserver: ((AMLLFrameState) -> Void)?
    #endif
    private(set) var measuredFPS = 0.0
    private(set) var frameMilliseconds = 0.0
    var visibleRowCount: Int {
        rowViews.count
    }

    var cachedLayoutCount: Int {
        layouts.count
    }

    var performanceSummary: AMLLFramePerformance {
        performanceRecorder.summary(targetFPS: min(targetFPS, window?.screen.maximumFramesPerSecond ?? 60))
    }

    #if DEBUG
        func exportPerformanceSamples() -> Data? {
            struct Export: Codable {
                var sourceID: String?
                var documentHash: String?
                var viewport: CGSize
                var displayScale: CGFloat
                var configuration: LyricsRenderConfiguration
                var summary: AMLLFramePerformance
                var samples: [AMLLFramePerformance.Sample]
            }
            let documentEncoder = JSONEncoder()
            documentEncoder.outputFormatting = [.sortedKeys]
            let documentHash = source.flatMap { try? documentEncoder.encode($0) }
                .map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
            return try? JSONEncoder().encode(Export(sourceID: source?.candidate.id,
                                                    documentHash: documentHash,
                                                    viewport: bounds.size,
                                                    displayScale: window?.screen.scale ?? 1,
                                                    configuration: configuration,
                                                    summary: performanceSummary,
                                                    samples: performanceRecorder.samples))
        }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = true
        addSubview(dots)
        dots.isHidden = true
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        NotificationCenter.default.addObserver(self, selector: #selector(releaseOffscreenResources),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshAfterActivation),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (view: AMLLNativeCanvas, _: UITraitCollection) in
            view.dirty = true; view.setNeedsLayout()
        }
    }

    required init?(coder _: NSCoder) {
        nil
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func releaseOffscreenResources() {
        retainedRows.removeAll()
        retainedOrder.removeAll()
        #if DEBUG
            installedAt.removeAll(); firstSubmittedAt.removeAll()
        #endif
        invalidateRasterWork()
        preparedRows.removeAll()
        preparedOrder.removeAll()
        preparingRows.removeAll()
        let visible = Set(rowViews.keys)
        layouts = layouts.filter { visible.contains($0.key) }
        needsFrame = true
        syncLink()
    }

    @objc private func refreshAfterActivation() {
        rowViews.values.forEach { $0.invalidateVisualCache() }
        needsFrame = true
        syncLink()
    }

    func configure(document: LyricsDocument, documentVersion: Int? = nil,
                   configuration: LyricsRenderConfiguration, input: AMLLPlayerInput,
                   active: Bool, reduceMotion: Bool, reduceTransparency: Bool = false, canSeek: Bool = true,
                   desktopSettings: DesktopLyricsSettings? = nil)
    {
        let documentChanged = documentVersion.map { sourceVersion != $0 } ?? (source != document)
        let changedAuxiliary: Set<LyricsAuxiliaryKind> = Set(LyricsAuxiliaryKind.allCases.filter {
            $0 == .translation ? self.configuration.translation != configuration.translation : self.configuration.romanization != configuration.romanization
        })
        if documentChanged || reduceMotion || self.input.seekRevision != input.seekRevision { auxiliaryReflow.reset(); auxiliarySlotReflow.reset() }
        else if !changedAuxiliary.isEmpty {
            auxiliaryReflow.capture(rowViews.mapValues { $0.mainPosition(in: layer) }, kinds: changedAuxiliary)
            let slots = rowViews.flatMap { index, row in row.presentedAuxiliarySlots.map { (LyricsAuxiliaryMotion.slotKey(row: index, kind: $0.key), $0.value) } }
            auxiliarySlotReflow.capture(Dictionary(uniqueKeysWithValues: slots), kinds: changedAuxiliary)
        }
        let oldLayoutSettings = Self.layoutSettings(auxiliaryFade.layoutConfiguration(self.configuration))
        if documentChanged { auxiliaryFade.reset(configuration) }
        else { auxiliaryFade.update(configuration, animated: active && rendersOffscreenOrAttached, reduceMotion: reduceMotion) }
        let regroup = self.configuration.animationStyle != configuration.animationStyle
            && document.lines.contains(where: \.isBackground)
        if documentChanged || regroup || self.configuration.obsceneWordMask != configuration.obsceneWordMask {
            hdrTime = nil
            source = document
            sourceVersion = documentVersion
            romanizationCues = Dictionary(document.romanizationTTMLTrack?.cues.map {
                ($0.sourceLineIndex, $0)
            } ?? [], uniquingKeysWith: { _, newest in newest })
            var displayLines = document.lines
            // A generated cue replaces provider pronunciation only in the
            // display copy. The original lyric and fallback stay untouched.
            for index in romanizationCues.keys where displayLines.indices.contains(index) {
                displayLines[index].romanization = ""
                for wordIndex in displayLines[index].words.indices {
                    displayLines[index].words[wordIndex].romanWord = nil
                }
            }
            display = AMLLDisplayDocument(lines: (configuration.obsceneWordMask ?? .init()).apply(to: displayLines),
                                          blossom: configuration.animationStyle == .appleMusic164)
            engine = nil; dirty = true
            fadeSize = .zero
            hasDuet = display?.lines.contains(where: \.isDuet) ?? false
        }
        let configurationChanged = self.configuration != configuration || self.desktopSettings != desktopSettings
        if self.configuration.tabletTypography != configuration.tabletTypography
            || self.configuration.animationStyle != configuration.animationStyle
            || !changedAuxiliary.isEmpty || self.desktopSettings?.mode != desktopSettings?.mode {
            fadeSize = .zero
            setNeedsLayout()
        }
        if self.configuration.lyricBlurLevel != configuration.lyricBlurLevel {
            blurLevelChangedAt = CACurrentMediaTime()
        }
        if oldLayoutSettings != Self.layoutSettings(auxiliaryFade.layoutConfiguration(configuration)) || !changedAuxiliary.isEmpty {
            if auxiliaryLayoutPreparation == nil, !changedAuxiliary.isEmpty {
                auxiliaryLayoutPreparation = auxiliaryFade.beginPreparation(changedAuxiliary)
            }
            dirty = true; needsFrame = true
        }
        if configurationChanged {
            needsFrame = true
        }
        let accessibilityChanged = self.reduceMotion != reduceMotion || self.reduceTransparency != reduceTransparency
        if self.active != active {
            needsFrame = true
            if active { rowViews.values.forEach { $0.invalidateVisualCache() } }
        }
        if self.canSeek != canSeek { needsFrame = true }
        if accessibilityChanged
            || self.input.seekRevision != input.seekRevision || self.input.seekPosition != input.seekPosition
            || self.input.playing != input.playing
            || self.input.offset != input.offset || self.input.event != input.event
            || self.input.position != input.position {
            needsFrame = true
        }
        self.desktopSettings = desktopSettings
        self.configuration = configuration; self.input = input; self.active = active
        self.canSeek = canSeek; self.reduceMotion = reduceMotion; self.reduceTransparency = reduceTransparency
        if dirty { setNeedsLayout() }
        else if configurationChanged || accessibilityChanged {
            engine?.resize(environment: renderEnvironment(), heights: heights)
        }
        syncLink()
        #if DEBUG
            if !drivesFramesExternally, link == nil, !controlledReplay, needsFrame, !dirty { draw(delta: 0) }
        #endif
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if fadeSize != bounds.size || appliedFadeTop != fadeTop {
            updateViewportFade()
            fadeSize = bounds.size
            appliedFadeTop = fadeTop
        }
        guard bounds.width > 0, bounds.height > 0, let display else { return }
        let layoutKey = currentLayoutKey()
        var replacedAuxiliaryRows = false
        var resizedKey = lastLayoutKey
        resizedKey?.viewport.height = layoutKey.viewport.height
        if !dirty, engine != nil, resizedKey == layoutKey, lastLayoutKey != layoutKey {
            // Height affects the viewport and focus, but not Core Text line breaking.
            lastLayoutKey = layoutKey
            engine?.resize(environment: renderEnvironment(), heights: heights)
        } else if dirty || lastLayoutKey != layoutKey {
            let auxiliaryChanged = lastLayoutKey?.settings.translation != layoutKey.settings.translation
                || lastLayoutKey?.settings.romanization != layoutKey.settings.romanization
                || lastLayoutKey?.targetTranslation != layoutKey.targetTranslation
                || lastLayoutKey?.targetRomanization != layoutKey.targetRomanization
            replacedAuxiliaryRows = engine != nil && auxiliaryChanged
            auxiliaryBlurStarters = engine != nil && auxiliaryChanged
                ? rowViews.compactMapValues { $0.captureAuxiliaryBlur() } : [:]
            dirty = false
            lastLayoutKey = layoutKey
            layouts.removeAll()
            rowViews.values.forEach { $0.removeFromSuperview() }; rowViews.removeAll()
            retainedRows.removeAll(); retainedOrder.removeAll()
            #if DEBUG
            installedAt.removeAll(); firstSubmittedAt.removeAll()
        #endif
            invalidateRasterWork()
            preparedRows.removeAll(); preparedOrder.removeAll(); preparingRows.removeAll()
            lastVisibleCenter = nil
            targetMainOrigins.removeAll()
            targetAuxiliarySlots.removeAll()
            let retained = auxiliaryFade.layoutConfiguration(configuration)
            let targetDiffers = retained.translation != configuration.translation || retained.romanization != configuration.romanization
            heights = display.lines.indices.map { index in
                let target = makeLayout(index, configurationOverride: targetDiffers ? configuration : nil)
                targetMainOrigins[index] = target.original.mainOrigin
                targetAuxiliarySlots[index] = target.auxiliarySlots
                return target.original.size.height
            }
            let environment = renderEnvironment()
            if engine == nil {
                engine = AMLLFrameEngine(document: display, environment: environment, heights: heights)
                PlaybackSeekDiagnostics.shared.record("canvas-engine-created", actual: input.position, canvas: canvasID)
            } else {
                engine?.resize(environment: environment, heights: heights)
            }
        }
        needsFrame = true
        syncLink()
        // Debug's explicit replay has no display link. Production commits the
        // new size and the first frame together on the next CADisplayLink tick.
        if !drivesFramesExternally && (link == nil || auxiliaryLayoutPreparation != nil || replacedAuxiliaryRows) { draw(delta: 0) }
    }

    func auxiliaryPixelsReady() { needsFrame = true; syncLink() }

    private struct LayoutSettings: Equatable {
        var translation: Bool
        var romanization: Bool
        var romanizationFirst: Bool
        var fontSize: Double
        var sizePreset: AMLLLyricSizePreset?
        var bold: Bool
        var tracking: Double
        var horizontalPadding: Double?
        var paragraphSpacing: Double?
        var tabletDensity: Double?
        var auxiliaryScale: Double?
        var animatedRomanization: Bool
    }

    private struct LayoutKey: Equatable {
        var targetTranslation: Bool
        var targetRomanization: Bool
        var documentVersion: Int?
        var viewport: CGSize
        var displayScale: CGFloat
        var pointSize: CGFloat
        var inset: CGFloat
        var boldText: Bool
        var direction: UIUserInterfaceLayoutDirection
        var locale: String
        var desktopCentersLines: Bool
        var settings: LayoutSettings
    }

    private func currentLayoutKey() -> LayoutKey {
        .init(targetTranslation: configuration.translation, targetRomanization: configuration.romanization,
              documentVersion: sourceVersion, viewport: bounds.size,
              displayScale: drivesFramesExternally ? rasterScale : (window?.screen.scale ?? 1),
              pointSize: resolvedPointSize, inset: inset,
              boldText: traitCollection.legibilityWeight == .bold,
              direction: effectiveUserInterfaceLayoutDirection,
              locale: Locale.current.identifier,
              desktopCentersLines: desktopSettings?.alignment == .centered,
              settings: Self.layoutSettings(auxiliaryFade.layoutConfiguration(configuration)))
    }

    private static func layoutSettings(_ value: LyricsRenderConfiguration) -> LayoutSettings {
        .init(translation: value.translation, romanization: value.romanization,
              romanizationFirst: value.romanizationFirst, fontSize: value.fontSize,
              sizePreset: value.sizePreset, bold: value.bold, tracking: value.tracking,
              horizontalPadding: value.horizontalPadding,
              paragraphSpacing: value.paragraphSpacing, tabletDensity: value.tabletTypography?.density,
              auxiliaryScale: value.auxiliaryScale,
              animatedRomanization: value.romanization && value.animationStyle == .appleMusic164)
    }

    private func updateViewportFade() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if configuration.animationStyle == .appleMusic164, bounds.height > 0,
           desktopSettings?.mode != .singleLine,
           let tablet = configuration.tabletTypography {
            let alternate = (configuration.translation && (source?.translationCoverage ?? 0) > 0)
                || (configuration.romanization && (source?.romanizationCoverage ?? 0) > 0)
            let source = tablet.blossomFeather(height: bounds.height, alternate: alternate)
            installViewportGradient(viewportUpperFade, range: source.top, entering: true)
            installViewportGradient(viewportFade, range: source.bottom, entering: false)
            viewportFade.mask = viewportUpperFade
            layer.mask = viewportFade
            return
        }
        viewportFade.mask = nil
        if let tablet = configuration.tabletTypography {
            viewportFade.frame = bounds
            viewportFade.startPoint = CGPoint(x: 0.5, y: 0)
            viewportFade.endPoint = CGPoint(x: 0.5, y: 1)
            viewportFade.colors = [UIColor.clear.cgColor, UIColor.white.cgColor, UIColor.white.cgColor, UIColor.clear.cgColor]
            viewportFade.locations = tablet.fade.map { NSNumber(value: $0) }
            layer.mask = viewportFade
            return
        }
        guard let fadeTop, bounds.height > 0 else { layer.mask = nil; return }
        let stops: [(CGFloat, CGFloat)] = [
            (0, 0), (min(0.8, max(0, fadeTop) / bounds.height), 0),
            (min(0.9, max(0, fadeTop + 64) / bounds.height), 1), (0.82, 1), (1, 0),
        ].sorted { $0.0 < $1.0 }
        viewportFade.frame = bounds
        viewportFade.startPoint = CGPoint(x: 0.5, y: 0)
        viewportFade.endPoint = CGPoint(x: 0.5, y: 1)
        viewportFade.locations = stops.map { NSNumber(value: Double($0.0)) }
        viewportFade.colors = stops.map { UIColor.white.withAlphaComponent($0.1).cgColor }
        layer.mask = viewportFade
    }

    private func installViewportGradient(_ gradient: CAGradientLayer, range: ClosedRange<Double>, entering: Bool) {
        gradient.frame = bounds
        gradient.startPoint = CGPoint(x: 0.5, y: range.lowerBound / bounds.height)
        gradient.endPoint = CGPoint(x: 0.5, y: range.upperBound / bounds.height)
        gradient.locations = [0, 1]
        gradient.colors = entering ? [UIColor.clear.cgColor, UIColor.white.cgColor]
            : [UIColor.white.cgColor, UIColor.clear.cgColor]
    }

    private func renderEnvironment() -> AMLLRenderEnvironment {
        let safeArea = safeAreaInsets
        let traits = traitCollection
        let typeScale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1)
        let screen = window?.screen
        let direction = effectiveUserInterfaceLayoutDirection == .rightToLeft ? "rtl" : "ltr"
        let reduceTransparencyEnabled = UIAccessibility.isReduceTransparencyEnabled
        let safe = AMLLSafeArea(top: safeArea.top, leading: safeArea.left,
                                bottom: safeArea.bottom, trailing: safeArea.right)
        var environment = AMLLRenderEnvironment(width: bounds.width,
                                                height: bounds.height,
                                                screenWidth: Double(window?.bounds.width ?? bounds.width),
                                                // `resolvedPointSize` already applies Dynamic Type once.
                                                // Keep the engine's spacing metrics in the same unit as
                                                // the Core Text layout instead of scaling them again.
                                                fontSize: Double(resolvedPointSize))
        environment.safeArea = safe
        environment.displayScale = Double(drivesFramesExternally ? rasterScale : (screen?.scale ?? 1))
        environment.recordBlossomDiagnostics = performanceRecordingEnabled
        environment.maximumFPS = screen?.maximumFramesPerSecond ?? 60
        environment.localeIdentifier = Locale.current.identifier
        environment.layoutDirection = direction
        environment.alignPosition = configuration.anchor
        environment.tabletTypography = configuration.tabletTypography
        environment.reduceMotion = reduceMotion
        environment.reduceTransparency = reduceTransparency || reduceTransparencyEnabled
        environment.boldText = traits.legibilityWeight == .bold
        environment.dynamicTypeScale = typeScale
        environment.voiceOver = UIAccessibility.isVoiceOverRunning
        environment.enableSpring = configuration.enableSpring
        environment.enableScale = configuration.enableScale
        environment.animationStyle = configuration.animationStyle
        environment.appleMusicAnimation = configuration.animationStyle == .appleMusic164
            ? (configuration.appleMusicAnimation ?? .init()).validated() : nil
        environment.enableBlur = configuration.blurInactive && !environment.reduceTransparency
        environment.lyricBlurMaximum = lyricBlurMaximum
        environment.hidePassedLines = configuration.hidePassedLines
        environment.alwaysPostpositionBackground = configuration.alwaysPostpositionBackground
        environment.advance = configuration.advance
        environment.dotHeight = max(environment.fontSize * 0.5, bounds.height * 0.01)
        return environment
    }

    private var inset: CGFloat {
        configuration.horizontalPadding ?? ((window?.bounds.width ?? bounds.width) <= 500 ? 20 : resolvedPointSize)
    }

    private func rowInset(_ line: LyricLine) -> CGFloat {
        configuration.tabletTypography?.inset(width: bounds.width, duet: hasDuet,
            background: line.isBackground, custom: configuration.horizontalPadding) ?? inset
    }

    private var resolvedPointSize: CGFloat {
        let metrics = UIFontMetrics(forTextStyle: .title1)
        return metrics.scaledValue(for: configuration.resolvedFontSize(width: bounds.width, height: bounds.height), compatibleWith: traitCollection)
    }

    private func makeLayout(_ index: Int, configurationOverride: LyricsRenderConfiguration? = nil) -> RowLayouts {
        if configurationOverride == nil, let cached = layouts[index] {
            return cached
        }
        layoutBuildCount += 1
        let started = performanceRecordingEnabled ? CACurrentMediaTime() : 0
        defer {
            if performanceRecordingEnabled {
                pendingLayoutMilliseconds += (CACurrentMediaTime() - started) * 1_000
            }
        }
        let line = display!.lines[index]
        let configuration = configurationOverride ?? auxiliaryFade.layoutConfiguration(self.configuration)
        let baseSize = resolvedPointSize
        let size = max(10, baseSize * (line.isBackground ? 0.7 : 1))
        // `size` is already Dynamic Type adjusted by `resolvedPointSize`.
        // Applying UIFontMetrics.scaledFont here would scale the same value a
        // second time at accessibility text sizes.
        let font = AMLLLyricsFont.make(pointSize: size, weight: configuration.bold || traitCollection.legibilityWeight == .bold ? .bold : .regular)
        let width = max(1, bounds.width - rowInset(line) * 2)
            * (configuration.tabletTypography == nil && hasDuet ? 0.85 : 1)
        let cue = configuration.romanization ? romanizationCues[index] : nil
        let centered = desktopSettings?.alignment == .centered
        let animateRomanization = configuration.animationStyle == .appleMusic164 || desktopSettings?.mode == .singleLine
        if let cue, !cue.tokens.isEmpty, line.precision == .word {
            var placement = line
            placement.generatedRomanization = cue.tokens
            placement.generatedRomanizationLanguage = cue.line.generatedRomanizationLanguage
            let aligned = AMLLCoreTextLayout(line: placement, width: width, font: font,
                                             configuration: configuration, centered: centered)
            if aligned.hasGeneratedRomanizationLayout {
                let projected = animateRomanization ? aligned.timedRomanization(for: line, cue: cue.line) : nil
                if projected != nil || !animateRomanization || cue.line.precision == .line {
                    let result = RowLayouts(original: aligned, romanization: projected?.1,
                                            romanizationCue: cue, alignedRomanization: true,
                                            projectedRomanizationLine: projected?.0)
                    if configurationOverride == nil { layouts[index] = result }
                    return result
                }
            }
        }
        var romanConfiguration = configuration
        romanConfiguration.romanization = false
        romanConfiguration.translation = false
        romanConfiguration.paragraphSpacing = 0
        let romanFont = font.withSize(max(10, size * (configuration.auxiliaryScale ?? 0.5)))
        let romanLayout = cue.map {
            AMLLCoreTextLayout(line: $0.line, width: width, font: romanFont, configuration: romanConfiguration,
                               preservesWordTiming: animateRomanization, centered: centered)
        }
        let original = AMLLCoreTextLayout(line: line, width: width, font: font, configuration: configuration,
                                          romanizationReserve: romanLayout?.size.height ?? 0, centered: centered)
        let projected = animateRomanization && cue == nil ? original.timedRomanization(for: line, cue: nil) : nil
        let result = RowLayouts(original: original, romanization: romanLayout ?? projected?.1,
                                romanizationCue: cue, alignedRomanization: false, projectedRomanizationLine: projected?.0)
        if configurationOverride == nil { layouts[index] = result }
        return result
    }

    private func applyPlaybackFrame(_ frame: LyricsPlaybackFrame) {
        if input.playing != frame.playing || input.seekRevision != frame.seekRevision
            || input.awaitingSeekConfirmation != (frame.pending != nil) { needsFrame = true }
        if input.progressDraft != frame.progressDraft { needsFrame = true }
        input.progressDraft = frame.progressDraft
        input.lyricSeekLineID = frame.lyricSeekLineID
        input.position = frame.position; input.playing = frame.playing
        input.seekRevision = frame.seekRevision; input.seekPosition = frame.legacySeekPosition
        input.awaitingSeekConfirmation = frame.pending != nil; input.playbackSnapshot = frame.snapshot
        sampledConfirmation = frame.confirmation
    }

    typealias ChooseSingleLine = (AMLLFrameState, DesktopLyricsSingleLineHandoff?, Bool) -> DesktopLyricsSingleLineTimeline.Line?

    private func draw(delta: Double, playbackSample: LyricsPlaybackFrame? = nil,
                      singleLine: DesktopLyricsSingleLineTimeline.Line? = nil, chooseSingleLine: ChooseSingleLine? = nil) {
        guard !dirty, engine != nil, let display else { return }
        let frameStarted = performanceRecordingEnabled ? CACurrentMediaTime() : 0
        if let sample = playbackSample ?? playbackFrame?() { applyPlaybackFrame(sample) }
        else { input.position = position() }
        if playbackReanchorRequired, active {
            input.seeking = true; playbackReanchorRequired = false
            PlaybackSeekDiagnostics.shared.record("canvas-resumed", actual: input.position, canvas: canvasID)
        }
        // Mutate the unique stored engine. Copying the struct here makes its
        // group-motion array copy on write once per display refresh.
        let previousAnchor = engine!.timeAnchorRevision
        let state = engine!.render(input, delta: delta)
        let reanchored = engine!.timeAnchorRevision != previousAnchor
        if frameState != nil, reanchored {
            auxiliaryReflow.reset(); auxiliarySlotReflow.reset()
        }
        input.seeking = false
        PlaybackSeekDiagnostics.shared.frame(canvas: canvasID, state: state, confirmation: sampledConfirmation)
        let engineFinished = performanceRecordingEnabled ? CACurrentMediaTime() : 0
        if frameState?.browsing != state.browsing {
            #if DEBUG
                if !controlledReplay {
                    DispatchQueue.main.async { [weak self] in self?.onBrowsing(state.browsing) }
                }
            #else
                DispatchQueue.main.async { [weak self] in self?.onBrowsing(state.browsing) }
            #endif
        }
        frameState = state
        #if DEBUG
            frameObserver?(state)
        #endif
        needsFrame = false
        if hdrTime == nil || input.playing || hdrWasPlaying || input.seeking || hdrSeekRevision != engine!.timeAnchorRevision || hdrOffset != input.offset {
            hdrTime = state.lyricTime
        }
        hdrWasPlaying = input.playing
        hdrSeekRevision = engine!.timeAnchorRevision
        hdrOffset = input.offset
        var capabilities = LyricsHDRCapabilities(supportsEDR: (window?.screen.potentialEDRHeadroom ?? 1) > 1,
                                                 headroom: Double(window?.screen.currentEDRHeadroom ?? 1))
        #if DEBUG
            capabilities = hdrCapabilitiesOverride ?? capabilities
        #endif
        lastHeadroom = capabilities.headroom
        let sourceClipping = configuration.animationStyle == .appleMusic164
        let margin = sourceClipping ? 50 : bounds.height * 0.5
        let isSingleLine = desktopSettings?.mode == .singleLine
        // Resolve before recycling any rows so the strip can capture the
        // outgoing pixels on the same clock tick that selects the next line.
        let selectedSingleLine = if isSingleLine, let chooseSingleLine {
            chooseSingleLine(state, engine!.desktopSingleLineHandoff, reanchored)
        } else { singleLine }
        let visible = state.rows.filter {
            if isSingleLine { return $0.lineIndex == selectedSingleLine?.index && !$0.hidden }
            let extent = heights[$0.lineIndex] * (sourceClipping ? $0.scale : 1)
            return !$0.hidden && $0.y + extent >= -margin && $0.y <= bounds.height + margin
        }
        let brightness = capabilities.outputBrightness(configuration: configuration.hdr ?? .init(),
                                                        reduceTransparency: reduceTransparency)
        let actualTime = hdrTime ?? state.lyricTime
        let sourceLines = source?.lines ?? []
        let activeHDR: Set<Int> = brightness > 1 ? Set(visible.lazy.compactMap { row -> Int? in
            guard sourceLines.indices.contains(row.lineIndex) else { return nil }
            let line = sourceLines[row.lineIndex]
            return line.start.isFinite && line.end.isFinite && line.end > line.start
                && ((actualTime >= line.start && actualTime < line.end) || row.hdrHold || (row.retirement?.hdrWeight ?? 0) > 0)
                ? row.lineIndex : nil
        }) : []
        let hdr = LyricsHDRFrameState(activeLineIndexes: activeHDR, outputBrightness: brightness)
        #if DEBUG
            hdrFrameState = hdr
        #endif
        let indexes = Set(visible.lazy.map(\.lineIndex))
        for index in Array(rowViews.keys) where !indexes.contains(index) {
            if let view = rowViews.removeValue(forKey: index) {
                view.releaseAuxiliarySourceWait()
                view.removeFromSuperview()
                retainedRows[index] = view
                retainedOrder.append(index)
            }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let usesApple164Appearance = configuration.usesCalibratedApple164Appearance
        for var row in visible {
            if isSingleLine {
                // The strip owns departure alpha and blur. Keep the native
                // word clock and mask even when the scroll engine retires Y.
                row.opacity = 1
                row.blur = 0
                row.retirement = nil
                if let selectedSingleLine, state.lyricTime >= selectedSingleLine.end { row.visualFocus = .holding }
            }
            let view: AMLLCompositeRow
            if let existing = rowViews[row.lineIndex] {
                view = existing
            } else if let retained = retainedRows.removeValue(forKey: row.lineIndex) {
                retainedOrder.removeAll { $0 == row.lineIndex }
                view = retained
                rowViews[row.lineIndex] = view; addSubview(view)
            } else {
                let layout = makeLayout(row.lineIndex)
                layouts[row.lineIndex] = layout
                let rasterStarted = performanceRecordingEnabled ? CACurrentMediaTime() : 0
                let prepared = preparedRows.removeValue(forKey: row.lineIndex)?
                    .matchingBlur(maximum: requestsBlurImages ? lyricBlurMaximum : nil)
                if prepared != nil { preparedOrder.removeAll { $0 == row.lineIndex } }
                #if DEBUG
                    let initialBlurMaximum = controlledReplay && requestsBlurImages ? lyricBlurMaximum : nil
                #else
                    let initialBlurMaximum: Double? = nil
                #endif
                view = AMLLCompositeRow(line: display.lines[row.lineIndex], layouts: layout,
                                        scale: rasterScale, prepared: prepared,
                                        initialBlurMaximum: initialBlurMaximum, auxiliaryFade: auxiliaryFade,
                                        awaitsBlurSource: requestsBlurImages && row.blur > 0,
                                        blurStarter: auxiliaryBlurStarters.removeValue(forKey: row.lineIndex))
                if performanceRecordingEnabled {
                    pendingRasterMilliseconds += (CACurrentMediaTime() - rasterStarted) * 1_000
                }
                view.onSeek = { [weak self] in
                    guard let self, canSeek else { return }
                    onInteraction(.seek(lineID: display.lines[row.lineIndex].id))
                }
                rowViews[row.lineIndex] = view; addSubview(view)
            }
            #if DEBUG
                if installedAt[row.lineIndex] == nil { installedAt[row.lineIndex] = state.animationTime }
            #endif
            let line = display.lines[row.lineIndex]
            let inset = configuration.tabletTypography?.inset(width: bounds.width, duet: hasDuet,
                background: false, custom: configuration.horizontalPadding) ?? self.inset
            let width = layouts[row.lineIndex]?.original.size.width ?? max(1, bounds.width - rowInset(line) * 2)
            let trailing = desktopSettings?.alignment != .centered && (line.isDuet || (configuration.tabletTypography != nil && line.isRTL))
            let anchor = CGPoint(x: trailing ? 1 : 0, y: 0.5)
            let rowBounds = CGRect(x: 0, y: 0, width: width, height: heights[row.lineIndex])
            let rowPosition = CGPoint(x: trailing ? bounds.width - inset : inset, y: row.y + heights[row.lineIndex] / 2)
            let rowTransform = CGAffineTransform(scaleX: row.scale, y: row.scale)
            if view.layer.anchorPoint != anchor { view.layer.anchorPoint = anchor }
            if view.bounds != rowBounds { view.bounds = rowBounds }
            if view.layer.position != rowPosition { view.layer.position = rowPosition }
            if view.transform != rowTransform { view.transform = rowTransform }
            let baselineOffset = (targetMainOrigins[row.lineIndex]?.y ?? view.mainOrigin.y) - view.mainOrigin.y
            view.setPresentationOffset(baselineOffset)
            auxiliaryReflow.install(index: row.lineIndex, target: view.modelMainPosition(in: layer),
                scale: CGFloat(row.scale), enabled: !reduceMotion)
            view.setPresentationOffset(baselineOffset + auxiliaryReflow.offset(index: row.lineIndex, fade: auxiliaryFade))
            var slotOffsets: [LyricsAuxiliaryKind: CGFloat] = [:]
            for (kind, actual) in view.baseAuxiliarySlots {
                let target = targetAuxiliarySlots[row.lineIndex]?[kind] ?? actual
                let key = LyricsAuxiliaryMotion.slotKey(row: row.lineIndex, kind: kind)
                auxiliarySlotReflow.install(index: key, target: target, scale: 1, enabled: !reduceMotion)
                slotOffsets[kind] = target - actual + auxiliarySlotReflow.offset(index: key, fade: auxiliaryFade)
            }
            view.setAuxiliarySlotOffsets(slotOffsets)
            view.setCanSeek(canSeek)
            view.setPressFeedbackEnabled(usesApple164Appearance && canSeek && !reduceMotion)
            let gain = hdr.brightness(for: row)
            view.updateVisuals(renderer: brightness > 1 ? hdrRenderer : nil,
                               gain: gain, hdrBrightness: brightness, hdrTime: actualTime,
                               lyricTime: state.lyricTime, runStore: engine!.runStore,
                               row: row, configuration: configuration, motionEnabled: !reduceMotion && configuration.emphasizeWords,
                               blurMaximum: lyricBlurMaximum, wordHighlight: desktopSettings?.wordHighlight ?? true,
                               independentlyTimedRomanization: isSingleLine)
            if !requestsBlurImages || row.blur == 0 { view.releaseAuxiliarySourceWait() }
            view.updateAuxiliaryVisibility(auxiliaryFade)
            if view.needsHDRRetry { needsFrame = true }
            #if DEBUG
                if !view.needsHDRRetry, firstSubmittedAt[row.lineIndex] == nil {
                    firstSubmittedAt[row.lineIndex] = state.animationTime
                }
            #endif
        }
        auxiliaryBlurStarters.removeAll()
        auxiliaryReflow.finishFrame(visible: indexes)
        auxiliarySlotReflow.finishFrame(visible: Set(indexes.flatMap { index in LyricsAuxiliaryKind.allCases.map { LyricsAuxiliaryMotion.slotKey(row: index, kind: $0) } }))
        if let token = auxiliaryLayoutPreparation {
            auxiliaryLayoutPreparation = nil
            auxiliaryFade.finishPreparation(token)
        }
        if let interlude = state.interlude,
           var presentation = AMLLInterludeMotion.presentation(time: state.lyricTime, start: interlude.start, end: interlude.end, playing: input.playing)
        {
            let height = renderEnvironment().dotHeight
            let width = height * 3 + configuration.fontSize * 0.5 + 12
            let center = desktopSettings?.alignment == .centered
            let x = center ? bounds.midX - width / 2 : (interlude.duet ? bounds.width - inset - width : inset)
            if desktopSettings != nil, reduceMotion { presentation.scale = 0.7 }
            if desktopSettings != nil { dots.transform = .identity }
            dots.frame = CGRect(x: x, y: isSingleLine ? bounds.midY - height / 2 : interlude.y, width: width, height: height)
            if desktopSettings != nil { dots.layoutIfNeeded() }
            dots.isHidden = false; dots.apply(presentation); bringSubviewToFront(dots)
        } else {
            dots.isHidden = true
        }
        trimRetainedRows()
        CATransaction.commit()
        scheduleBlurRefresh(visible: visible)
        if !blurRefreshInFlight { schedulePrewarm(visible: visible, rows: state.rows) }
        if performanceRecordingEnabled {
            let finished = CACurrentMediaTime()
            let hdrTimings = hdrRenderer?.drainTimings()
            performanceRecorder.append(.init(interval: delta * 1_000,
                                             cpu: (finished - frameStarted) * 1_000,
                                             layout: pendingLayoutMilliseconds,
                                             raster: pendingRasterMilliseconds,
                                             engine: (engineFinished - frameStarted) * 1_000,
                                             layers: (finished - engineFinished) * 1_000,
                                             drawableWait: hdrTimings?.wait ?? 0,
                                             gpuSubmission: hdrTimings?.submit ?? 0,
                                             gpu: hdrTimings?.gpu ?? 0,
                                             cacheBytes: resourceBytes))
            pendingLayoutMilliseconds = 0
            pendingRasterMilliseconds = 0
        }
    }

    private var lyricBlurMaximum: Double {
        configuration.resolvedLyricBlurMaximum(isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    private var requestsBlurImages: Bool {
        configuration.blurInactive && !reduceMotion && !reduceTransparency && !UIAccessibility.isReduceTransparencyEnabled
    }

    private func scheduleBlurRefresh(visible: [AMLLFrameState.Row]) {
        guard active, rendersOffscreenOrAttached, requestsBlurImages, !blurRefreshInFlight, preparingRows.isEmpty else { return }
        let maximum = lyricBlurMaximum
        guard let row = visible.first(where: {
            ($0.blur > 0 || (drivesFramesExternally && $0.active)) && rowViews[$0.lineIndex]?.blurMaximum != maximum
        }), let view = rowViews[row.lineIndex], let layout = layouts[row.lineIndex] else { return }
        let index = row.lineIndex
        let identity = ObjectIdentifier(view)
        let generation = prewarmGeneration
        let scale = rasterScale
        let original = layout.original.rasterSnapshot().usingSoftwareBlur(drivesFramesExternally)
        let romanization = layout.romanization?.rasterSnapshot().usingSoftwareBlur(drivesFramesExternally)
        let hidesInline = layout.hidesInlineRomanization
        let legacyOverlay = layout.usesLegacyOverlay
        var delay = max(0, 0.09 - (CACurrentMediaTime() - blurLevelChangedAt))
        #if DEBUG
            delay += auxiliaryNormalPreparationDelay
        #endif
        blurRefreshInFlight = true
        blurTask = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self, !Task.isCancelled else { return }
            defer {
                if prewarmGeneration == generation {
                    blurTask = nil
                    blurRefreshInFlight = false
                    needsFrame = true
                    syncLink()
                }
            }
            guard active, rendersOffscreenOrAttached, requestsBlurImages, prewarmGeneration == generation,
                  lyricBlurMaximum == maximum else { return }
            let images = await Task.detached(priority: .utility) {
                (
                    AMLLPreparedBlurImages(snapshot: original, scale: scale, maximum: maximum, hideRomanization: hidesInline),
                    romanization.map { AMLLPreparedBlurImages(snapshot: $0, scale: scale, maximum: maximum) },
                    legacyOverlay ? AMLLPreparedBlurImages(snapshot: original, scale: scale, maximum: maximum, overlay: true) : nil
                )
            }.value
            guard active, rendersOffscreenOrAttached, requestsBlurImages, prewarmGeneration == generation,
                  lyricBlurMaximum == maximum,
                  let current = rowViews[index], ObjectIdentifier(current) == identity else { return }
            current.installBlur(original: images.0, romanization: images.1, overlay: images.2)
            trimRetainedRows()
        }
    }

    private var resourceBytes: Int {
        rowViews.values.reduce(0) { $0 + $1.estimatedBytes }
            + retainedRows.values.reduce(0) { $0 + $1.estimatedBytes }
            + preparedRows.values.reduce(0) { $0 + $1.estimatedBytes }
    }

    private func trimRetainedRows() {
        let budget = UIDevice.current.userInterfaceIdiom == .pad ? 128 * 1_048_576 : 64 * 1_048_576
        while !retainedOrder.isEmpty && (retainedOrder.count > 12 || resourceBytes > budget) {
            let index = retainedOrder.removeFirst()
            retainedRows.removeValue(forKey: index)
        }
        while !preparedOrder.isEmpty && resourceBytes > budget {
            let index = preparedOrder.removeFirst()
            preparedRows.removeValue(forKey: index)
        }
    }

    private func schedulePrewarm(visible: [AMLLFrameState.Row], rows: [AMLLFrameState.Row]) {
        guard active, rendersOffscreenOrAttached, preparingRows.isEmpty, let display,
              let initial = visible.first?.lineIndex else { return }
        var first = initial, last = initial
        for row in visible {
            first = min(first, row.lineIndex)
            last = max(last, row.lineIndex)
        }
        let center = (first + last) / 2
        let direction = center < (lastVisibleCenter ?? center) ? -1 : 1
        lastVisibleCenter = center
        let edge = direction > 0 ? last : first
        func available(_ index: Int) -> Bool {
            display.lines.indices.contains(index) && rowViews[index] == nil &&
                retainedRows[index] == nil && preparedRows[index] == nil && layouts[index] != nil
        }
        // One raster job per slot. Strict comparison keeps the first equal-distance row.
        var candidate: Int?
        var nearest = Double.infinity
        for row in rows {
            guard let target = row.positionMotion?.target,
                  max(row.y, target) + heights[row.lineIndex] >= -bounds.height * 0.5,
                  min(row.y, target) <= bounds.height * 1.5 else { continue }
            let distance = abs(row.y - target)
            if distance < nearest, available(row.lineIndex) {
                nearest = distance
                candidate = row.lineIndex
            }
        }
        if candidate == nil {
            candidate = (1...2).lazy.map { edge + direction * $0 }.first(where: available)
        }
        if let index = candidate, let layout = layouts[index] {
            preparingRows.insert(index)
            let generation = prewarmGeneration
            let scale = rasterScale
            let original = layout.original.rasterSnapshot().usingSoftwareBlur(drivesFramesExternally)
            let romanization = layout.romanization?.rasterSnapshot().usingSoftwareBlur(drivesFramesExternally)
            let hidesInline = layout.hidesInlineRomanization
            let legacyOverlay = layout.usesLegacyOverlay
            let maximum = requestsBlurImages ? lyricBlurMaximum : nil
            prewarmTask = Task.detached(priority: .utility) { [weak self] in
                guard !Task.isCancelled else { return }
                let images = AMLLPreparedCompositeImages(
                    original: AMLLPreparedRowImages(snapshot: original, scale: scale,
                                                    hideRomanization: hidesInline, blurMaximum: maximum),
                    romanization: romanization.map { AMLLPreparedRowImages(snapshot: $0, scale: scale, blurMaximum: maximum) },
                    overlay: legacyOverlay ? AMLLPreparedOverlayImages(snapshot: original, scale: scale, blurMaximum: maximum) : nil
                )
                await MainActor.run {
                    guard let self, self.prewarmGeneration == generation else { return }
                    self.prewarmTask = nil
                    self.preparingRows.remove(index)
                    self.needsFrame = true
                    self.syncLink()
                    guard self.rowViews[index] == nil, self.retainedRows[index] == nil else { return }
                    self.preparedRows[index] = images
                    self.preparedOrder.append(index)
                    self.trimRetainedRows()
                }
            }
        }
    }

    #if DEBUG
        private var installedAt: [Int: Double] = [:]
        private var firstSubmittedAt: [Int: Double] = [:]

        struct RowSubmissionTiming: Codable {
            var lineIndex: Int
            var installedAt: Double
            /// Model submission, not proof that a GPU drawable reached screen.
            var firstSubmittedAt: Double?
        }

        struct ResourceCounts: Codable {
            var visibleRows: Int
            var retainedRows: Int
            var layouts: Int
            var layers: Int
            var submissions: [RowSubmissionTiming]?
            var rasterBytes: Int?
        }

        var resourceCounts: ResourceCounts {
            func count(_ layer: CALayer) -> Int {
                1 + (layer.sublayers ?? []).reduce(0) { $0 + count($1) }
                    + (layer.mask.map(count) ?? 0)
            }
            return .init(visibleRows: rowViews.count, retainedRows: retainedRows.count,
                         layouts: layouts.count,
                         layers: Array(rowViews.values).reduce(0) { $0 + count($1.layer) }
                             + Array(retainedRows.values).reduce(0) { $0 + count($1.layer) },
                         submissions: installedAt.keys.sorted().map {
                             .init(lineIndex: $0, installedAt: installedAt[$0]!, firstSubmittedAt: firstSubmittedAt[$0])
                         }, rasterBytes: resourceBytes)
        }

        var glyphUpdateCount: Int {
            rowViews.values.reduce(0) { $0 + $1.visualUpdateCount }
        }

        /// Manual display-link equivalent for deterministic offscreen validation.
        func advanceFrame(delta: Double) {
            layoutIfNeeded()
            draw(delta: delta)
        }

        /// Rebuild from the fixed initial state for backward as well as forward
        /// navigation. Uses production layout/layers without emitting callbacks.
        func replay(_ scenario: AMLLReplayScenario, through requestedFrame: Int,
                    captureResources: ((ResourceCounts) -> Void)? = nil) throws -> [AMLLFrameState]
        {
            var cursor = try AMLLReplayCursor(scenario)
            controlledReplay = true
            stop()
            defer { controlledReplay = false }
            engine = nil; dirty = true; hdrTime = nil
            input = cursor.input
            position = { scenario.initialPosition }
            setNeedsLayout(); layoutIfNeeded()
            var frames: [AMLLFrameState] = []
            for _ in 0 ..< min(max(0, requestedFrame + 1), scenario.frameDeltas.count) {
                guard let next = cursor.next() else { break }
                input = next.input
                let time = next.input.position
                let beginning = time - (next.input.playing ? next.delta : 0)
                position = { beginning }
                next.interactions.forEach { engine?.handle($0) }
                draw(delta: 0)
                input.seeking = false
                position = { time }
                draw(delta: next.delta)
                if let frameState {
                    frames.append(frameState)
                    captureResources?(resourceCounts)
                }
            }
            return frames
        }
    #endif

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
        syncLink()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        if !dirty { engine?.resize(environment: renderEnvironment(), heights: heights) }
        needsFrame = true
        syncLink()
    }

    func stop() {
        auxiliaryReflow.reset()
        auxiliarySlotReflow.reset()
        auxiliaryFade.update(configuration, animated: false)
        auxiliaryFade.cancel(); auxiliaryLayoutPreparation = nil
        if link != nil { playbackReanchorRequired = true }
        link?.invalidate(); link = nil; linkTarget = nil; lastTick = 0
        #if DEBUG
            installedAt.removeAll(); firstSubmittedAt.removeAll()
        #endif
        invalidateRasterWork()
        preparedRows.removeAll(); preparedOrder.removeAll(); preparingRows.removeAll()
    }

    func resumeFollowing(token: Int) {
        guard resumeToken != token else { return }
        resumeToken = token
        engine?.handle(.resumeFollowing)
        onInteraction(.resumeFollowing)
        needsFrame = true
        syncLink()
    }

    func setFrameRate(_ fps: Int) {
        guard targetFPS != fps else { return }
        targetFPS = fps
        if let link {
            applyFrameRate(link)
        }
    }

    private func applyFrameRate(_ link: CADisplayLink) {
        let rate = Float(min(max(60, targetFPS), window?.screen.maximumFramesPerSecond ?? 60))
        link.preferredFrameRateRange = .init(minimum: 60, maximum: rate, preferred: rate)
    }

    #if DEBUG
        /// Simulates a bounded five-second continuation of the actual engine state.
        /// Unlike a list of timestamps, these frames contain every group's sampled transforms.
        func exportMotionTrace(fps: Int) -> Data? {
            guard var replay = engine, !dirty else { return nil }
            struct Trace: Encodable {
                var schema = 2
                var coreVersion = "0.5.2"
                var environment: AMLLRenderEnvironment
                var fps: Int
                var lineIDs: [String]
                var breaks: [[Int]]
                var layoutDiagnostics: [[String]]
                var frames: [AMLLFrameState]
            }
            let rate = fps == 120 ? 120 : 60
            let start = position()
            var replayInput = input
            var frames: [AMLLFrameState] = []
            for frame in 0 ..< rate * 5 {
                replayInput.position = start + (input.playing ? Double(frame) / Double(rate) : 0)
                frames.append(replay.render(replayInput, delta: frame == 0 ? 0 : 1 / Double(rate)))
            }
            let trace = Trace(environment: renderEnvironment(), fps: rate,
                              lineIDs: display?.lines.map(\.id) ?? [],
                              breaks: heights.indices.map { makeLayout($0).original.breakOffsets },
                              layoutDiagnostics: heights.indices.map { makeLayout($0).original.diagnostics }, frames: frames)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try? encoder.encode(trace)
        }
    #endif

    private func syncLink() {
        guard !drivesFramesExternally else { return }
        #if DEBUG
            if controlledReplay {
                stop(); return
            }
        #endif
        guard window != nil, active else { stop(); return }
        if let link {
            if link.isPaused {
                lastTick = 0
                link.isPaused = false
            }
            return
        }
        let target = LinkTarget(); target.owner = self; linkTarget = target
        let link = CADisplayLink(target: target, selector: #selector(LinkTarget.tick(_:)))
        applyFrameRate(link)
        link.add(to: .main, forMode: .common); self.link = link
    }

    private func tick(_ link: CADisplayLink) {
        let start = CACurrentMediaTime()
        if dirty || lastLayoutKey?.viewport != bounds.size || appliedFadeTop != fadeTop {
            layoutIfNeeded()
        }
        let delta = lastTick == 0 ? 0 : link.timestamp - lastTick
        // Read the complete clock/revision/playing transaction exactly once.
        let sample = playbackFrame?()
        if let sample { applyPlaybackFrame(sample) }
        if playbackReanchorRequired { needsFrame = true }
        if input.progressDraft == nil, !input.playing, !needsFrame, !auxiliaryFade.isAnimating, !auxiliaryReflow.isAnimating, !auxiliarySlotReflow.isAnimating,
           frameState?.settled == true, frameState?.browsing == false {
            let wantsEDR = configuration.hdr?.enabled == true && !reduceTransparency
            if !wantsEDR {
                link.isPaused = true
                lastTick = 0
                return
            }
            if start - lastHeadroomCheck < 0.25 {
                lastTick = link.timestamp
                return
            }
            lastHeadroomCheck = start
            if abs(Double(window?.screen.currentEDRHeadroom ?? 1) - lastHeadroom) < 0.001 {
                lastTick = link.timestamp
                return
            }
        }
        lastTick = link.timestamp; draw(delta: delta, playbackSample: sample)
        framesInSample += 1; sampleDuration += delta; sampleWork += CACurrentMediaTime() - start
        if sampleDuration >= 1 {
            measuredFPS = Double(framesInSample) / sampleDuration
            frameMilliseconds = sampleWork * 1000 / Double(framesInSample)
            framesInSample = 0; sampleDuration = 0; sampleWork = 0
        }
    }

    /// Evaluate model layers offscreen and draw them into the PiP sample.
    func advanceExportFrame(sample: LyricsPlaybackFrame, delta: Double,
                            singleLine: DesktopLyricsSingleLineTimeline.Line? = nil, chooseSingleLine: ChooseSingleLine? = nil) -> Bool {
        if dirty || lastLayoutKey != currentLayoutKey() || fadeSize != bounds.size {
            setNeedsLayout()
            layoutIfNeeded()
            if dirty || lastLayoutKey != currentLayoutKey() { layoutSubviews() }
        }
        draw(delta: delta, playbackSample: sample, singleLine: singleLine, chooseSingleLine: chooseSingleLine)
        return needsFrame || blurRefreshInFlight || !preparingRows.isEmpty || auxiliaryFade.isAnimating
            || auxiliaryReflow.isAnimating || auxiliarySlotReflow.isAnimating || frameState?.settled == false
    }

    func drawExportScrolling(in context: CGContext, additive: Bool) {
        context.saveGState()
        context.clip(to: bounds)
        let focused = frameState?.rows.filter {
            !$0.hidden && ($0.active || $0.visualFocus == .current || $0.visualFocus == .holding)
        } ?? []
        let focusBounds = focused.reduce(CGRect.null) { rect, row in
            guard let nativeRow = rowViews[row.lineIndex] else { return rect }
            return rect.union(nativeRow.frame)
        }
        // Keep the original offscreen fit for unusually tall focus groups.
        if !focusBounds.isNull, focusBounds.maxY > bounds.height - 12 {
            let fit = min(1, (bounds.height - 24) / max(1, focusBounds.height))
            context.translateBy(x: bounds.midX * (1 - fit), y: min(0, bounds.height - 12 - focusBounds.maxY * fit))
            context.scaleBy(x: fit, y: fit)
        }
        if additive {
            context.setBlendMode(.plusLighter)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        layer.render(in: context)
        if additive { context.endTransparencyLayer() }
        context.restoreGState()
    }

    func isExportTailInMotion(_ index: Int) -> Bool {
        guard desktopSettings?.wordHighlight == true, let engine else { return false }
        if engine.runStore.cursorStates(key: "main:\(index)").contains(where: { $0.suppressed && $0.active }) {
            return true
        }
        // The family-2 cutoff is a single-frame removal of the gradient.
        // Other versions can still have a visible word-emphasis release.
        if configuration.appleMusicAnimation?.cutsForegroundOnDeparture == true { return false }
        let row = frameState?.rows.first { $0.lineIndex == index }
        return (row?.blossomWordExit?.weight ?? 0) > 0
    }

    #if DEBUG
        var exportInterludeBounds: CGRect { dots.isHidden ? .null : dots.frame }
    #endif

    func exportSingleLineHeight(_ index: Int) -> CGFloat {
        guard let row = rowViews[index] else { return 0 }
        return row.bounds.height
    }

    func drawExportInterlude(in context: CGContext) {
        guard !dots.isHidden else { return }
        context.saveGState()
        context.translateBy(x: dots.frame.minX, y: dots.frame.minY)
        let scale = dots.transform.a
        context.scaleBy(x: scale, y: scale)
        dots.layer.render(in: context)
        context.restoreGState()
    }

    func drawExportLine(_ index: Int, in context: CGContext, opacity: Double, additive: Bool) {
        guard opacity > 0, let row = rowViews[index], let layout = layouts[index],
              row.bounds.width > 0, row.bounds.height > 0 else { return }
        let originalInk = layout.original.horizontalInkBounds
        let pronunciationInk = layout.romanization?.horizontalInkBounds ?? .null
        let ink = originalInk.union(pronunciationInk)
        let contentWidth = ink.isNull ? row.bounds.width : ink.width
        let centerX = ink.isNull ? row.bounds.midX : ink.midX
        let fit = min(1, (bounds.width - 32) / max(1, contentWidth), (bounds.height - 20) / row.bounds.height)
        guard fit > 0 else { return }

        context.saveGState()
        context.clip(to: bounds)
        context.setAlpha(opacity)
        if additive { context.setBlendMode(.plusLighter) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        let leading = ink.isNull ? row.bounds.minX : ink.minX
        let trailing = ink.isNull ? row.bounds.maxX : ink.maxX
        let alignsRight = display?.lines[index].isDuet == true || display?.lines[index].isRTL == true
        let x = if desktopSettings?.alignment == .centered {
            bounds.midX - centerX * fit
        } else if alignsRight {
            bounds.maxX - inset - trailing * fit
        } else {
            inset - leading * fit
        }
        context.translateBy(x: x, y: bounds.midY - row.bounds.midY * fit)
        context.scaleBy(x: fit, y: fit)
        row.layer.render(in: context)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    func snapshotExportLine(_ index: Int) -> UIImage? {
        guard rowViews[index] != nil, !bounds.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = exportRasterScale
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { output in
            drawExportLine(index, in: output.cgContext, opacity: 1, additive: false)
        }
    }

    func handleInteraction(_ interaction: AMLLInteraction) {
        needsFrame = true
        syncLink()
        onInteraction(interaction)
        engine?.handle(interaction)
    }

    @objc private func pan(_ gesture: UIPanGestureRecognizer) {
        needsFrame = true
        syncLink()
        switch gesture.state {
        case .began:
            lastTranslation = 0
            rowViews.values.forEach { $0.cancelPressFeedback() }
            handleInteraction(.beginBrowsing)
        case .changed:
            let value = gesture.translation(in: self).y
            let delta = lastTranslation - value
            handleInteraction(.browseBy(delta)); lastTranslation = value
        case .ended:
            let velocity = gesture.velocity(in: self).y
            handleInteraction(.endBrowsing(velocity: velocity))
        case .cancelled, .failed:
            handleInteraction(.endBrowsing(velocity: 0))
        default: break
        }
        // The display link consumes gesture state once per frame. Drawing
        // here as well doubles compositing work during touch tracking.
    }
}

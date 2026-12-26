import CoreImage
import CoreText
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
    var fullScreenLyrics = false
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
        view.fullScreenLyrics = fullScreenLyrics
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
    private var fullStage: FullScreenLyricsStage?
    private var stageMix: CGFloat = 0
    private var stageDocumentChanged = true
    var fullScreenLyrics = false {
        didSet {
            guard fullScreenLyrics != oldValue else { return }
            dirty = true
            needsFrame = true
            fadeSize = .zero
            if !fullScreenLyrics {
                fullStage?.clear(engine)
                fullStage?.removeFromSuperview()
                fullStage = nil
                stageMix = 0
            }
            setNeedsLayout()
        }
    }
    fileprivate struct RowLayouts {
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
        NotificationCenter.default.addObserver(self, selector: #selector(contrastDidChange),
                                               name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) { (view: AMLLNativeCanvas, _: UITraitCollection) in
            view.dirty = true; view.setNeedsLayout()
        }
    }

    required init?(coder _: NSCoder) {
        nil
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func releaseOffscreenResources() {
        fullStage?.releaseOffscreenResources(engine)
        retainedRows.removeAll()
        retainedOrder.removeAll()
        #if DEBUG
            installedAt.removeAll(); firstSubmittedAt.removeAll()
        #endif
        prewarmGeneration &+= 1
        preparedRows.removeAll()
        preparedOrder.removeAll()
        preparingRows.removeAll()
        let visible = Set(rowViews.keys)
        layouts = layouts.filter { visible.contains($0.key) }
        needsFrame = true
        syncLink()
    }

    @objc private func refreshAfterActivation() {
        fullStage?.invalidateVisuals()
        rowViews.values.forEach { $0.invalidateVisualCache() }
        needsFrame = true
        syncLink()
    }

    @objc private func contrastDidChange() {
        fullStage?.invalidateVisuals()
        engine?.resize(environment: renderEnvironment(), heights: heights)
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
            let usesNativeAuxSpring = configuration.animationStyle == .appleMusic164
                && (configuration.appleMusicAnimation ?? .init()).usesNative273Scale
            let showingAuxiliary = (changedAuxiliary.contains(.translation) && configuration.translation)
                || (changedAuxiliary.contains(.romanization) && configuration.romanization)
            let auxParameters = usesNativeAuxSpring
                ? (showingAuxiliary ? LyricsAuxiliaryMotion.native273ShowParameters : LyricsAuxiliaryMotion.native273HideParameters)
                : LyricsAuxiliaryMotion.parameters
            auxiliaryReflow.capture(rowViews.mapValues { $0.mainPosition(in: layer) }, kinds: changedAuxiliary, parameters: auxParameters)
            let slots = rowViews.flatMap { index, row in row.presentedAuxiliarySlots.map { (LyricsAuxiliaryMotion.slotKey(row: index, kind: $0.key), $0.value) } }
            auxiliarySlotReflow.capture(Dictionary(uniqueKeysWithValues: slots), kinds: changedAuxiliary, parameters: auxParameters)
        }
        let oldLayoutSettings = Self.layoutSettings(auxiliaryFade.layoutConfiguration(self.configuration))
        if documentChanged { auxiliaryFade.reset(configuration) }
        else { auxiliaryFade.update(configuration, animated: active && rendersOffscreenOrAttached, reduceMotion: reduceMotion) }
        let regroup = self.configuration.animationStyle != configuration.animationStyle
            && document.lines.contains(where: \.isBackground)
        let creditsChanged = self.configuration.credits != configuration.credits
            || self.desktopSettings?.mode != desktopSettings?.mode
        if documentChanged || regroup || creditsChanged || self.configuration.obsceneWordMask != configuration.obsceneWordMask {
            hdrTime = nil
            stageDocumentChanged = true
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
            let creditsContent = desktopSettings?.mode == .singleLine ? nil : configuration.credits.content(in: document)
            display = AMLLDisplayDocument(lines: (configuration.obsceneWordMask ?? .init()).apply(to: displayLines),
                                          blossom: configuration.animationStyle == .appleMusic164,
                                          credits: creditsContent)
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
        if dirty || lastLayoutKey != layoutKey {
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
        prewarmGeneration &+= 1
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
            if fullScreenLyrics {
                let stage = fullStage ?? FullScreenLyricsStage(frame: bounds)
                stage.frame = bounds
                stage.isUserInteractionEnabled = false
                stage.accessibilityIdentifier = "fullScreenLyricsStage"
                if stage.superview == nil { addSubview(stage) }
                stage.configure(document: display, cues: romanizationCues, configuration: configuration,
                                size: resolvedPointSize, scale: rasterScale, engine: engine,
                                newDocument: stageDocumentChanged)
                stageDocumentChanged = false
                fullStage = stage
            }
        }
        needsFrame = true
        syncLink()
        // Debug's explicit replay has no display link. Production commits the
        // new size and the first frame together on the next CADisplayLink tick.
        if !drivesFramesExternally && (link == nil || auxiliaryLayoutPreparation != nil || replacedAuxiliaryRows) { draw(delta: 0) }
    }

    fileprivate func auxiliaryPixelsReady() { needsFrame = true; syncLink() }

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
        var credits: LyricsRenderConfiguration.Credits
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
              credits: value.credits,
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
        let fadeEnd: CGFloat
        if configuration.immersiveLyrics != true, fadeTop > 0 {
            let primaryFont = AMLLLyricsFont.make(
                pointSize: resolvedPointSize,
                weight: configuration.bold || traitCollection.legibilityWeight == .bold ? .bold : .regular
            )
            let ascent = CTFontGetAscent(primaryFont as CTFont)
            let effectiveHeight = max(1, bounds.height - fadeTop)
            let activeTop = fadeTop + max(0, effectiveHeight * 0.12 - ascent)
            fadeEnd = min(fadeTop + 48, max(fadeTop + 16, activeTop - 4))
        } else {
            fadeEnd = fadeTop + 64
        }
        let stops: [(CGFloat, CGFloat)] = [
            (0, 0), (min(0.8, max(0, fadeTop) / bounds.height), 0),
            (min(0.9, max(0, fadeEnd) / bounds.height), 1), (0.82, 1), (1, 0),
        ].sorted { $0.0 < $1.0 }
        viewportFade.frame = bounds
        viewportFade.startPoint = CGPoint(x: 0.5, y: 0)
        viewportFade.endPoint = CGPoint(x: 0.5, y: 1)
        viewportFade.locations = stops.map { NSNumber(value: Double($0.0)) }
        viewportFade.colors = stops.map { UIColor.white.withAlphaComponent($0.1).cgColor }
        layer.mask = viewportFade
    }

    private func installViewportGradient(_ gradient: CAGradientLayer, range: ClosedRange<Double>, entering: Bool) {
        let safeHeight = max(1.0, Double(bounds.height))
        let lower = min(safeHeight - 0.5, max(0.0, range.lowerBound))
        let upper = min(safeHeight, max(lower + 0.5, range.upperBound))
        gradient.frame = bounds
        gradient.startPoint = CGPoint(x: 0.5, y: lower / safeHeight)
        gradient.endPoint = CGPoint(x: 0.5, y: upper / safeHeight)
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
        let primaryFont = AMLLLyricsFont.make(
            pointSize: resolvedPointSize,
            weight: configuration.bold || traitCollection.legibilityWeight == .bold ? .bold : .regular
        )
        environment.primaryFontAscent = Double(CTFontGetAscent(primaryFont as CTFont))
        if configuration.immersiveLyrics == true || desktopSettings != nil {
            environment.pageAnchorMode = nil
        } else if let tablet = configuration.tabletTypography {
            if let midY = tablet.localArtworkMidY {
                environment.pageAnchorMode = .artworkCenter(localMidY: midY)
            } else if tablet.pageKind == .compact {
                environment.pageAnchorMode = .compact(viewportTopInset: 0)
            } else {
                environment.pageAnchorMode = .regular
            }
        } else {
            let pageSize = window?.bounds.size ?? bounds.size
            let kind = LyricsPageKind.resolve(pageSize)
            environment.pageAnchorMode = kind == .compact
                ? .compact(viewportTopInset: Double(fadeTop ?? 0))
                : .regular
        }
        environment.reduceMotion = reduceMotion
        environment.reduceTransparency = reduceTransparency || reduceTransparencyEnabled
        environment.boldText = traits.legibilityWeight == .bold
        environment.dynamicTypeScale = typeScale
        environment.voiceOver = UIAccessibility.isVoiceOverRunning
        environment.enableSpring = configuration.enableSpring
        environment.enableScale = configuration.enableScale
        let appleOptions = configuration.animationStyle == .appleMusic164
            ? (configuration.appleMusicAnimation ?? .init()).validated() : nil
        environment.animationStyle = configuration.animationStyle
        environment.appleMusicAnimation = appleOptions
        environment.increasedContrast = UIAccessibility.isDarkerSystemColorsEnabled
        environment.documentLanguage = source?.language ?? ""
        environment.enableBlur = configuration.blurInactive && !environment.reduceTransparency
        environment.lyricBlurMaximum = lyricBlurMaximum
        environment.hidePassedLines = configuration.hidePassedLines
        environment.alwaysPostpositionBackground = configuration.alwaysPostpositionBackground
        environment.advance = configuration.advance
        environment.dotHeight = appleOptions?.usesNative273Scale == true
            ? LyricsXNativeDefaults.instrumentalBreakViewHeight
            : max(environment.fontSize * 0.5, bounds.height * 0.01)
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
        if line.isCredits {
            var creditConfiguration = configuration
            creditConfiguration.translation = false
            creditConfiguration.romanization = false
            creditConfiguration.paragraphSpacing = 0
            let creditFont = AMLLLyricsFont.make(pointSize: max(14, baseSize * 0.52), weight: .medium)
            let width = max(1, bounds.width - rowInset(line) * 2)
            let centered = desktopSettings?.alignment == .centered
            let original = AMLLCoreTextLayout(line: line, width: width, font: creditFont,
                                              configuration: creditConfiguration, centered: centered)
            let result = RowLayouts(original: original, romanization: nil, romanizationCue: nil, alignedRomanization: false)
            if configurationOverride == nil { layouts[index] = result }
            return result
        }
        let size = max(10, baseSize * (line.isBackground ? 0.7 : 1))
        // `size` is already Dynamic Type adjusted by `resolvedPointSize`.
        // Applying UIFontMetrics.scaledFont here would scale the same value a
        // second time at accessibility text sizes.
        let font = AMLLLyricsFont.make(pointSize: size, weight: configuration.bold || traitCollection.legibilityWeight == .bold ? .bold : .regular)
        let usesNativeBgWidth = configuration.animationStyle == .appleMusic164
            && (configuration.appleMusicAnimation ?? .init()).usesNative273Background
            && line.isBackground && !hasDuet
        let width = max(1, bounds.width - rowInset(line) * 2)
            * (configuration.tabletTypography == nil && (hasDuet || usesNativeBgWidth)
               ? LyricsXNativeDefaults.vocalGroupWidthCoefficient : 1)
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
        let romanFont = font.withSize(max(10, size * (configuration.auxiliaryScale ?? LyricsRenderConfiguration.fixedAuxiliaryScale)))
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
        let targetMix: CGFloat = fullStage != nil && !state.browsing ? 1 : 0
        if stageMix != targetMix {
            let step = reanchored || reduceMotion ? 1 : CGFloat(max(0, delta) / 0.19)
            stageMix += min(step, max(0, targetMix - stageMix)) - min(step, max(0, stageMix - targetMix))
            if stageMix != targetMix { needsFrame = true }
            if stageMix == 1 { layer.mask = nil }
            else { updateViewportFade() }
        } else if stageMix == 1 && layer.mask != nil { layer.mask = nil }
        let visible: [AMLLFrameState.Row] = stageMix == 1 ? [] : state.rows.filter {
            if isSingleLine { return $0.lineIndex == selectedSingleLine?.index && !$0.hidden }
            let extent = heights[$0.lineIndex] * (sourceClipping ? $0.scale : 1)
            return !$0.hidden && $0.y + extent >= -margin && $0.y <= bounds.height + margin
        }
        let brightness = capabilities.outputBrightness(configuration: configuration.hdr ?? .init(),
                                                        reduceTransparency: reduceTransparency)
        let actualTime = hdrTime ?? state.lyricTime
        let sourceLines = source?.lines ?? []
        let activeHDR: Set<Int> = brightness > 1 ? Set((stageMix > 0 ? state.rows : visible).compactMap { row -> Int? in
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
        let indexes = Set(visible.map(\.lineIndex))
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
        let nativeOptions = configuration.animationStyle == .appleMusic164 ? (configuration.appleMusicAnimation ?? .init()) : nil
        let usesNative273Scale = nativeOptions?.usesNative273Scale == true
        let documentLanguage = source?.language ?? ""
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
                    guard let self, canSeek, !display.lines[row.lineIndex].isCredits else { return }
                    onInteraction(.seek(lineID: display.lines[row.lineIndex].id))
                }
                rowViews[row.lineIndex] = view; addSubview(view)
            }
            #if DEBUG
                if installedAt[row.lineIndex] == nil { installedAt[row.lineIndex] = state.animationTime }
            #endif
            view.alpha = 1 - stageMix
            view.isUserInteractionEnabled = stageMix < 0.5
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
            view.setCanSeek(canSeek && !line.isCredits)
            view.setPressFeedbackEnabled((usesApple164Appearance || usesNative273Scale) && canSeek && !line.isCredits && !reduceMotion,
                                         highlightPill: usesNative273Scale)
            let gain = hdr.brightness(for: row)
            view.updateVisuals(renderer: brightness > 1 ? hdrRenderer : nil,
                               gain: gain, hdrBrightness: brightness, hdrTime: actualTime,
                               lyricTime: state.lyricTime, runStore: engine!.runStore,
                               nativeMaskStore: engine!.nativeMaskStore, documentLanguage: documentLanguage,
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
        if let stage = fullStage {
            stage.alpha = stageMix
            if stageMix > 0 {
                let top = min(bounds.height * 0.7, max(0, fadeTop ?? 0)) + 12
                let horizontal = min(bounds.width * 0.1, max(14, inset))
                let area = CGRect(x: horizontal, y: top, width: max(1, bounds.width - horizontal * 2),
                                  height: max(1, bounds.height - top - 18))
                stage.render(state: state, engine: engine!, area: area, configuration: configuration,
                             auxiliary: auxiliaryFade, hdr: hdr, renderer: brightness > 1 ? hdrRenderer : nil,
                             language: documentLanguage, time: input.progressDraft.map { $0 - input.offset } ?? state.lyricTime,
                             reset: reanchored, scrubbing: input.progressDraft != nil, reduceMotion: reduceMotion)
                if stage.needsRefresh { needsFrame = true }
                bringSubviewToFront(stage)
            } else if stage.hasLyrics || stage.resourceBytes > 0 { stage.clear(engine) }
        }
        auxiliaryBlurStarters.removeAll()
        auxiliaryReflow.finishFrame(visible: indexes)
        auxiliarySlotReflow.finishFrame(visible: Set(indexes.flatMap { index in LyricsAuxiliaryKind.allCases.map { LyricsAuxiliaryMotion.slotKey(row: index, kind: $0) } }))
        if let token = auxiliaryLayoutPreparation {
            auxiliaryLayoutPreparation = nil
            auxiliaryFade.finishPreparation(token)
        }
        let interludePresentation: AMLLInterludePresentation? = if let interlude = state.interlude {
            usesNative273Scale
                ? LyricsXNativeInterlude.presentation(time: state.lyricTime, start: interlude.start, end: interlude.end, playing: input.playing)
                : AMLLInterludeMotion.presentation(time: state.lyricTime, start: interlude.start, end: interlude.end, playing: input.playing)
        } else { nil }
        if let interlude = state.interlude, var presentation = interludePresentation,
           stageMix == 0 || fullStage?.hasLyrics != true {
            let height = usesNative273Scale ? LyricsXNativeDefaults.instrumentalBreakViewHeight : renderEnvironment().dotHeight
            let width = usesNative273Scale
                ? LyricsXNativeInterlude.dotTiming(start: interlude.start, end: interlude.end).width
                : height * 3 + configuration.fontSize * 0.5 + 12
            let center = desktopSettings?.alignment == .centered
            let x = center ? bounds.midX - width / 2 : (interlude.duet ? bounds.width - inset - width : inset)
            if desktopSettings != nil, reduceMotion { presentation.scale = 0.7 }
            if desktopSettings != nil { dots.transform = .identity }
            dots.frame = CGRect(x: x, y: isSingleLine || stageMix > 0 ? bounds.midY - height / 2 : interlude.y, width: width, height: height)
            if desktopSettings != nil { dots.layoutIfNeeded() }
            dots.isHidden = false; dots.apply(presentation); bringSubviewToFront(dots)
        } else {
            dots.isHidden = true
        }
        trimRetainedRows()
        CATransaction.commit()
        if stageMix < 1 {
            scheduleBlurRefresh(visible: visible)
            if !blurRefreshInFlight { schedulePrewarm(visible: visible, rows: state.rows) }
        }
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
        if configuration.animationStyle == .appleMusic164,
           (configuration.appleMusicAnimation ?? .init()).usesNative273Scale,
           UIAccessibility.isDarkerSystemColorsEnabled {
            return false
        }
        return configuration.blurInactive && !reduceMotion && !reduceTransparency && !UIAccessibility.isReduceTransparencyEnabled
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
        Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self else { return }
            defer {
                blurRefreshInFlight = false
                needsFrame = true
                syncLink()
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
        (fullStage?.resourceBytes ?? 0) + rowViews.values.reduce(0) { $0 + $1.estimatedBytes }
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
        guard active, rendersOffscreenOrAttached,
              let first = visible.map(\.lineIndex).min(),
              let last = visible.map(\.lineIndex).max(), let display else { return }
        let center = (first + last) / 2
        let direction = center < (lastVisibleCenter ?? center) ? -1 : 1
        lastVisibleCenter = center
        let edge = direction > 0 ? last : first
        // Prepare scheduled destinations before their delayed rows enter.
        let incoming = rows.compactMap { row -> (index: Int, distance: Double)? in
            guard let target = row.positionMotion?.target,
                  max(row.y, target) + heights[row.lineIndex] >= -bounds.height * 0.5,
                  min(row.y, target) <= bounds.height * 1.5 else { return nil }
            return (row.lineIndex, abs(row.y - target))
        }.sorted { $0.distance < $1.distance }.map(\.index)
        let candidates = incoming + (1 ... 2).map { edge + direction * $0 }
        for index in candidates where preparingRows.isEmpty {
            guard display.lines.indices.contains(index), rowViews[index] == nil,
                  retainedRows[index] == nil, preparedRows[index] == nil,
                  !preparingRows.contains(index), let layout = layouts[index] else { continue }
            preparingRows.insert(index)
            let generation = prewarmGeneration
            let scale = rasterScale
            let original = layout.original.rasterSnapshot().usingSoftwareBlur(drivesFramesExternally)
            let romanization = layout.romanization?.rasterSnapshot().usingSoftwareBlur(drivesFramesExternally)
            let hidesInline = layout.hidesInlineRomanization
            let legacyOverlay = layout.usesLegacyOverlay
            let maximum = requestsBlurImages ? lyricBlurMaximum : nil
            Task.detached(priority: .utility) { [weak self] in
                let images = AMLLPreparedCompositeImages(
                    original: AMLLPreparedRowImages(snapshot: original, scale: scale,
                                                    hideRomanization: hidesInline, blurMaximum: maximum),
                    romanization: romanization.map { AMLLPreparedRowImages(snapshot: $0, scale: scale, blurMaximum: maximum) },
                    overlay: legacyOverlay ? AMLLPreparedOverlayImages(snapshot: original, scale: scale, blurMaximum: maximum) : nil
                )
                await MainActor.run {
                    guard let self, self.prewarmGeneration == generation else { return }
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
        fullStage?.clear(engine)
        auxiliaryReflow.reset()
        auxiliarySlotReflow.reset()
        auxiliaryFade.update(configuration, animated: false)
        auxiliaryFade.cancel(); auxiliaryLayoutPreparation = nil
        if link != nil { playbackReanchorRequired = true }
        link?.invalidate(); link = nil; linkTarget = nil; lastTick = 0
        #if DEBUG
            installedAt.removeAll(); firstSubmittedAt.removeAll()
        #endif
        prewarmGeneration &+= 1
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
        if engine.runStore.cursorStates(key: "main:\(index)").contains(where: { $0.suppressed && $0.active })
            || engine.nativeMaskStore.isTailCatchUpActive(key: "main:\(index)") {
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

extension AMLLFrameState.Row {
    /// Reuse the body release only for matching end times.
    func pronunciation(cue: LyricLine, time: Double, start: Double, end: Double,
                       bodyEnd: Double, animated: Bool) -> Self {
        var independent = self
        var clock = AMLLWordAnimationClock()
        if !animated || (time >= start && time < end) {
            clock.enable(at: time - cue.start)
        } else if time >= end {
            clock.enable(at: end - cue.start)
            clock.disable()
            let matchingRelease = abs(end - bodyEnd) < 0.001 && !wordClock.enabled
            clock.advance(matchingRelease ? max(time - end, wordClock.reverseElapsed) : time - end,
                          playing: false)
        }
        independent.wordClock = clock
        // Pronunciation can still be singing after the body has left.
        independent.blossomWordExit = nil
        independent.fillComplete = cue.precision == .word && time >= end
        independent.hdrHold = animated && independent.fillComplete && hdrHold
        independent.active = time >= start && time < end
        return independent
    }
}

/// The original line and the generated TTML cue are separate native rows.
/// Only their geometry is grouped for AMLL's focus/scroll layout.
@MainActor
private final class AMLLCompositeRow: UIView, UIGestureRecognizerDelegate {
    private let presentationContent = UIView()
    private let pronunciationVisibility = UIView()
    private let baseSlots: [LyricsAuxiliaryKind: CGFloat]
    private var slotOffsets: [LyricsAuxiliaryKind: CGFloat] = [:]
    private let original: AMLLNativeRow
    private let romanization: AMLLNativeRow?
    private let alignedRomanization: AMLLRomanizationOverlay?
    private let romanizationCue: LyricLine?
    private let pronunciationTiming: ClosedRange<Double>?
    private let bodyEnd: Double
    private lazy var seekTap = UITapGestureRecognizer(target: self, action: #selector(seekFromTouch))
    private var pressFeedback: UILongPressGestureRecognizer?
    private var pressOrigin: CGPoint?
    private var showsPressHighlightPill = false
    private let pressHighlightLayer: CALayer = {
        let layer = CALayer()
        layer.backgroundColor = UIColor.white.withAlphaComponent(LyricsXNativeDefaults.highlightBackgroundAlpha).cgColor
        layer.cornerRadius = CGFloat(LyricsXNativeDefaults.highlightViewCornerRadius)
        layer.opacity = 0
        return layer
    }()
    private var pendingBlur: (AMLLPreparedBlurImages, AMLLPreparedBlurImages?, AMLLPreparedBlurImages?)?

    var onSeek: (() -> Void)? {
        didSet {
            original.onSeek = onSeek
            romanization?.onSeek = onSeek
            alignedRomanization?.onSeek = onSeek
        }
    }

    var visualUpdateCount: Int {
        original.visualUpdateCount + (romanization?.visualUpdateCount ?? 0)
    }

    var estimatedBytes: Int {
        original.estimatedBytes + (romanization?.estimatedBytes ?? 0)
            + (alignedRomanization?.estimatedBytes ?? 0)
            + (pendingBlur.map { $0.0.estimatedBytes + ($0.1?.estimatedBytes ?? 0) + ($0.2?.estimatedBytes ?? 0) } ?? 0)
    }

    var needsHDRRetry: Bool { original.needsHDRRetry || romanization?.needsHDRRetry == true }
    var blurMaximum: Double? { original.requestedBlurMaximum }
    func captureAuxiliaryBlur() -> LyricsAuxiliaryBlurStarter? { original.captureAuxiliaryBlur() }

    func installBlur(original images: AMLLPreparedBlurImages, romanization: AMLLPreparedBlurImages?,
                     overlay: AMLLPreparedBlurImages?) {
        pendingBlur = (images, romanization, overlay)
    }

    func invalidateVisualCache() {
        original.invalidateVisualCache()
        romanization?.invalidateVisualCache()
    }

    init(line: LyricLine, layouts: AMLLNativeCanvas.RowLayouts, scale: CGFloat,
         prepared: AMLLPreparedCompositeImages? = nil, initialBlurMaximum: Double? = nil,
         auxiliaryFade: LyricsAuxiliaryFade? = nil, awaitsBlurSource: Bool = false, blurStarter: LyricsAuxiliaryBlurStarter? = nil) {
        baseSlots = layouts.auxiliarySlots
        bodyEnd = line.end
        let timedWords = layouts.romanizationLine?.words.filter {
            $0.start.isFinite && $0.end.isFinite && $0.end > $0.start
                && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? []
        if let start = timedWords.map(\.start).min(), let end = timedWords.map(\.end).max() {
            pronunciationTiming = start...end
        } else { pronunciationTiming = nil }
        original = AMLLNativeRow(line: line, layout: layouts.original, scale: scale,
                                 hideRomanization: layouts.hidesInlineRomanization, prepared: prepared?.original,
                                 initialBlurMaximum: initialBlurMaximum, auxiliaryFade: auxiliaryFade,
                                 awaitsBlurSource: awaitsBlurSource, blurStarter: blurStarter)
        romanizationCue = layouts.romanizationLine
        alignedRomanization = layouts.usesLegacyOverlay && layouts.romanizationCue != nil
            ? AMLLRomanizationOverlay(layout: layouts.original, cue: layouts.romanizationCue!.line,
                                      scale: scale, prepared: prepared?.overlay, initialBlurMaximum: initialBlurMaximum)
            : nil
        if let cue = layouts.romanizationLine, let layout = layouts.romanization {
            romanization = AMLLNativeRow(line: cue, layout: layout, scale: scale,
                                          isRomanization: true,
                                          prepared: prepared?.romanization, initialBlurMaximum: initialBlurMaximum)
        } else {
            romanization = nil
        }
        super.init(frame: CGRect(origin: .zero, size: layouts.original.size))
        isOpaque = false
        // During auxiliary reflow the visibility view can be the hit target
        // even between glyphs. The whole row has one seek destination.
        addGestureRecognizer(seekTap)
        presentationContent.frame = bounds; presentationContent.isOpaque = false
        addSubview(presentationContent)
        pronunciationVisibility.frame = bounds; pronunciationVisibility.isOpaque = false
        original.frame = bounds
        presentationContent.addSubview(original)
        presentationContent.addSubview(pronunciationVisibility)
        if let alignedRomanization {
            alignedRomanization.frame = bounds
            pronunciationVisibility.addSubview(alignedRomanization)
        }
        if let romanization, let layout = layouts.romanization {
            romanization.frame = CGRect(x: 0, y: layouts.original.romanizationSlotY ?? 0,
                                        width: layout.size.width, height: layout.size.height)
            pronunciationVisibility.addSubview(romanization)
            if layouts.romanizationCue == nil { romanization.isAccessibilityElement = false }
        }
    }

    required init?(coder _: NSCoder) { nil }

    @objc private func seekFromTouch() { onSeek?() }

    func setPressFeedbackEnabled(_ enabled: Bool, highlightPill: Bool = false) {
        showsPressHighlightPill = highlightPill
        if highlightPill && pressHighlightLayer.superlayer == nil {
            layer.insertSublayer(pressHighlightLayer, at: 0)
        }
        if enabled, pressFeedback == nil {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(pressChanged(_:)))
            gesture.minimumPressDuration = 0
            gesture.allowableMovement = 8
            gesture.cancelsTouchesInView = false
            gesture.delaysTouchesBegan = false
            gesture.delaysTouchesEnded = false
            gesture.delegate = self
            addGestureRecognizer(gesture)
            pressFeedback = gesture
        }
        if let pressFeedback, pressFeedback.isEnabled != enabled {
            if !enabled { endPress(animated: true) }
            pressFeedback.isEnabled = enabled
        }
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
        true
    }

    func cancelPressFeedback() {
        if pressOrigin != nil { endPress(animated: true) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { endPress(animated: false) }
    }

    @objc private func pressChanged(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: superview)
        switch gesture.state {
        case .began:
            pressOrigin = location
            layer.removeAnimation(forKey: "lyricPress")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let s = CGFloat(LyricsXNativeDefaults.touchDownScale)
            layer.sublayerTransform = CATransform3DMakeScale(s, s, 1)
            if showsPressHighlightPill {
                let inset = CGFloat(LyricsXNativeDefaults.highlightViewMargin) * 0.5
                pressHighlightLayer.frame = bounds.insetBy(dx: -inset, dy: -inset * 0.5)
                pressHighlightLayer.opacity = 1
            }
            CATransaction.commit()
        case .changed:
            if let pressOrigin, hypot(location.x - pressOrigin.x, location.y - pressOrigin.y) > 8 {
                endPress(animated: true)
            }
        case .ended, .cancelled, .failed:
            endPress(animated: true)
        default: break
        }
    }

    private func endPress(animated: Bool) {
        let pressed = pressOrigin != nil
        pressOrigin = nil
        let presented = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = CATransform3DIdentity
        pressHighlightLayer.opacity = 0
        if pressed, animated {
            let release = CABasicAnimation(keyPath: "sublayerTransform")
            release.fromValue = NSValue(caTransform3D: presented)
            release.toValue = NSValue(caTransform3D: CATransform3DIdentity)
            release.duration = 0.12
            release.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(release, forKey: "lyricPress")
        } else if !animated {
            layer.removeAnimation(forKey: "lyricPress")
        }
        CATransaction.commit()
    }

    func setCanSeek(_ value: Bool) {
        if seekTap.isEnabled != value { seekTap.isEnabled = value }
        original.setCanSeek(value)
        romanization?.setCanSeek(value)
        alignedRomanization?.setCanSeek(value)
    }

    func updateAuxiliaryVisibility(_ fade: LyricsAuxiliaryFade) {
        original.updateAuxiliaryVisibility(fade)
        fade.applyGeometry(to: pronunciationVisibility.layer, kind: .romanization, distance: original.auxiliaryDistance, offset: slotOffsets[.romanization] ?? 0)
        fade.applyVisibility(to: pronunciationVisibility.layer, kind: .romanization)
    }

    func mainPosition(in canvas: CALayer) -> CGFloat {
        if let source = original.layer.presentation(), let target = canvas.presentation() {
            return source.convert(original.mainOrigin, to: target).y
        }
        return original.layer.convert(original.mainOrigin, to: canvas).y
    }

    func modelMainPosition(in canvas: CALayer) -> CGFloat { original.layer.convert(original.mainOrigin, to: canvas).y }

    func setPresentationOffset(_ offset: CGFloat) {
        let transform = CGAffineTransform(translationX: 0, y: offset)
        if presentationContent.transform != transform { presentationContent.transform = transform }
    }

    var mainOrigin: CGPoint { original.mainOrigin }
    var baseAuxiliarySlots: [LyricsAuxiliaryKind: CGFloat] { baseSlots }
    var presentedAuxiliarySlots: [LyricsAuxiliaryKind: CGFloat] {
        var result = baseSlots
        for (kind, offset) in slotOffsets { result[kind, default: 0] += offset }
        return result
    }
    var renderedAuxiliarySlots: [LyricsAuxiliaryKind: CGFloat] {
        var result = original.renderedAuxiliarySlots
        if romanization != nil || alignedRomanization != nil, let y = baseSlots[.romanization] {
            result[.romanization] = pronunciationVisibility.layer.convert(CGPoint(x: 0, y: y + original.mainOrigin.y), to: original.layer).y - original.mainOrigin.y
        }
        return result
    }
    func setAuxiliarySlotOffsets(_ offsets: [LyricsAuxiliaryKind: CGFloat]) { slotOffsets = offsets; original.setAuxiliarySlotOffsets(offsets) }

    func releaseAuxiliarySourceWait() { original.releaseAuxiliarySourceWait() }

    func updateVisuals(renderer: LyricsHDRRenderer?, gain: Double, hdrBrightness: Double, hdrTime: Double,
                       lyricTime: Double, runStore: LyricsBlossomRunStore,
                       nativeMaskStore: LyricsXNativeMaskStore, documentLanguage: String,
                       row: AMLLFrameState.Row, configuration: LyricsRenderConfiguration, motionEnabled: Bool,
                       blurMaximum: Double, wordHighlight: Bool, independentlyTimedRomanization: Bool)
    {
        if let (blur, romanBlur, overlayBlur) = pendingBlur {
            pendingBlur = nil
            if blur.maximum == blurMaximum {
                // Replace the textures and compute the new weights in the same frame.
                original.installBlur(blur)
                if let romanBlur { romanization?.installBlur(romanBlur) }
                if let overlayBlur { alignedRomanization?.installBlur(overlayBlur) }
            }
        }
        original.updateVisuals(renderer: gain > 1 ? renderer : nil, gain: gain, row: row,
                               configuration: configuration, motionEnabled: motionEnabled, lyricTime: lyricTime,
                               runStore: runStore, nativeMaskStore: nativeMaskStore, documentLanguage: documentLanguage,
                               runKey: "main:\(row.lineIndex)", wordHighlight: wordHighlight)
        alignedRomanization?.update(row: row, lyricTime: lyricTime, configuration: configuration, wordHighlight: wordHighlight)
        guard let cue = romanizationCue, let romanization else { return }
        let animatedStyle = configuration.animationStyle == .appleMusic164 || independentlyTimedRomanization
        let timing = animatedStyle && cue.precision == .word ? pronunciationTiming : nil
        let animated = timing != nil
        let time = animated ? runStore.draftTime ?? lyricTime : lyricTime
        let start = timing?.lowerBound ?? cue.start
        let end = timing?.upperBound ?? cue.end
        var independent = row.pronunciation(cue: cue, time: time, start: start, end: end,
                                           bodyEnd: bodyEnd, animated: animated)
        if cue.precision == .line, !independent.active {
            independent.opacity *= row.darkAlpha
        }
        var auxiliaryConfiguration = configuration
        auxiliaryConfiguration.romanization = false
        auxiliaryConfiguration.translation = false
        let hdrActive = animated && ((hdrTime >= start && hdrTime < end) || independent.hdrHold)
        let romanGain = hdrActive ? 1 + (hdrBrightness - 1) * (row.retirement?.hdrWeight ?? 1) : 1
        romanization.updateVisuals(renderer: romanGain > 1 ? renderer : nil, gain: romanGain, row: independent,
                                   configuration: auxiliaryConfiguration, motionEnabled: animated && motionEnabled,
                                   lyricTime: time, runStore: runStore, nativeMaskStore: nativeMaskStore,
                                   documentLanguage: documentLanguage, runKey: "roman:\(row.lineIndex)",
                                   runRole: animated ? .pronunciation(bodyEnd: bodyEnd) : .independent,
                                   wordHighlight: wordHighlight)
    }

}

@MainActor
final class AMLLNativeRow: UIView {

    private struct RubyPiece {
        var layer: CALayer
        var visibility: CALayer?
        var mask: CAGradientLayer
        var fragment: AMLLCoreTextLayout.RubyFragment
        var maskWidth: Double
        var advance: Double
    }

    private struct WordPiece {
        var layer: CALayer
        var mask: CAGradientLayer
        var fragment: AMLLCoreTextLayout.WordFragment
        var maskIndex: Int
        var advance: Double
    }

    private struct CharacterPiece {
        var layer: CALayer
        var mask: CAGradientLayer
        var fragment: AMLLCoreTextLayout.CharacterFragment
        var maskIndex: Int
        var advance: Double
        var animation: AMLLSourceWordAnimation.CharacterAnimation?
    }

    private let line: LyricLine
    private let textLayout: AMLLCoreTextLayout
    private let base = CALayer()
    private let ruby = CALayer()
    private let auxiliary = CALayer()
    private var auxiliaryPlanes: [LyricsAuxiliaryKind: CALayer] = [:]
    private var auxiliarySlotOffsets: [LyricsAuxiliaryKind: CGFloat] = [:]
    private weak var auxiliaryFade: LyricsAuxiliaryFade?
    private lazy var auxiliaryBlur: LyricsAuxiliaryBlurPresentation = {
        let presentation = LyricsAuxiliaryBlurPresentation(near: nearBlur, far: farBlur)
        presentation.didInstall = { [weak self] maximum, bytes in
            guard let self else { return }
            self.blurMaximum = maximum; self.blurBytes = bytes
            self.invalidateVisualCache()
            var ancestor = self.superview
            while let view = ancestor {
                if let canvas = view as? AMLLNativeCanvas { canvas.auxiliaryPixelsReady(); break }
                ancestor = view.superview
            }
        }
        return presentation
    }()
    private let hidesInlineRomanization: Bool
    private let isRomanization: Bool
    private var words: [WordPiece] = []
    private var characters: [CharacterPiece] = []
    private final class EmphasisWord {
        let unit: LyricsBlossomEmphasisLayout.Unit
        let anchor: CharacterPiece
        let members: [CALayer]
        var motion: LyricsBlossomEmphasisMotion?
        var clock: LyricsBlossomEmphasisClock?
        var exitElapsed: Double?
        var presentation: LyricsBlossomEmphasisLayer?

        init(unit: LyricsBlossomEmphasisLayout.Unit, anchor: CharacterPiece, members: [CALayer]) {
            self.unit = unit; self.anchor = anchor; self.members = members
        }

        func reset() { motion = nil; clock = nil; exitElapsed = nil }
    }
    private final class NativeAccentWord {
        let unit: LyricsXNativeLayoutBuilder.AccentUnit
        let anchor: CharacterPiece
        let members: [CALayer]
        var motion: LyricsXNativeAccentMotion?
        var clock: LyricsBlossomEmphasisClock?
        var presentation: LyricsBlossomEmphasisLayer?
        var configuredLanguage = ""
        var configuredAllowCJK = false

        init(unit: LyricsXNativeLayoutBuilder.AccentUnit, anchor: CharacterPiece, members: [CALayer]) {
            self.unit = unit; self.anchor = anchor; self.members = members
        }

        func reset() { motion = nil; clock = nil }
    }
    private var emphasisWords: [EmphasisWord] = []
    private var nativeAccentWords: [NativeAccentWord] = []
    private var emphasisPaints: [LyricsBlossomEmphasisPaint] = []
    private var composedPieces: Set<ObjectIdentifier> = []
    private var emphasisClock: LyricsBlossomEmphasisClock?
    private var emphasisEntry = false
    private var emphasisEpoch: Int?
    private var rubyPieces: [RubyPiece] = []
    private let maskWords: [AMLLWordMask.Word]
    private let blossomLayout: LyricsBlossomRunLayout
    private let nativeMaskLayout: LyricsXNativeMaskStore.RowLayout
    private let maxWordFloatEnd: Double
    private var maxEmphasisEnd = 0.0
    private var blossomSample: LyricsBlossomRunLayout.Sample?
    private var nativeMaskSample: LyricsXNativeMaskStore.Sample?
    private var lastDocumentLanguage = ""
    private var runFillBases: [ObjectIdentifier: CALayer] = [:]
    private var runFillGroup: CALayer?
    private var appliesSourceRunFill = false

    private let sharpImage: UIImage
    private let sharpRubyImage: UIImage
    private let sharpAuxiliaryImage: UIImage
    private let rasterBytes: Int
    private var blurBytes = 0
    private(set) var blurMaximum: Double?
    private var auxiliaryBlurRequestedMaximum: Double?
    var requestedBlurMaximum: Double? { auxiliaryBlurRequestedMaximum }
    private let nearBlur = CALayer()
    private let farBlur = CALayer()
    private var lastCanSeek: Bool?
    private var hdrRow: LyricsHDRRow?
    var estimatedBytes: Int {
        rasterBytes + blurBytes + (hdrRow?.estimatedBytes ?? 0)
    }
    var onSeek: (() -> Void)?

    init(line: LyricLine, layout: AMLLCoreTextLayout, scale: CGFloat,
         hideRomanization: Bool = false, isRomanization: Bool = false,
         prepared: AMLLPreparedRowImages? = nil, initialBlurMaximum: Double? = nil,
         auxiliaryFade: LyricsAuxiliaryFade? = nil, awaitsBlurSource: Bool = false, blurStarter: LyricsAuxiliaryBlurStarter? = nil) {
        self.line = line; textLayout = layout
        self.auxiliaryFade = auxiliaryFade
        hidesInlineRomanization = hideRomanization
        self.isRomanization = isRomanization
        let sortedFragments = layout.fragments.sorted { $0.range.location < $1.range.location }
        var group = -1
        var previousY: CGFloat?
        var previousRTL: Bool?
        var groupForRange: [NSRange: Int] = [:]
        var pieces: [LyricsBlossomRunLayout.Piece] = []
        for fragment in sortedFragments {
            if previousY != fragment.rect.minY || previousRTL != fragment.rtl { group += 1 }
            previousY = fragment.rect.minY; previousRTL = fragment.rtl
            // Native RTL source-to-visual association needs a separate shaped
            // distance mapping; retain the established mask until available.
            guard (isRomanization || !fragment.rtl), layout.sourceAtoms.indices.contains(fragment.wordIndex) else { continue }
            let owner = layout.sourceAtoms[fragment.wordIndex].sourceWordIndex
            guard line.words.indices.contains(owner) else { continue }
            let source = line.words[owner]
            groupForRange[fragment.range] = group
            pieces.append(.init(range: fragment.range, width: fragment.rect.width,
                start: source.start, end: source.end, group: group, source: owner,
                origin: fragment.rtl ? -fragment.rect.maxX : fragment.rect.minX))
        }
        let spans = layout.fragments.map { ($0.range, $0.rtl ? -$0.rect.maxX : $0.rect.minX) }
            + layout.characterFragments.map { ($0.range, $0.rtl ? -$0.rect.maxX : $0.rect.minX) }
        let placements: [LyricsBlossomRunLayout.Placement] = spans.compactMap { range, x in
            guard let parent = sortedFragments.first(where: {
                $0.range.location <= range.location && NSMaxRange(range) <= NSMaxRange($0.range)
            }), let group = groupForRange[parent.range] else { return nil }
            return .init(range: range, group: group, origin: x)
        }
        blossomLayout = LyricsBlossomRunLayout(text: layout.sourceAtoms.map(\.word.text).joined(),
            pieces: pieces, pixelsPerPoint: scale, fragments: placements)
        nativeMaskLayout = LyricsXNativeLayoutBuilder.maskLayout(in: layout, line: line, isTransliteration: isRomanization)
        let indexes = layout.maskWords.indices.filter { layout.maskWords[$0].width > 0 }
        maskWords = indexes.map { layout.maskWords[$0] }
        let maskIndexByWord = Dictionary(uniqueKeysWithValues: indexes.enumerated().map { ($0.element, $0.offset) })
        var rubyWidths: [String: Double] = [:]
        for fragment in layout.rubyFragments {
            let key = "\(fragment.kind.rawValue):\(fragment.wordIndex):\(fragment.segmentIndex)"
            rubyWidths[key, default: 0] += fragment.rect.width
        }
        // Keep the three compositing layers disjoint. In particular, a word
        // piece must not sample a ruby or translation row from the full-line
        // bitmap when its contentsRect is animated independently.
        let images = prepared ?? AMLLPreparedRowImages(snapshot: layout.rasterSnapshot(),
                                                        scale: scale, hideRomanization: hideRomanization,
                                                        blurMaximum: initialBlurMaximum)
        sharpImage = images.sharp
        sharpRubyImage = images.ruby
        sharpAuxiliaryImage = images.auxiliary
        rasterBytes = images.sharpBytes
        var latestFloatEnd = 0.0
        func recordFloatEnd(start: Double, end: Double) {
            guard line.start.isFinite, start.isFinite, end.isFinite else { return }
            let endOffset = (start - line.start) + max(1, end - start)
            if endOffset.isFinite {
                latestFloatEnd = max(latestFloatEnd, endOffset)
            }
        }
        for fragment in layout.fragments {
            recordFloatEnd(start: fragment.word.start, end: fragment.word.end)
        }
        for fragment in layout.characterFragments {
            recordFloatEnd(start: fragment.word.start, end: fragment.word.end)
        }
        for fragment in layout.rubyFragments where fragment.kind == .ruby && layout.sourceAtoms.indices.contains(fragment.wordIndex) {
            let word = layout.sourceAtoms[fragment.wordIndex].word
            recordFloatEnd(start: fragment.motionStart ?? word.start, end: fragment.motionEnd ?? word.end)
        }
        maxWordFloatEnd = latestFloatEnd
        super.init(frame: CGRect(origin: .zero, size: layout.size))
        base.contents = sharpImage.cgImage; base.contentsScale = scale; base.frame = bounds; layer.addSublayer(base)
        ruby.contents = sharpRubyImage.cgImage; ruby.contentsScale = scale; ruby.frame = bounds; layer.addSublayer(ruby)
        var rubyAdvances: [String: Double] = [:]
        for fragment in layout.rubyFragments where fragment.rect.width > 0
            && (!hideRomanization || fragment.kind != .romanization) {
            let piece = CALayer()
            piece.frame = fragment.rect
            piece.contents = sharpRubyImage.cgImage
            piece.contentsScale = scale
            piece.contentsRect = CGRect(x: fragment.rect.minX / layout.size.width, y: fragment.rect.minY / layout.size.height,
                                        width: fragment.rect.width / layout.size.width, height: fragment.rect.height / layout.size.height)
            let mask = CAGradientLayer()
            mask.frame = piece.bounds
            piece.mask = mask
            let visibility: CALayer?
            if fragment.kind == .romanization {
                let group = CALayer(); group.frame = bounds
                layer.addSublayer(group); group.addSublayer(piece); visibility = group
            } else { layer.addSublayer(piece); visibility = nil }
            let key = "\(fragment.kind.rawValue):\(fragment.wordIndex):\(fragment.segmentIndex)"
            let maskWidth = rubyWidths[key, default: 0]
            rubyPieces.append(.init(layer: piece, visibility: visibility, mask: mask, fragment: fragment,
                                    maskWidth: maskWidth, advance: rubyAdvances[key, default: 0]))
            rubyAdvances[key, default: 0] += fragment.rect.width
        }
        ruby.isHidden = !rubyPieces.isEmpty
        auxiliary.contentsScale = scale; auxiliary.frame = bounds; layer.addSublayer(auxiliary)
        for (kind, regions) in textLayout.auxiliaryRegions {
            let plane = CALayer(); plane.frame = bounds; plane.contents = sharpAuxiliaryImage.cgImage; plane.contentsScale = scale
            plane.mask = LyricsAuxiliaryMotion.mask(bounds: bounds, regions: regions)
            plane.name = "auxiliarySharp." + String(describing: kind)
            auxiliary.addSublayer(plane); auxiliaryPlanes[kind] = plane
        }
        // Blur the entire composed text, including annotations, before any
        // glyph cropping. Never feed blurred pixels through word masks.
        for blurLayer in [nearBlur, farBlur] {
            blurLayer.opacity = 0
            layer.addSublayer(blurLayer)
        }
        auxiliaryBlur.motionDistance = textLayout.auxiliaryPointSize
        if let blurStarter { auxiliaryBlur.showStarter(blurStarter, origin: textLayout.mainOrigin) }
        if awaitsBlurSource {
            auxiliaryBlur.waitForSource(.coreText(textLayout.rasterSnapshot(), hideRomanization: hideRomanization), fade: auxiliaryFade)
        }
        if let blur = images.blur { installBlur(blur) }
        var consumed: [Int: Double] = [:]
        for fragment in layout.fragments where fragment.rect.width > 0 {
            guard let maskIndex = maskIndexByWord[fragment.wordIndex] else { continue }
            let piece = CALayer()
            piece.frame = fragment.rect; piece.contents = sharpImage.cgImage; piece.contentsScale = scale
            piece.contentsRect = CGRect(x: fragment.rect.minX / layout.size.width, y: fragment.rect.minY / layout.size.height,
                                        width: fragment.rect.width / layout.size.width, height: fragment.rect.height / layout.size.height)
            let mask = CAGradientLayer(); mask.frame = piece.bounds
            mask.startPoint = CGPoint(x: fragment.rtl ? 1 : 0, y: 0.5); mask.endPoint = CGPoint(x: fragment.rtl ? 0 : 1, y: 0.5)
            piece.mask = mask; layer.addSublayer(piece)
            let advance = consumed[fragment.wordIndex, default: 0]
            words.append(.init(layer: piece, mask: mask, fragment: fragment, maskIndex: maskIndex, advance: advance))
            consumed[fragment.wordIndex] = advance + fragment.rect.width
        }

        // `wordIndex` addresses the display document's segmented timing atoms,
        // which may be more numerous than the provider's original words.
        let emphasis = AMLLSourceWordAnimation.chunkEmphasis(words: line.words, lineStart: line.start,
                                                             isBackground: line.isBackground, shapedChunks: layout.pronunciationEmphasisChunks)
        var characterConsumed: [Int: Double] = [:]
        var characterWordIndexes = Set<Int>()
        for fragment in layout.characterFragments where fragment.rect.width > 0 {
            guard let maskIndex = maskIndexByWord[fragment.wordIndex] else { continue }
            let piece = CALayer()
            piece.frame = fragment.rect; piece.contents = sharpImage.cgImage; piece.contentsScale = scale
            piece.contentsRect = CGRect(x: fragment.rect.minX / layout.size.width, y: fragment.rect.minY / layout.size.height,
                                        width: fragment.rect.width / layout.size.width, height: fragment.rect.height / layout.size.height)
            let mask = CAGradientLayer(); mask.frame = piece.bounds
            mask.startPoint = CGPoint(x: fragment.rtl ? 1 : 0, y: 0.5); mask.endPoint = CGPoint(x: fragment.rtl ? 0 : 1, y: 0.5)
            piece.mask = mask; layer.addSublayer(piece)
            let animation = emphasis.indices.contains(fragment.wordIndex)
                ? emphasis[fragment.wordIndex][fragment.characterIndex] : nil
            let advance = characterConsumed[fragment.wordIndex, default: 0]
            characters.append(.init(layer: piece, mask: mask, fragment: fragment, maskIndex: maskIndex,
                                    advance: advance, animation: animation))
            characterConsumed[fragment.wordIndex] = advance + fragment.rect.width
            characterWordIndexes.insert(fragment.wordIndex)
        }
        // A shaped run may legitimately have no per-character fragment (for
        // example a fallback glyph with a zero advance). Keep the cached
        // whole-line raster visible in that case instead of making the lyric
        // disappear merely because word timing exists.
        base.isHidden = !words.isEmpty && !characters.isEmpty
        for word in words where characterWordIndexes.contains(word.fragment.wordIndex) {
            word.layer.isHidden = true
        }
        let piecesByRange = Dictionary(grouping: characters, by: \.fragment.range)
        for unit in LyricsBlossomEmphasisLayout.units(in: layout, line: line) {
            guard let first = unit.glyphs.first,
                  let anchor = piecesByRange[first.range]?.first(where: { $0.fragment.rect.minY == first.rect.minY }) else { continue }
            let members = characters.filter { NSIntersectionRange(unit.range, $0.fragment.range) == $0.fragment.range }
                .map(\.layer) + words.filter { NSIntersectionRange(unit.range, $0.fragment.range) == $0.fragment.range }.map(\.layer)
            emphasisWords.append(.init(unit: unit, anchor: anchor, members: members))
        }
        for unit in LyricsXNativeLayoutBuilder.wordGroups(in: layout, line: line) {
            guard let first = unit.glyphs.first,
                  let anchor = piecesByRange[first.range]?.first(where: { abs($0.fragment.rect.minY - first.rect.minY) < 0.5 }) else { continue }
            let members = characters.filter { NSIntersectionRange(unit.range, $0.fragment.range) == $0.fragment.range }
                .map(\.layer) + words.filter { NSIntersectionRange(unit.range, $0.fragment.range) == $0.fragment.range }.map(\.layer)
            nativeAccentWords.append(.init(unit: unit, anchor: anchor, members: members))
        }
        maxEmphasisEnd = emphasisWords.reduce(latestFloatEnd + 3) { end, word in
            max(end, word.unit.start - line.start + max(word.unit.model.windowEnd, word.unit.model.secondaryStart + 4))
        }
        maxEmphasisEnd = nativeAccentWords.reduce(maxEmphasisEnd) { end, word in
            max(end, word.unit.end - line.start + 4.0)
        }
        isAccessibilityElement = true
        accessibilityLabel = layoutLineAccessibilityText()
        accessibilityTraits = .button
        accessibilityIdentifier = "lyricRow." + line.id
    }

    func updateAuxiliaryVisibility(_ fade: LyricsAuxiliaryFade) {
        auxiliaryFade = fade
        auxiliaryBlur.update(fade)
        for (kind, plane) in auxiliaryPlanes {
            fade.applyGeometry(to: plane, kind: kind, distance: auxiliaryDistance, offset: auxiliarySlotOffsets[kind] ?? 0)
            fade.applyVisibility(to: plane, kind: kind)
        }
        for entry in rubyPieces {
            if let visibility = entry.visibility {
                fade.applyGeometry(to: visibility, kind: .romanization, distance: auxiliaryDistance, offset: auxiliarySlotOffsets[.romanization] ?? 0)
                fade.applyVisibility(to: visibility, kind: .romanization)
            }
        }
    }

    func captureAuxiliaryBlur() -> LyricsAuxiliaryBlurStarter? { auxiliaryBlur.snapshot(origin: textLayout.mainOrigin) }

    var mainOrigin: CGPoint { textLayout.mainOrigin }
    var auxiliaryDistance: CGFloat { textLayout.auxiliaryPointSize }
    var renderedAuxiliarySlots: [LyricsAuxiliaryKind: CGFloat] {
        var result: [LyricsAuxiliaryKind: CGFloat] = [:]
        for (kind, plane) in auxiliaryPlanes {
            if let y = textLayout.auxiliaryRegions[kind]?.map(\.minY).min() {
                result[kind] = plane.convert(CGPoint(x: 0, y: y), to: layer).y - textLayout.mainOrigin.y
            }
        }
        return result
    }
    func setAuxiliarySlotOffsets(_ offsets: [LyricsAuxiliaryKind: CGFloat]) { auxiliarySlotOffsets = offsets; auxiliaryBlur.slotOffsets = offsets }

    func releaseAuxiliarySourceWait() { auxiliaryBlur.releaseSourceWait() }

    required init?(coder _: NSCoder) {
        nil
    }

    override func accessibilityActivate() -> Bool {
        onSeek?(); return onSeek != nil
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -22, dy: -22).contains(point) || super.point(inside: point, with: event)
    }

    func setCanSeek(_ value: Bool) {
        guard lastCanSeek != value else { return }
        lastCanSeek = value
        accessibilityTraits = value ? .button : []
        accessibilityHint = value ? NSLocalizedString("render.seekHint", comment: "") : nil
        accessibilityCustomActions = value ? [
            UIAccessibilityCustomAction(
                name: NSLocalizedString("render.seekHint", comment: ""),
                target: self,
                selector: #selector(seekFromAccessibility)
            ),
        ] : nil
    }

    private func layoutLineAccessibilityText() -> String {
        // The layout already applies the visibility/profile rules. Repeating
        // them here keeps VoiceOver in the same order as the pixels without
        // exposing parser-only metadata.
        accessibilityConfiguration.accessibilityText(for: line, displayingInlineRomanization: displaysInlineRomanization)
    }

    private var displaysInlineRomanization: Bool {
        textLayout.rubyFragments.contains { $0.kind == .romanization }
    }

    private var accessibilityConfiguration = LyricsRenderConfiguration()

    @objc private func seekFromAccessibility() -> Bool {
        guard onSeek != nil else { return false }
        onSeek?()
        return true
    }

    private var lastVisualRow: AMLLFrameState.Row?
    private var lastVisualFlatDeparture = false
    private var lastVisualConfiguration: LyricsRenderConfiguration?
    private var lastVisualMotion = false
    private var lastWordHighlight = true
    private var lastVisualGain = 1.0
    private(set) var visualUpdateCount = 0

    func installBlur(_ images: AMLLPreparedBlurImages) {
        auxiliaryBlurRequestedMaximum = images.maximum
        auxiliaryBlur.install(images, source: .coreText(textLayout.rasterSnapshot(), hideRomanization: hidesInlineRomanization),
            size: bounds.size, fade: auxiliaryFade)
        invalidateVisualCache()
    }
    private(set) var needsHDRRetry = false

    func invalidateVisualCache() { lastVisualRow = nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A recycled CAMetalLayer may no longer own the last presented
        // drawable. Re-submit its current mask when it becomes visible again.
        if window != nil { lastVisualRow = nil }
    }

    func updateVisuals(renderer: LyricsHDRRenderer?, gain: Double, row: AMLLFrameState.Row,
                       configuration originalConfiguration: LyricsRenderConfiguration, motionEnabled: Bool, lyricTime: Double,
                       runStore: LyricsBlossomRunStore, nativeMaskStore: LyricsXNativeMaskStore,
                       documentLanguage: String, runKey: String, runRole: LyricsBlossomRunStore.Role = .body, wordHighlight: Bool = true)
    {
        var configuration = originalConfiguration
        let appleOptions = configuration.animationStyle == .appleMusic164 ? (configuration.appleMusicAnimation ?? .init()) : nil
        let usesNative273Word = appleOptions?.usesNative273Word == true
        if configuration.animationStyle == .appleMusic164 {
            configuration.gradientWidth = configuration.resolvedWordGradientWidthInEms
            configuration.advance = 0
        }
        // Dragging changes the parent position, not every word's mask.
        // A completed Metal drawable remains the row's current output until
        // its coverage, brightness or geometry changes.
        var visual = row
        visual.y = 0
        visual.scale = 1
        if runStore.draftTime != nil { visual.blossomWordExit = nil }
        if !visual.wordClock.enabled {
            var settled = AMLLWordAnimationClock()
            settled.enable(at: visual.wordClock.time)
            settled.disable()
            let settleLimit: Double = if configuration.animationStyle == .appleMusic164, visual.wordClock.time > 0 {
                max(visual.wordClock.time, max(3.0, maxWordFloatEnd - visual.wordClock.time))
            } else {
                visual.wordClock.time
            }
            settled.advance(min(settleLimit, visual.wordClock.reverseElapsed), playing: false)
            visual.wordClock = settled
        }
        let nextNativeSample: LyricsXNativeMaskStore.Sample? = wordHighlight && usesNative273Word
            ? nativeMaskStore.sample(key: runKey, row: row.lineIndex, layout: nativeMaskLayout) : nil
        let runSample: LyricsBlossomRunLayout.Sample? = wordHighlight && configuration.animationStyle == .appleMusic164
            && !usesNative273Word && (appleOptions?.word ?? 0) != 2 && hasTimedFirstWord
            ? runStore.sample(key: runKey, row: row.lineIndex, layout: blossomLayout, role: runRole) : nil
        let nextSample: LyricsBlossomRunLayout.Sample?
        if configuration.animationStyle == .appleMusic164, !usesNative273Word, configuration.tabletTypography == nil {
            let phoneFeather = Double(textLayout.font.lineHeight) * configuration.resolvedWordGradientWidthInEms
            nextSample = runSample.map { blossomLayout.withFeather($0, feather: phoneFeather) }
        } else {
            nextSample = runSample
        }
        let isDragging = runStore.draftTime != nil
        let flat = !isDragging && usesFlatDeparture(row, configuration: configuration)
        let entered = !isRomanization && runStore.emphasisEntries.contains(row.lineIndex)
        let resetHistory = emphasisEpoch != runStore.emphasisEpoch || runStore.rewindRows.contains(row.lineIndex) || entered
            || (lastVisualConfiguration != nil && lastVisualConfiguration?.emphasizeWords != configuration.emphasizeWords)
            || configuration.animationStyle != .appleMusic164
            || lastDocumentLanguage != documentLanguage
        if resetHistory {
            for word in emphasisWords { word.reset() }
            for word in nativeAccentWords { word.reset() }
        }
        lastDocumentLanguage = documentLanguage
        emphasisEpoch = runStore.emphasisEpoch
        let nextClock = configuration.animationStyle == .appleMusic164 && motionEnabled && wordHighlight && hasTimedFirstWord
            ? runStore.emphasisClock : nil
        let family = appleOptions?.selectionFamily ?? 3
        let previousTime = emphasisClock?.localTime(start: line.start, family: family == 4 ? 3 : family)
        let nextTime = nextClock?.localTime(start: line.start, family: family == 4 ? 3 : family)
        let clockChanged = emphasisClock != nextClock
        let hasActiveEmphasis = emphasisWords.contains { $0.motion?.isSoftRewinding == true || $0.motion?.isCancelling == true }
            || nativeAccentWords.contains { $0.motion?.active == true }
        let emphasisChanged = entered || hasActiveEmphasis || (isDragging && clockChanged)
            || (row.blossomWordExit == nil && clockChanged
                && (nextTime ?? -.infinity) >= -0.1 && (previousTime ?? -.infinity) <= maxEmphasisEnd)
        emphasisClock = nextClock
        emphasisEntry = entered
        let runChanged = (!flat && nextSample != blossomSample) || nextNativeSample != nativeMaskSample
        blossomSample = nextSample
        nativeMaskSample = nextNativeSample
        guard resetHistory && !emphasisPaints.isEmpty
            || emphasisChanged || runChanged || flat != lastVisualFlatDeparture || visual != lastVisualRow || configuration != lastVisualConfiguration
            || motionEnabled != lastVisualMotion || wordHighlight != lastWordHighlight || gain != lastVisualGain else { return }
        lastVisualRow = visual
        lastVisualFlatDeparture = flat
        lastVisualConfiguration = configuration
        lastVisualMotion = motionEnabled
        lastWordHighlight = wordHighlight
        lastVisualGain = gain
        visualUpdateCount += 1
        var presented = row
        presented.blossomWordExit = visual.blossomWordExit
        apply(row: presented, configuration: configuration, motionEnabled: motionEnabled,
              documentLanguage: documentLanguage, flatDeparture: flat, wordHighlight: wordHighlight, isDragging: isDragging)
        let hdrSubmitted = applyHDR(renderer: flat ? nil : renderer, gain: gain, row: presented, configuration: configuration)
        needsHDRRetry = gain > 1 && renderer != nil && !hdrSubmitted
        if needsHDRRetry { lastVisualRow = nil }
    }

    private var hasTimedFirstWord: Bool {
        guard line.precision == .word, let word = line.words.first else { return false }
        return !word.text.isEmpty && word.start.isFinite && word.end.isFinite && word.end > word.start
    }

    private func usesFlatDeparture(_ row: AMLLFrameState.Row, configuration: LyricsRenderConfiguration) -> Bool {
        configuration.animationStyle == .appleMusic164 && row.blossomWordExit != nil
            && line.precision == .word && !line.isBackground && !isRomanization
            && (configuration.appleMusicAnimation ?? .init()).word != 2
            && (configuration.appleMusicAnimation ?? .init()).cutsForegroundOnDeparture
    }

    private func uniformWordBrightness(_ row: AMLLFrameState.Row, configuration: LyricsRenderConfiguration) -> Double? {
        guard configuration.animationStyle == .appleMusic164,
              (configuration.appleMusicAnimation ?? .init()).word == 2 else { return nil }
        return row.retirement != nil ? row.brightAlpha
            : row.active || row.visualFocus == .holding || row.visualFocus == .preparing ? row.brightAlpha : row.darkAlpha
    }

    private func blossomEmphasis(_ model: LyricsBlossomWordEmphasis, index: Int, start: Double,
                                  row: AMLLFrameState.Row,
                                  options: LyricsBlossomAnimationOptions, emphasized: Bool) -> LyricsBlossomWordEmphasis.Sample {
        let wordOffset = start - line.start
        let exit = row.blossomWordExit
        let liveClock = row.wordClock
        let sourceClock = exit?.emphasisClock ?? emphasisClock
        let sourceElapsed = sourceClock?.localTime(start: start, family: options.selectionFamily)
        if sourceElapsed == nil, !liveClock.enabled, exit == nil, liveClock.time <= 0 {
            let ordinary = row.fillComplete ? model.liftAmplitude : 0
            return .init(lift: ordinary, ordinaryLift: ordinary)
        }
        let activeClock = exit?.clock ?? liveClock
        let elapsed = sourceElapsed ?? activeClock.time - wordOffset
        return model.sample(index: index, elapsed: elapsed,
                            releasedFor: exit?.elapsed, modern: options.emphasis != 0, emphasis: emphasized,
                            liveElapsed: emphasisClock?.localTime(start: start, family: options.selectionFamily))
    }

    /// One geometry calculation feeds both the SDR gradient and HDR coverage.
    /// Unsupported/untimed mappings retain the established AMLL fallback.
    private func fillWindow(range: NSRange, rect: CGRect, maskIndex: Int, advance: Double,
                            row: AMLLFrameState.Row, configuration: LyricsRenderConfiguration) -> (edge: Double, feather: Double) {
        if configuration.animationStyle == .appleMusic164,
           (configuration.appleMusicAnimation ?? .init()).usesNative273Word,
           let nativeMaskSample,
           let window = nativeMaskSample.window(for: range, rect: rect) {
            return window
        }
        if configuration.animationStyle == .appleMusic164, let blossomSample,
           let edge = blossomLayout.edge(for: range, sample: blossomSample) {
            return (edge, blossomSample.feather)
        }
        let feather = textLayout.font.lineHeight * configuration.resolvedWordGradientWidthInEms
        let edge = row.fillComplete ? rect.width + feather
            : AMLLWordMask.edge(time: line.start + row.wordClock.time, index: maskIndex,
                                words: maskWords, feather: feather) - advance
        return (edge, feather)
    }

    private func runFill(range: NSRange, row: AMLLFrameState.Row,
                         configuration: LyricsRenderConfiguration, cutsOverlay: Bool = false) -> LyricsBlossomRunFill? {
        guard appliesSourceRunFill,
              let blossomSample, blossomLayout.edge(for: range, sample: blossomSample) != nil else { return nil }
        return row.blossomFill(cutsOverlay: cutsOverlay)
    }

    private func sourcePaint(range: NSRange, front: Double, back: Double, brightness: Double,
                             forced: Bool) -> LyricsBlossomRunFill.Paint? {
        guard let blossomSample, blossomLayout.edge(for: range, sample: blossomSample) != nil else { return nil }
        return .init(front: front, back: back, brightness: brightness, forced: forced && front > 0)
    }

    private func applyMask(_ mask: CAGradientLayer, range: NSRange, width: Double, rtl: Bool,
                           edge: Double, feather: Double, front: Double, back: Double, forced: Bool) {
        let paint = sourcePaint(range: range, front: front, back: back, brightness: 1, forced: forced)
        let first = paint.map { Double($0.front.alpha) } ?? front
        let last = paint.map { Double($0.back.alpha) } ?? back
        let start = edge / width, end = (edge + max(0.0001, feather)) / width
        mask.colors = [UIColor.white.withAlphaComponent(first).cgColor, UIColor.white.withAlphaComponent(last).cgColor]
        mask.locations = [0, 1]
        // Preserve the full slope when only part of the feather crosses a glyph.
        mask.startPoint = CGPoint(x: rtl ? 1 - start : start, y: 0.5)
        mask.endPoint = CGPoint(x: rtl ? 1 - end : end, y: 0.5)
    }

    private func sourceRunFillEnabled(_ configuration: LyricsRenderConfiguration) -> Bool {
        guard base.isHidden, configuration.animationStyle == .appleMusic164,
              (configuration.appleMusicAnimation ?? .init()).cutsForegroundOnDeparture,
              !line.isBackground,
              let blossomSample, !blossomLayout.records.isEmpty, blossomLayout.fallbackCount == 0 else { return false }
        return words.allSatisfy { $0.layer.isHidden || blossomLayout.edge(for: $0.fragment.range, sample: blossomSample) != nil }
            && characters.allSatisfy { blossomLayout.edge(for: $0.fragment.range, sample: blossomSample) != nil }
    }

    private func configureRunFillGroup(enabled: Bool, sharpWeight: Float) {
        if enabled {
            if runFillGroup == nil {
                let group = CALayer()
                group.name = "blossomRunFill"
                group.allowsGroupOpacity = true
                layer.addSublayer(group)
                runFillGroup = group
            }
            runFillGroup?.frame = bounds
            runFillGroup?.opacity = sharpWeight
        } else if let group = runFillGroup {
            for piece in words.map(\.layer) + characters.map(\.layer) where piece.superlayer === group {
                layer.addSublayer(piece)
            }
            group.removeFromSuperlayer()
            runFillGroup = nil
        }
    }

    private func applyRunFillBase(to piece: CALayer, opacity: Float) {
        guard let group = runFillGroup else { return }
        if piece.superlayer !== group { group.addSublayer(piece) }
        let key = ObjectIdentifier(piece)
        let base: CALayer
        if let existing = runFillBases[key] { base = existing }
        else {
            base = CALayer()
            base.contents = piece.contents
            base.contentsRect = piece.contentsRect
            base.contentsScale = piece.contentsScale
            runFillBases[key] = base
        }
        if base.superlayer !== group { group.insertSublayer(base, below: piece) }
        base.bounds = piece.bounds
        base.position = piece.position
        base.transform = piece.transform
        base.opacity = opacity
        base.isHidden = piece.isHidden
    }

    private func presentEmphasis(row: AMLLFrameState.Row, options: LyricsBlossomAnimationOptions,
                                 configuration: LyricsRenderConfiguration, bright: Double, dark: Double,
                                 sharpWeight: Float, cutsOverlay: Bool, isDragging: Bool = false) {
        let exit = row.blossomWordExit
        let clock = exit?.emphasisClock ?? emphasisClock
        let family = options.selectionFamily
        let modern = options.emphasis != 0
        let liftUnit = LyricsRenderConfiguration.appleMusic164CalibratedLiftPoints / LyricsBlossomWordEmphasis.ordinaryLiftAmplitude
        let sigma = LyricsBlossomEmphasisPaint.standardDeviation(uiScale: blossomLayout.pixelsPerPoint, pixelsPerPoint: blossomLayout.pixelsPerPoint)
        for word in emphasisWords {
            let unit = word.unit, model = unit.model
            let elapsed = clock?.localTime(start: unit.start, family: family)
                ?? (exit?.clock ?? row.wordClock).time - (unit.start - line.start)
            let ascii = unit.kind == .dualASCII
            let keepAlive = word.motion?.isSoftRewinding == true || word.motion?.isCancelling == true
                || (isDragging && word.motion != nil)
            guard elapsed >= 0 || keepAlive else { continue }
            let allowMidWord = !isDragging
            let animatedEntry = elapsed <= 0 || (allowMidWord && elapsed < model.span)
            if word.motion == nil {
                guard elapsed >= 0 else { continue }
                word.motion = .init(model, ascii: ascii)
                if emphasisEntry, !animatedEntry {
                    word.motion?.tick(time: elapsed, delta: clock?.delta ?? 0, modern: modern,
                                      lateEntry: true, softRewind: isDragging)
                    word.clock = clock
                } else {
                    word.motion?.reconstruct(time: elapsed, modern: modern)
                    word.clock = clock
                }
            } else if let clock, word.clock != clock, word.exitElapsed == nil {
                let delta = clock.springTime - (word.clock?.springTime ?? clock.springTime)
                word.motion?.tick(time: elapsed, delta: max(0, delta), modern: modern, softRewind: isDragging)
                word.clock = clock
            }
            if let release = exit?.elapsed {
                if word.exitElapsed == nil { word.motion?.leave(modern: modern) }
                let delta = release - (word.exitElapsed ?? 0)
                let live = emphasisClock?.localTime(start: unit.start, family: family) ?? elapsed + release
                if delta > 0 { word.motion?.tick(time: live, delta: delta, modern: modern) }
                word.exitElapsed = release
            }
            guard let motion = word.motion else { continue }
            if !motion.window, !ascii {
                let transform = CGAffineTransform(translationX: 0, y: isRomanization ? 0 : -motion.baseLift * liftUnit)
                for member in word.members {
                    member.setAffineTransform(transform)
                    runFillBases[ObjectIdentifier(member)]?.setAffineTransform(transform)
                }
                continue
            }
            var stamps: [LyricsBlossomEmphasisPaint.Stamp] = []
            let spacing = unit.bounds.width / Double(model.glyphCount)
            func stamp(_ rect: CGRect, _ sample: LyricsBlossomWordEmphasis.Sample) -> LyricsBlossomEmphasisPaint.Stamp {
                let x = spacing * sample.fanOffset * (unit.rtl ? -1 : 1)
                let y = isRomanization ? 0 : -sample.lift * liftUnit
                return .init(rect: rect, transform: CGAffineTransform(translationX: x, y: y).scaledBy(x: sample.scale, y: sample.scale))
            }
            if ascii {
                stamps = [stamp(unit.bounds, .init(lift: motion.firstLift)), stamp(unit.bounds, .init(lift: motion.secondLift))]
            } else {
                for glyph in unit.glyphs {
                    if let previous = motion.historicalPose(glyph.scalarIndex) { stamps.append(stamp(glyph.rect, previous)) }
                    stamps.append(stamp(glyph.rect, motion.pose(glyph.scalarIndex)))
                }
            }
            let anchor = word.anchor
            let range = anchor.fragment.range
            let fill = runFill(range: range, row: row, configuration: configuration, cutsOverlay: cutsOverlay)
            let (edge, feather) = fillWindow(range: range, rect: anchor.fragment.rect, maskIndex: anchor.maskIndex,
                                           advance: anchor.advance, row: row, configuration: configuration)
            let bounds = CGRect(x: unit.bounds.minX - 15, y: unit.bounds.minY - 15,
                                width: unit.bounds.width + 30, height: unit.bounds.height + 19)
            let anchorOffset = unit.rtl ? bounds.maxX - anchor.fragment.rect.maxX : anchor.fragment.rect.minX - bounds.minX
            let front = fill?.overlay ?? bright
            let back = fill == nil ? dark : 0
            let effectivePaintAlpha = max(fill?.base ?? 0, max(front, back)) * (row.blossomInk == nil ? row.opacity : 1)
            let glow = LyricsBlossomEmphasisPaint.glowOpacity(motion.glowOpacity, paintAlpha: effectivePaintAlpha)
            let paint = LyricsBlossomEmphasisPaint(bounds: bounds, edge: edge + anchorOffset, feather: max(0.0001, feather),
                rtl: unit.rtl, front: front, back: back, base: fill?.base ?? 0,
                hasRunPaint: sourcePaint(range: range, front: front, back: back, brightness: 1, forced: fill != nil) != nil,
                forced: fill != nil && front > 0, glow: glow, sigma: sigma, stamps: stamps)
            let presentation = word.presentation ?? LyricsBlossomEmphasisLayer()
            if presentation.layer.superlayer !== layer { layer.addSublayer(presentation.layer) }
            presentation.apply(paint, image: sharpImage, atlas: textLayout.size, opacity: sharpWeight)
            for member in word.members {
                member.opacity = 0
                let key = ObjectIdentifier(member)
                runFillBases[key]?.opacity = 0
                composedPieces.insert(key)
            }
            emphasisPaints.append(paint)
            word.presentation = presentation
        }
    }

    private func presentNative273Emphasis(row: AMLLFrameState.Row, options: LyricsBlossomAnimationOptions,
                                          configuration: LyricsRenderConfiguration, documentLanguage: String,
                                          bright: Double, dark: Double, sharpWeight: Float,
                                          cutsOverlay: Bool, isDragging: Bool = false) {
        let exit = row.blossomWordExit
        let clock = exit?.emphasisClock ?? emphasisClock
        let allowCJK = options.allowNative273CJKEmphasis
        for word in nativeAccentWords {
            let unit = word.unit
            guard let accent = LyricsXNativeAccent(
                start: unit.start,
                end: unit.end,
                utf16Length: unit.utf16Length,
                language: documentLanguage,
                isBackground: line.isBackground,
                allowsEmphasis: configuration.emphasizeWords,
                allowCJK: allowCJK
            ) else {
                word.presentation?.layer.isHidden = true
                continue
            }
            let elapsed = clock?.localTime(start: unit.start, family: 3)
                ?? (exit?.clock ?? row.wordClock).time + LyricsXNativeDefaults.animationHeadstart - (unit.start - line.start)
            if word.configuredLanguage != documentLanguage || word.configuredAllowCJK != allowCJK {
                word.reset()
                word.configuredLanguage = documentLanguage
                word.configuredAllowCJK = allowCJK
            }
            if elapsed < 0 {
                if word.motion != nil { word.reset() }
                continue
            }
            if word.motion == nil {
                let glyphInputs = unit.glyphs.map { glyph in
                    LyricsXNativeAccentMotion.GlyphInput(
                        rect: glyph.rect,
                        wordLocalOrigin: CGPoint(x: glyph.rect.minX - unit.bounds.minX,
                                                 y: glyph.rect.minY - unit.bounds.minY)
                    )
                }
                var motion = LyricsXNativeAccentMotion(accent: accent, wordBounds: unit.bounds, glyphs: glyphInputs)
                if elapsed > 0.02 {
                    motion.reconstruct(elapsed: elapsed)
                } else {
                    motion.step(localElapsed: elapsed, delta: clock?.delta ?? 0)
                }
                word.motion = motion
                word.clock = clock
            } else if let clock, word.clock != clock {
                let delta = isDragging ? 0 : max(0, clock.springTime - (word.clock?.springTime ?? clock.springTime))
                if isDragging {
                    word.motion?.reconstruct(elapsed: elapsed)
                } else {
                    word.motion?.step(localElapsed: elapsed, delta: delta)
                }
                word.clock = clock
            }
            guard let motion = word.motion, motion.active || motion.glowOpacity > 0.002 else { continue }
            var stamps = motion.stamps()
            if isRomanization {
                for index in stamps.indices {
                    stamps[index].transform.ty = 0
                }
            }
            let anchor = word.anchor
            let range = anchor.fragment.range
            let fill = runFill(range: range, row: row, configuration: configuration, cutsOverlay: cutsOverlay)
            let (edge, feather) = fillWindow(range: range, rect: anchor.fragment.rect, maskIndex: anchor.maskIndex,
                                           advance: anchor.advance, row: row, configuration: configuration)
            let inset = CGFloat(LyricsXNativeDefaults.glowRadius * 3)
            let bounds = CGRect(x: unit.bounds.minX - inset, y: unit.bounds.minY - inset,
                                width: unit.bounds.width + inset * 2, height: unit.bounds.height + inset * 2)
            let anchorOffset = unit.rtl ? bounds.maxX - anchor.fragment.rect.maxX : anchor.fragment.rect.minX - bounds.minX
            let front = fill?.overlay ?? bright
            let back = fill == nil ? dark : 0
            let paint = LyricsBlossomEmphasisPaint(
                bounds: bounds,
                edge: edge + anchorOffset,
                feather: max(0.0001, feather),
                rtl: unit.rtl,
                front: front,
                back: back,
                base: fill?.base ?? 0,
                hasRunPaint: sourcePaint(range: range, front: front, back: back, brightness: 1, forced: fill != nil) != nil,
                forced: fill != nil && front > 0,
                glow: motion.glowOpacity,
                sigma: LyricsXNativeDefaults.glowRadius,
                stamps: stamps
            )
            let presentation = word.presentation ?? LyricsBlossomEmphasisLayer()
            if presentation.layer.superlayer !== layer { layer.addSublayer(presentation.layer) }
            presentation.apply(paint, image: sharpImage, atlas: textLayout.size, opacity: sharpWeight)
            for member in word.members {
                member.opacity = 0
                let key = ObjectIdentifier(member)
                runFillBases[key]?.opacity = 0
                composedPieces.insert(key)
            }
            emphasisPaints.append(paint)
            word.presentation = presentation
        }
    }

    func apply(row: AMLLFrameState.Row, configuration: LyricsRenderConfiguration, motionEnabled: Bool,
               documentLanguage: String = "", flatDeparture: Bool = false, wordHighlight: Bool = true, isDragging: Bool = false) {
        if accessibilityConfiguration != configuration {
            accessibilityConfiguration = configuration
            accessibilityLabel = layoutLineAccessibilityText()
        }
        let uniform = uniformWordBrightness(row, configuration: configuration)
        let dark = uniform ?? row.blossomInk?.base ?? row.darkAlpha
        let bright = flatDeparture ? dark : uniform ?? row.blossomInk.map { max($0.base, $0.front) } ?? row.brightAlpha
        let effectClock = row.blossomWordExit?.clock ?? row.wordClock
        let effectWeight = row.blossomWordExit?.weight ?? 1
        for base in runFillBases.values { base.opacity = 0 }
        for word in emphasisWords { word.presentation?.layer.isHidden = true }
        for word in nativeAccentWords { word.presentation?.layer.isHidden = true }
        emphasisPaints.removeAll(keepingCapacity: true)
        composedPieces.removeAll(keepingCapacity: true)
        let blurRadius = LyricsAnimationBlur.displayRadius(row.blur, style: configuration.animationStyle)
        let weights = LyricsAnimationBlur.weights(radius: blurRadius, maximum: blurMaximum)
        let sharpWeight = weights.sharp
        base.isHidden = wordHighlight && !words.isEmpty && !characters.isEmpty
        let sourceFill = wordHighlight && sourceRunFillEnabled(configuration)
        appliesSourceRunFill = sourceFill
        configureRunFillGroup(enabled: sourceFill, sharpWeight: sharpWeight)
        let blossom = configuration.animationStyle == .appleMusic164 ? (configuration.appleMusicAnimation ?? .init()) : nil
        let liftUnit = Double(textLayout.font.pointSize)
        let blossomLiftUnit = LyricsRenderConfiguration.appleMusic164CalibratedLiftPoints / LyricsBlossomWordEmphasis.ordinaryLiftAmplitude
        // A blurred bitmap has no word mask. Preserve the same unplayed
        // brightness instead of displaying its white pixels at full alpha.
        let crossfadeBrightness: Double? = if let blossom, blossom.usesNative273Word,
                                              let mix = nativeMaskSample?.crossfadeAlpha {
            dark + (bright - dark) * mix
        } else { nil }
        let lineBrightness = crossfadeBrightness ?? (row.retirement != nil ? bright
            : (row.active || row.visualFocus == .holding ? (blossom == nil ? 1.0 : bright) : dark))
        let blurredAlpha = Float(sourceFill ? row.blossomFill(dark: dark, cutsOverlay: flatDeparture).base
            : (row.retirement != nil ? bright : (words.isEmpty || !wordHighlight ? lineBrightness : dark)))
        nearBlur.opacity = weights.near * blurredAlpha
        farBlur.opacity = weights.far * blurredAlpha
        // Remove the native focus normalization before the source's two passes.
        // The parent still owns visibility, including Hide Played Lines.
        let bodyOpacity = wordHighlight && row.blossomInk != nil ? 1
            : (sourceFill ? min(1, row.opacity / 0.85) : row.opacity)
        alpha = bodyOpacity * (line.isBackground && blossom == nil ? 0.4 : 1)
        let annotationWeight = Float(sourceFill || (wordHighlight && row.blossomInk != nil)
            ? row.opacity / max(0.0001, bodyOpacity) : 1)
        ruby.opacity = sharpWeight * annotationWeight
        for entry in rubyPieces {
            entry.layer.opacity = sharpWeight * annotationWeight
            if !wordHighlight {
                entry.layer.setAffineTransform(.identity)
                entry.mask.colors = [UIColor.white.cgColor, UIColor.white.cgColor]
                continue
            }
            let fragment = entry.fragment
            if fragment.kind == .ruby, textLayout.sourceAtoms.indices.contains(fragment.wordIndex) {
                let word = textLayout.sourceAtoms[fragment.wordIndex].word
                let start = fragment.motionStart ?? word.start
                let end = fragment.motionEnd ?? word.end
                let offset: Double
                if let blossom, blossom.usesNative273Word, let nativeMaskSample {
                    offset = nativeMaskSample.lift(for: fragment.range)
                } else if let blossom {
                    let model = LyricsBlossomWordEmphasis(text: word.text, span: end - start, glyphCount: 1)
                    offset = -blossomEmphasis(model, index: 0, start: start, row: row,
                        options: blossom, emphasized: false).lift * blossomLiftUnit
                } else {
                    let elapsed = effectClock.floatElapsed(wordStart: start - line.start, duration: end - start)
                    offset = AMLLSourceWordAnimation.wordFloat(elapsed: elapsed, duration: end - start,
                                                               isBackground: line.isBackground) * liftUnit * effectWeight
                }
                entry.layer.setAffineTransform(CGAffineTransform(translationX: 0, y: motionEnabled && !isRomanization ? offset : 0))
            }
            guard let start = fragment.start, let end = fragment.end,
                  start.isFinite, end.isFinite, end > start
            else {
                // Legacy/untimed annotation remains visible; never manufacture
                // syllable timing from its character count.
                entry.mask.colors = [UIColor.white.cgColor, UIColor.white.cgColor]
                continue
            }
            if let uniform {
                let color = UIColor.white.withAlphaComponent(uniform).cgColor
                entry.mask.colors = [color, color]
                continue
            }
            if flatDeparture {
                let color = UIColor.white.withAlphaComponent(dark).cgColor
                entry.mask.colors = [color, color]
                continue
            }
            let width = max(1, fragment.rect.width)
            let feather = max(0.0001, textLayout.font.lineHeight * configuration.gradientWidth * 0.5)
            let edge = AMLLWordMask.edge(time: line.start + row.wordClock.time, index: 0,
                                         words: [.init(start: start, end: end, width: entry.maskWidth)], feather: feather) - entry.advance
            let first = edge / width, last = (edge + feather) / width
            entry.mask.colors = [UIColor.white.cgColor, UIColor.white.withAlphaComponent(dark).cgColor]
            entry.mask.locations = [0, 1]
            entry.mask.startPoint = CGPoint(x: fragment.rtl ? 1 - first : first, y: 0.5)
            entry.mask.endPoint = CGPoint(x: fragment.rtl ? 1 - last : last, y: 0.5)
        }
        auxiliary.opacity = sharpWeight * annotationWeight
        base.opacity = Float(words.isEmpty || !wordHighlight ? lineBrightness : dark) * sharpWeight
        // Fully blurred inactive rows need only two whole-line layers.
        // Their word clocks remain engine-owned and catch up when sharp.
        for entry in words {
            entry.layer.opacity = wordHighlight ? sharpWeight : 0
        }
        for entry in characters {
            entry.layer.opacity = wordHighlight ? sharpWeight : 0
        }
        if sharpWeight == 0 || !wordHighlight {
            return
        }
        for entry in words {
            guard !entry.layer.isHidden else { continue }
            let word = entry.fragment.word
            var lift = 0.0
            if motionEnabled && !isRomanization {
                let duration = word.end - word.start
                if let blossom, blossom.usesNative273Word, let nativeMaskSample {
                    lift = nativeMaskSample.lift(for: entry.fragment.range)
                } else if let blossom {
                    let model = LyricsBlossomWordEmphasis(text: word.text, span: duration, glyphCount: 1)
                    lift = -blossomEmphasis(model, index: 0, start: word.start, row: row,
                        options: blossom, emphasized: false).lift * blossomLiftUnit
                } else {
                    let elapsed = effectClock.floatElapsed(wordStart: word.start - line.start, duration: duration)
                    lift = AMLLSourceWordAnimation.wordFloat(elapsed: elapsed, duration: duration, isBackground: line.isBackground)
                        * liftUnit * effectWeight
                }
            }
            entry.layer.setAffineTransform(CGAffineTransform(translationX: 0, y: lift))
            let fill = runFill(range: entry.fragment.range, row: row, configuration: configuration, cutsOverlay: flatDeparture)
            if let fill { applyRunFillBase(to: entry.layer, opacity: Float(fill.base)) }
            if flatDeparture {
                if fill != nil {
                    entry.layer.opacity = 0
                } else {
                    let color = UIColor.white.withAlphaComponent(dark).cgColor
                    entry.mask.colors = [color, color]
                    entry.layer.opacity = sharpWeight
                }
                continue
            }
            let (edge, feather) = fillWindow(range: entry.fragment.range, rect: entry.fragment.rect,
                maskIndex: entry.maskIndex, advance: entry.advance, row: row, configuration: configuration)
            let width = max(1, entry.fragment.rect.width)
            applyMask(entry.mask, range: entry.fragment.range, width: width, rtl: entry.fragment.rtl,
                      edge: edge, feather: feather, front: fill?.overlay ?? bright, back: fill == nil ? dark : 0,
                      forced: fill != nil)
            entry.layer.opacity = fill == nil ? sharpWeight : 1
        }
        for entry in characters {
            let word = entry.fragment.word
            let scale: Double, x: Double, y: Double, glow: Double, glowRadius: Double
            if let blossom, blossom.usesNative273Word, let nativeMaskSample {
                scale = 1; x = 0
                y = motionEnabled && !isRomanization ? nativeMaskSample.lift(for: entry.fragment.range) : 0
                glow = 0; glowRadius = 0
            } else if let blossom {
                let model = LyricsBlossomWordEmphasis(text: word.text, span: word.end - word.start, glyphCount: 1)
                let lift = motionEnabled && !isRomanization ? blossomEmphasis(model, index: 0, start: word.start,
                    row: row, options: blossom, emphasized: false).lift : 0
                scale = 1; x = 0; y = -lift * blossomLiftUnit; glow = 0; glowRadius = 0
            } else {
                let presentation = motionEnabled && configuration.emphasizeWords
                    ? entry.animation?.sample(lineTime: effectClock.time) : nil
                scale = 1 + ((presentation?.scale ?? 1) - 1) * effectWeight
                x = (presentation?.offsetX ?? 0) * effectWeight * textLayout.font.pointSize
                var offset = (presentation?.offsetY ?? 0) * effectWeight * textLayout.font.pointSize
                if motionEnabled && !isRomanization {
                    let duration = max(0.001, word.end - word.start)
                    let elapsed = effectClock.floatElapsed(wordStart: word.start - line.start, duration: duration)
                    offset += AMLLSourceWordAnimation.wordFloat(elapsed: elapsed, duration: duration, isBackground: line.isBackground)
                        * liftUnit * effectWeight
                }
                y = isRomanization ? 0 : offset
                glow = (presentation?.glowOpacity ?? 0) * effectWeight
                glowRadius = (presentation?.glowRadius ?? 0) * effectWeight * textLayout.font.pointSize
            }
            entry.layer.setAffineTransform(CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale))
            entry.layer.shadowColor = UIColor.white.cgColor
            entry.layer.shadowRadius = glowRadius
            entry.layer.shadowOpacity = Float(glow)
            entry.layer.shadowOffset = .zero
            let fill = runFill(range: entry.fragment.range, row: row, configuration: configuration, cutsOverlay: flatDeparture)
            if let fill { applyRunFillBase(to: entry.layer, opacity: Float(fill.base)) }
            if flatDeparture {
                if fill != nil {
                    entry.layer.opacity = 0
                } else {
                    let color = UIColor.white.withAlphaComponent(dark).cgColor
                    entry.mask.colors = [color, color]
                    entry.layer.opacity = sharpWeight
                }
                continue
            }
            let (edge, feather) = fillWindow(range: entry.fragment.range, rect: entry.fragment.rect,
                maskIndex: entry.maskIndex, advance: entry.advance, row: row, configuration: configuration)
            let width = max(1, entry.fragment.rect.width)
            applyMask(entry.mask, range: entry.fragment.range, width: width, rtl: entry.fragment.rtl,
                      edge: edge, feather: feather, front: fill?.overlay ?? bright, back: fill == nil ? dark : 0,
                      forced: fill != nil)
            entry.layer.opacity = fill == nil ? sharpWeight : 1
        }
        if let blossom, motionEnabled, configuration.emphasizeWords {
            if blossom.usesNative273Emphasis {
                presentNative273Emphasis(row: row, options: blossom, configuration: configuration,
                                         documentLanguage: documentLanguage, bright: bright, dark: dark,
                                         sharpWeight: sharpWeight, cutsOverlay: flatDeparture, isDragging: isDragging)
            } else {
                presentEmphasis(row: row, options: blossom, configuration: configuration, bright: bright, dark: dark,
                                sharpWeight: sharpWeight, cutsOverlay: flatDeparture, isDragging: isDragging)
            }
        }
    }

    @discardableResult
    func applyHDR(renderer: LyricsHDRRenderer?, gain: Double, row: AMLLFrameState.Row,
                  configuration: LyricsRenderConfiguration) -> Bool {
        guard let renderer, window != nil else {
            hdrRow?.layer.removeFromSuperlayer(); hdrRow = nil
            return true
        }
        let blurRadius = LyricsAnimationBlur.displayRadius(row.blur, style: configuration.animationStyle)
        let sharpWeight = LyricsAnimationBlur.weights(radius: blurRadius, maximum: blurMaximum).sharp
        guard sharpWeight > 0 else { hdrRow?.layer.isHidden = true; return true }
        if hdrRow == nil, let image = sharpImage.cgImage {
            hdrRow = LyricsHDRRow(renderer: renderer, image: image, size: textLayout.size,
                                  scale: window?.screen.scale ?? 1, padding: textLayout.font.pointSize * 3)
            if let hdrRow {
                layer.addSublayer(hdrRow.layer)
            }
        }
        guard let hdrRow else { return false }
        var pieces: [LyricsHDRRow.Piece] = []
        let uniform = uniformWordBrightness(row, configuration: configuration)
        let foreground = uniform ?? row.blossomInk.map { max($0.base, $0.front) } ?? row.brightAlpha
        let background = uniform ?? row.blossomInk?.base ?? row.darkAlpha
        if !base.isHidden {
            let activeOpacity = configuration.animationStyle == .appleMusic164 ? row.brightAlpha : 1.0
            let crossfadeOpacity: Double? = if configuration.animationStyle == .appleMusic164,
                                               (configuration.appleMusicAnimation ?? .init()).usesNative273Word,
                                               let mix = nativeMaskSample?.crossfadeAlpha {
                background + (foreground - background) * mix
            } else { nil }
            let opacity = crossfadeOpacity ?? (words.isEmpty ? (row.retirement != nil ? row.brightAlpha
                : (row.active || row.visualFocus == .holding ? activeOpacity : row.darkAlpha)) : row.darkAlpha)
            pieces.append(.init(rect: bounds, transform: .identity, rtl: false, edge: bounds.width,
                                feather: 0, dark: uniform ?? opacity, bright: uniform ?? opacity))
        } else {
            for entry in words where !entry.layer.isHidden && !composedPieces.contains(ObjectIdentifier(entry.layer)) {
                let (edge, feather) = fillWindow(range: entry.fragment.range, rect: entry.fragment.rect,
                    maskIndex: entry.maskIndex, advance: entry.advance, row: row, configuration: configuration)
                let fill = runFill(range: entry.fragment.range, row: row, configuration: configuration)
                if let fill {
                    pieces.append(.init(rect: entry.fragment.rect, transform: entry.layer.affineTransform(),
                        rtl: entry.fragment.rtl, edge: entry.fragment.rect.width, feather: 0,
                        dark: fill.base, bright: fill.base, receivesHighlight: false))
                }
                let back = fill == nil ? background : 0
                let front = fill?.overlay ?? foreground
                let paint = sourcePaint(range: entry.fragment.range, front: front, back: back,
                                        brightness: gain, forced: fill != nil)
                pieces.append(.init(rect: entry.fragment.rect, transform: entry.layer.affineTransform(),
                                    rtl: entry.fragment.rtl, edge: edge, feather: feather,
                                    dark: back, bright: front,
                                    sourcePaint: paint))
            }
            for entry in characters where !composedPieces.contains(ObjectIdentifier(entry.layer)) {
                let (edge, feather) = fillWindow(range: entry.fragment.range, rect: entry.fragment.rect,
                    maskIndex: entry.maskIndex, advance: entry.advance, row: row, configuration: configuration)
                let fill = runFill(range: entry.fragment.range, row: row, configuration: configuration)
                if let fill {
                    pieces.append(.init(rect: entry.fragment.rect, transform: entry.layer.affineTransform(),
                        rtl: entry.fragment.rtl, edge: entry.fragment.rect.width, feather: 0,
                        dark: fill.base, bright: fill.base, receivesHighlight: false))
                }
                let back = fill == nil ? background : 0
                let front = fill?.overlay ?? foreground
                let paint = sourcePaint(range: entry.fragment.range, front: front, back: back,
                                        brightness: gain, forced: fill != nil)
                pieces.append(.init(rect: entry.fragment.rect, transform: entry.layer.affineTransform(),
                                    rtl: entry.fragment.rtl, edge: edge, feather: feather,
                                    dark: back, bright: front,
                                    glowRadius: entry.layer.shadowRadius, glowOpacity: Double(entry.layer.shadowOpacity),
                                    sourcePaint: paint))
            }
        }
        guard !pieces.isEmpty || !emphasisPaints.isEmpty else { hdrRow.layer.isHidden = true; return true }
        // Disable the original pixels only after a replacement frame is submitted.
        // Failure always returns to the original SDR layers; it never leaves stale HDR.
        if hdrRow.draw(pieces: pieces, emphasis: emphasisPaints, gain: gain, sharpWeight: sharpWeight) {
            base.opacity = 0
            words.forEach { $0.layer.opacity = 0 }
            characters.forEach { $0.layer.opacity = 0 }
            emphasisWords.forEach { $0.presentation?.layer.isHidden = true }
            nativeAccentWords.forEach { $0.presentation?.layer.isHidden = true }
            runFillBases.values.forEach { $0.opacity = 0 }
            runFillGroup?.opacity = 0
            return true
        }
        return false
    }
}

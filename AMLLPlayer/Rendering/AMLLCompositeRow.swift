import CoreImage
import CryptoKit
import SwiftUI
import UIKit

/// The original line and the generated TTML cue are separate native rows.
/// Only their geometry is grouped for AMLL's focus/scroll layout.
@MainActor
final class AMLLCompositeRow: UIView, UIGestureRecognizerDelegate {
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

    func setPressFeedbackEnabled(_ enabled: Bool) {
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
            layer.sublayerTransform = CATransform3DMakeScale(0.95, 0.95, 1)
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
                               configuration: configuration, motionEnabled: motionEnabled, lyricTime: lyricTime, runStore: runStore, runKey: "main:\(row.lineIndex)",
                               wordHighlight: wordHighlight)
        alignedRomanization?.update(row: row, lyricTime: lyricTime, configuration: configuration, wordHighlight: wordHighlight)
        guard let cue = romanizationCue, let romanization else { return }
        let animatedStyle = configuration.animationStyle == .appleMusic164 || independentlyTimedRomanization
        let timing = animatedStyle && cue.precision == .word ? pronunciationTiming : nil
        let animated = timing != nil
        let time = animated ? runStore.draftTime ?? lyricTime : lyricTime
        let start = timing?.lowerBound ?? cue.start
        let end = timing?.upperBound ?? cue.end
        var independent = row
        var clock = AMLLWordAnimationClock()
        if !animated || (time >= start && time < end) {
            clock.enable(at: time - cue.start)
        } else if time >= end {
            clock.enable(at: end - cue.start)
            clock.disable()
            let matchingRelease = abs(end - bodyEnd) < 0.001 && !row.wordClock.enabled
            clock.advance(matchingRelease ? max(time - end, row.wordClock.reverseElapsed) : time - end,
                          playing: false)
        }
        independent.wordClock = clock
        // Pronunciation can still be singing after the body has left.
        independent.blossomWordExit = nil
        independent.fillComplete = cue.precision == .word && time >= end
        independent.hdrHold = animated && independent.fillComplete && row.hdrHold
        independent.active = time >= start && time < end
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
                                   lyricTime: time, runStore: runStore, runKey: "roman:\(row.lineIndex)",
                                   runRole: animated ? .pronunciation(bodyEnd: bodyEnd) : .independent,
                                   wordHighlight: wordHighlight)
    }

}

@MainActor
private final class AMLLNativeRow: UIView {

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
    private var emphasisWords: [EmphasisWord] = []
    private var emphasisPaints: [LyricsBlossomEmphasisPaint] = []
    private var composedPieces: Set<ObjectIdentifier> = []
    private var emphasisClock: LyricsBlossomEmphasisClock?
    private var emphasisEntry = false
    private var emphasisEpoch: Int?
    private var rubyPieces: [RubyPiece] = []
    private let maskWords: [AMLLWordMask.Word]
    private let blossomLayout: LyricsBlossomRunLayout
    private let maxWordFloatEnd: Double
    private var maxEmphasisEnd = 0.0
    private var blossomSample: LyricsBlossomRunLayout.Sample?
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
        maxEmphasisEnd = emphasisWords.reduce(latestFloatEnd + 3) { end, word in
            max(end, word.unit.start - line.start + max(word.unit.model.windowEnd, word.unit.model.secondaryStart + 4))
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
                       runStore: LyricsBlossomRunStore, runKey: String, runRole: LyricsBlossomRunStore.Role = .body, wordHighlight: Bool = true)
    {
        var configuration = originalConfiguration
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
        let runSample: LyricsBlossomRunLayout.Sample? = wordHighlight && configuration.animationStyle == .appleMusic164
            && (configuration.appleMusicAnimation ?? .init()).word != 2 && hasTimedFirstWord
            ? runStore.sample(key: runKey, row: row.lineIndex, layout: blossomLayout, role: runRole) : nil
        let nextSample: LyricsBlossomRunLayout.Sample?
        if configuration.animationStyle == .appleMusic164, configuration.tabletTypography == nil {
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
        if resetHistory {
            for word in emphasisWords { word.reset() }
        }
        emphasisEpoch = runStore.emphasisEpoch
        let nextClock = configuration.animationStyle == .appleMusic164 && motionEnabled && wordHighlight && hasTimedFirstWord
            ? runStore.emphasisClock : nil
        let family = (configuration.appleMusicAnimation ?? .init()).selectionFamily
        let previousTime = emphasisClock?.localTime(start: line.start, family: family)
        let nextTime = nextClock?.localTime(start: line.start, family: family)
        let clockChanged = emphasisClock != nextClock
        let hasActiveEmphasis = emphasisWords.contains { $0.motion?.isSoftRewinding == true || $0.motion?.isCancelling == true }
        let emphasisChanged = entered || hasActiveEmphasis || (isDragging && clockChanged)
            || (row.blossomWordExit == nil && clockChanged
                && (nextTime ?? -.infinity) >= -0.1 && (previousTime ?? -.infinity) <= maxEmphasisEnd)
        emphasisClock = nextClock
        emphasisEntry = entered
        let runChanged = !flat && nextSample != blossomSample
        blossomSample = nextSample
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
              flatDeparture: flat, wordHighlight: wordHighlight, isDragging: isDragging)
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
    private func fillWindow(range: NSRange, width: Double, maskIndex: Int, advance: Double,
                            row: AMLLFrameState.Row, configuration: LyricsRenderConfiguration) -> (edge: Double, feather: Double) {
        if configuration.animationStyle == .appleMusic164, let blossomSample,
           let edge = blossomLayout.edge(for: range, sample: blossomSample) {
            return (edge, blossomSample.feather)
        }
        let feather = textLayout.font.lineHeight * configuration.resolvedWordGradientWidthInEms
        let edge = row.fillComplete ? width + feather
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
            let width = anchor.fragment.rect.width
            let fill = runFill(range: range, row: row, configuration: configuration, cutsOverlay: cutsOverlay)
            let (edge, feather) = fillWindow(range: range, width: width, maskIndex: anchor.maskIndex,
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

    func apply(row: AMLLFrameState.Row, configuration: LyricsRenderConfiguration, motionEnabled: Bool,
               flatDeparture: Bool = false, wordHighlight: Bool = true, isDragging: Bool = false) {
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
        let lineBrightness = row.retirement != nil ? bright
            : (row.active || row.visualFocus == .holding ? (blossom == nil ? 1.0 : bright) : dark)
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
                if let blossom {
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
                if let blossom {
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
            let (edge, feather) = fillWindow(range: entry.fragment.range, width: entry.fragment.rect.width,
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
            if let blossom {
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
            let (edge, feather) = fillWindow(range: entry.fragment.range, width: entry.fragment.rect.width,
                maskIndex: entry.maskIndex, advance: entry.advance, row: row, configuration: configuration)
            let width = max(1, entry.fragment.rect.width)
            applyMask(entry.mask, range: entry.fragment.range, width: width, rtl: entry.fragment.rtl,
                      edge: edge, feather: feather, front: fill?.overlay ?? bright, back: fill == nil ? dark : 0,
                      forced: fill != nil)
            entry.layer.opacity = fill == nil ? sharpWeight : 1
        }
        if let blossom, motionEnabled, configuration.emphasizeWords {
            presentEmphasis(row: row, options: blossom, configuration: configuration, bright: bright, dark: dark,
                            sharpWeight: sharpWeight, cutsOverlay: flatDeparture, isDragging: isDragging)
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
            let opacity = words.isEmpty ? (row.retirement != nil ? row.brightAlpha
                : (row.active || row.visualFocus == .holding ? activeOpacity : row.darkAlpha)) : row.darkAlpha
            pieces.append(.init(rect: bounds, transform: .identity, rtl: false, edge: bounds.width,
                                feather: 0, dark: uniform ?? opacity, bright: uniform ?? opacity))
        } else {
            for entry in words where !entry.layer.isHidden && !composedPieces.contains(ObjectIdentifier(entry.layer)) {
                let (edge, feather) = fillWindow(range: entry.fragment.range, width: entry.fragment.rect.width,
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
                let (edge, feather) = fillWindow(range: entry.fragment.range, width: entry.fragment.rect.width,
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
            runFillBases.values.forEach { $0.opacity = 0 }
            runFillGroup?.opacity = 0
            return true
        }
        return false
    }
}

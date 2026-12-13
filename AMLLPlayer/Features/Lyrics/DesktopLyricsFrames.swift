import os
import AVFoundation
import CoreImage
import UIKit

/// Produces opaque video samples directly from the native lyric canvas. It
/// owns no player and never captures the foreground window or its controls.
@MainActor
final class DesktopLyricsFrames {
    #if DEBUG
    private(set) var submittedSamples = 0
    private let trace = OSSignposter(subsystem: "AMLLPlayer", category: "DesktopLyrics")
    #endif
    let layer = AVSampleBufferDisplayLayer()
    let aspect: DesktopLyricsSettings.Aspect
    private let canvas = AMLLNativeCanvas()
    private let background: DesktopLyricsBackground
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var pool: CVPixelBufferPool?
    private let bufferLimit = [kCVPixelBufferPoolAllocationThresholdKey: 4] as CFDictionary
    private var format: CMVideoFormatDescription?
    private(set) var pixelSize: CGSize
    private var pendingResize: (size: CGSize, changedAt: Double)?
    var hasSubmittedFrame: Bool { submitted != nil }
    private var lastFrameTime: Double?
    private var submitted: FrameKey?
    private var displayedTrack: String?
    private var singleLineTimeline: DesktopLyricsSingleLineTimeline?
    private var singleLineRevision: Int?
    private var singleLineSelection = DesktopLyricsSingleLineSelection()
    private var singleLineTransition = DesktopLyricsSingleLineTransition()
    private var outgoingLine: UIImage?
    private var outgoingHeight: CGFloat = 0
    private var adaptiveHeight = DesktopLyricsAdaptiveHeight()
    private var requestedSize: CGSize
    private var needsResubmission = false
    private var configuredCanvas: CanvasSettings?
    private lazy var transitionBlurContext = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    private(set) var isAnimating = false
    private(set) var needsPlaybackFrames = false

    private enum Content {
        case metadata
        case scrolling
        case singleLine(DesktopLyricsSingleLineTransition.Layer, height: CGFloat)

        var height: CGFloat {
            switch self {
            case .metadata: 52
            case .scrolling: 0
            case let .singleLine(_, height): height
            }
        }
    }

    private struct CanvasSettings: Equatable {
        var revision: Int?
        var offset: Double
        var configuration: LyricsRenderConfiguration
        var settings: DesktopLyricsSettings
        var reduceMotion: Bool
        var reduceTransparency: Bool
    }

    private struct FrameKey: Equatable {
        var item: PlaybackItem
        var canvas: CanvasSettings
        var seekRevision: Int
        var pendingSeek: UUID?
        var confirmedSeek: UUID?
        var position: Double
        var playing: Bool
        var additive: Bool
        var backgroundRevision: Int
    }

    init(aspect: DesktopLyricsSettings.Aspect) {
        self.aspect = aspect
        background = DesktopLyricsBackground(size: CGSize(width: aspect.canvasSize.width,
                                                           height: DesktopLyricsAdaptiveHeight.maximum))
        let size = aspect.outputSize(for: .zero)
        requestedSize = size
        pixelSize = size
        layer.videoGravity = .resizeAspect
        canvas.drivesFramesExternally = true
        canvas.clipsToBounds = false
        createPool()
    }

    func resize(_ dimensions: CMVideoDimensions, at now: Double = ProcessInfo.processInfo.systemUptime) {
        guard dimensions.width > 0, dimensions.height > 0 else { return }
        let ratio = pixelSize.width / pixelSize.height
        let width = min(CGFloat(dimensions.width), CGFloat(dimensions.height) * ratio)
        let tiers = aspect.pixelSizes
        let size = tiers.first { $0.width >= width } ?? tiers.last!
        if size == requestedSize {
            pendingResize = nil
        } else if pendingResize?.size != size {
            pendingResize = (size, now)
        }
    }

    func applyPendingResize(at now: Double) {
        guard let request = pendingResize, now - request.changedAt >= 0.15 else { return }
        pendingResize = nil
        requestedSize = request.size
        if submitted?.canvas.settings.fitsSingleLine == true {
            updatePool(height: adaptiveHeight.height)
        } else {
            createPool(size: request.size)
        }
    }

    private func createPool(size: CGSize? = nil) {
        let target = size ?? pixelSize
        let attrs: [CFString: Any] = [
            kCVPixelBufferWidthKey: Int(target.width),
            kCVPixelBufferHeightKey: Int(target.height),
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var newPool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &newPool) == kCVReturnSuccess,
              let newPool else { return }
        pool = newPool
        pixelSize = target
        format = nil
        needsResubmission = true
    }

    private func updatePool(height: CGFloat) {
        let size = CGSize(width: requestedSize.width, height: (requestedSize.width * height / aspect.canvasSize.width).rounded())
        if size != pixelSize { createPool(size: size) }
    }

    func render(model: AppModel, frame: LyricsPlaybackFrame, animates: Bool) {
        render(frame: frame, lyrics: model.lyrics.document, revision: model.lyrics.documentRevision,
               offset: model.lyrics.effectiveOffset, configuration: model.renderPreferences.configuration,
               settings: model.desktopLyricsPreferences.settings, animates: animates)
    }

    func render(frame: LyricsPlaybackFrame, lyrics: LyricsDocument?, revision: Int, offset: Double,
                configuration source: LyricsRenderConfiguration, settings: DesktopLyricsSettings, animates: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        #if DEBUG
        let interval = trace.beginInterval("PiP render attempt")
        defer { trace.endInterval("PiP render attempt", interval) }
        #endif
        applyPendingResize(at: now)
        guard let item = frame.snapshot?.item else {
            if submitted != nil {
                layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
                submitted = nil
            }
            configuredCanvas = nil
            outgoingLine = nil
            isAnimating = false
            needsPlaybackFrames = false
            return
        }

        let document = lyrics.flatMap { !$0.isInstrumental && !$0.lines.isEmpty ? $0 : nil }
        let duration = frame.snapshot?.duration ?? 0
        let advancing = frame.playing && (duration <= 0 || frame.position < duration)
        needsPlaybackFrames = advancing && document != nil
        background.update(artworkURL: item.artworkURL)

        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let additive = settings.blendsAdditively(reduceTransparency: reduceTransparency)
        var presentation = settings
        // Blend changes redraw the output without rebasing the native lyrics.
        presentation.plusLighter = true
        presentation.mode = aspect == .singleLine ? .singleLine : .scrolling
        if aspect != .singleLine {
            presentation.aspect = aspect
            presentation.fitsContent = false
        }
        let appearance = CanvasSettings(revision: document == nil ? nil : revision, offset: offset, configuration: source, settings: presentation,
                                        reduceMotion: UIAccessibility.isReduceMotionEnabled,
                                        reduceTransparency: reduceTransparency)
        let position = animates ? frame.position : (frame.position * 2).rounded(.down) / 2
        let key = FrameKey(item: item, canvas: appearance, seekRevision: frame.seekRevision,
                           pendingSeek: frame.pending?.id, confirmedSeek: frame.confirmation?.requestID,
                           position: document == nil ? 0 : position, playing: needsPlaybackFrames,
                           additive: additive, backgroundRevision: background.revision)
        let renderer = layer.sampleBufferRenderer
        if renderer.requiresFlushToResumeDecoding || renderer.status == .failed {
            renderer.flush()
            submitted = nil
        }
        let remeasure = presentation.fitsSingleLine
            && configuredCanvas?.settings.fontSize != presentation.fontSize
        // The video layer can briefly stop accepting samples while its format
        // changes. A newer font size must still supersede the pending geometry.
        guard remeasure || needsResubmission || submitted != key || (animates && isAnimating),
              renderer.isReadyForMoreMediaData || remeasure else { return }

        let changedTrack = displayedTrack != item.uri
        if changedTrack {
            displayedTrack = item.uri
            configuredCanvas = nil
            singleLineRevision = nil
            lastFrameTime = nil
        }
        let delta = lastFrameTime.map { min(0.1, max(0, now - $0)) } ?? 0
        let content = prepareContent(document: document, frame: frame, key: key, delta: delta, now: now, animates: animates)
        lastFrameTime = now
        let previousSettings = submitted?.canvas.settings
        let resizeImmediately = changedTrack || previousSettings?.fitsSingleLine != true || remeasure
            || previousSettings?.fontSize != presentation.fontSize
        let height = presentation.fitsSingleLine
            ? adaptiveHeight.update(contentHeight: content.height, at: now, reset: resizeImmediately)
            : aspect.canvasSize.height
        isAnimating = isAnimating || (presentation.fitsSingleLine && adaptiveHeight.isSettling)
        updatePool(height: height)

        var output: CVPixelBuffer?
        guard renderer.isReadyForMoreMediaData, let pool,
              CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool, bufferLimit, &output) == kCVReturnSuccess,
              let output, draw(output, content: content, height: height, key: key) else { return }
        if let sample = sample(for: output, at: now) {
            renderer.enqueue(sample)
            #if DEBUG
            submittedSamples += 1
            trace.emitEvent("PiP sample")
            #endif
            submitted = key
            needsResubmission = false
        }
    }

    private func prepareContent(document: LyricsDocument?, frame: LyricsPlaybackFrame, key: FrameKey,
                                delta: Double, now: Double, animates: Bool) -> Content {
        guard let document else {
            configuredCanvas = nil
            outgoingLine = nil
            singleLineTimeline = nil
            singleLineRevision = nil
            isAnimating = false
            return .metadata
        }
        let appearance = key.canvas
        let layoutHeight = appearance.settings.fitsSingleLine ? DesktopLyricsAdaptiveHeight.maximum : aspect.canvasSize.height
        let layoutBounds = CGRect(x: 0, y: 0, width: aspect.canvasSize.width, height: layoutHeight)
        if canvas.frame != layoutBounds { canvas.frame = layoutBounds }
        canvas.exportRasterScale = requestedSize.width / layoutBounds.width
        if configuredCanvas != appearance || submitted?.item.artworkURL != key.item.artworkURL {
            let configuration = appearance.settings.rendererConfiguration(appearance.configuration)
            let input = AMLLPlayerInput(position: frame.position, offset: appearance.offset, playing: frame.playing,
                                        seekRevision: frame.seekRevision, seekPosition: frame.legacySeekPosition,
                                        document: document, playbackSnapshot: frame.snapshot,
                                        artworkURL: key.item.artworkURL, configuration: configuration, event: .snapshot)
            canvas.configure(document: document, documentVersion: appearance.revision, configuration: configuration,
                             input: input, active: true, reduceMotion: appearance.reduceMotion,
                             reduceTransparency: appearance.reduceTransparency, canSeek: false,
                             desktopSettings: appearance.settings)
            configuredCanvas = appearance
        }
        if appearance.settings.mode == .scrolling {
            isAnimating = canvas.advanceExportFrame(sample: frame, delta: delta)
            return .scrolling
        }

        if singleLineRevision != appearance.revision {
            singleLineTimeline = DesktopLyricsSingleLineTimeline(document: document)
            singleLineRevision = appearance.revision
        }
        let immediate = !animates || singleLineNeedsRebase(to: key)
        var layer = DesktopLyricsSingleLineTransition.Layer.empty
        let moving = canvas.advanceExportFrame(sample: frame, delta: delta) { [self] state, handoff, reanchored in
            let reset = immediate || reanchored
            let selection = singleLineSelection.update(timeline: singleLineTimeline, at: state.lyricTime,
                                                       handoff: handoff, interlude: state.interlude != nil, reset: reset,
                                                       tailInMotion: canvas.isExportTailInMotion)
            let presentation = singleLineTransition.frame(target: selection.line?.index, now: now, immediate: reset,
                                                           blurs: !appearance.reduceMotion && !appearance.reduceTransparency,
                                                           earlyDelta: selection.advancesEarly ? delta : 0)
            if let capture = presentation.capture {
                outgoingHeight = canvas.exportSingleLineHeight(capture)
                outgoingLine = canvas.snapshotExportLine(capture)
            }
            layer = presentation.layer
            return selection.line
        }
        isAnimating = moving || singleLineTransition.isAnimating || singleLineSelection.needsNextFrame
        switch layer {
        case .empty:
            outgoingLine = nil
            return .singleLine(.empty, height: 0)
        case let .live(index, _):
            outgoingLine = nil
            return .singleLine(layer, height: canvas.exportSingleLineHeight(index))
        case .outgoing:
            return .singleLine(layer, height: outgoingHeight)
        }
    }

    private func draw(_ buffer: CVPixelBuffer, content: Content, height: CGFloat, key: FrameKey) -> Bool {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let address = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(data: address, width: CVPixelBufferGetWidth(buffer),
                                      height: CVPixelBufferGetHeight(buffer),
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return false }
        let width = aspect.canvasSize.width
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let scale = pixelSize.width / width
        context.translateBy(x: 0, y: pixelSize.height)
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        let backgroundHeight = DesktopLyricsAdaptiveHeight.maximum
        background.draw(in: CGRect(x: 0, y: (height - backgroundHeight) / 2, width: width, height: backgroundHeight))
        let additive = key.additive
        switch content {
        case .metadata:
            drawMetadata(key.item, bounds: bounds)
        case .scrolling:
            canvas.drawExportScrolling(in: context, additive: additive)
        case let .singleLine(presentation, _):
            context.clip(to: bounds)
            context.translateBy(x: 0, y: (height - canvas.bounds.height) / 2)
            switch presentation {
            case .empty:
                canvas.drawExportInterlude(in: context)
            case let .live(index, alpha):
                canvas.drawExportLine(index, in: context, opacity: alpha, additive: additive)
            case let .outgoing(alpha, blur):
                drawOutgoingLine(in: canvas.bounds, alpha: alpha, blur: blur, additive: additive)
            }
        }
        return true
    }

    private func singleLineNeedsRebase(to frame: FrameKey) -> Bool {
        guard let previous = submitted else { return true }
        return frame.item.uri != previous.item.uri || frame.canvas != previous.canvas
            || frame.position < previous.position - 0.5
            || (frame.pendingSeek == nil && (frame.seekRevision != previous.seekRevision
                    || frame.confirmedSeek != previous.confirmedSeek || previous.pendingSeek != nil))
    }

    private func drawOutgoingLine(in bounds: CGRect, alpha: Double, blur: Double, additive: Bool) {
        guard alpha > 0, let outgoingLine else { return }
        let bitmap: UIImage
        if blur > 0, let pixels = outgoingLine.cgImage {
            // Keep the sharp snapshot at the output resolution. The soft
            // exit layer needs fewer pixels, and the blur radius stays in points.
            let scale = min(2, outgoingLine.scale)
            let ratio = scale / outgoingLine.scale
            let input = CIImage(cgImage: pixels).transformed(by: .init(scaleX: ratio, y: ratio))
            let softened = input.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blur * scale])
            bitmap = transitionBlurContext.createCGImage(softened, from: input.extent)
                .map { UIImage(cgImage: $0, scale: scale, orientation: .up) } ?? outgoingLine
        } else {
            bitmap = outgoingLine
        }
        bitmap.draw(in: bounds, blendMode: additive ? .plusLighter : .normal, alpha: alpha)
    }

    private func drawMetadata(_ item: PlaybackItem, bounds: CGRect) {
        let rect = CGRect(x: 18, y: bounds.midY - 26, width: 52, height: 52)
        if let image = background.artwork {
            let clip = UIBezierPath(roundedRect: rect, cornerRadius: 8)
            let context = UIGraphicsGetCurrentContext()
            context?.saveGState()
            clip.addClip()
            image.draw(in: DesktopLyricsBackground.aspectFill(image.size, in: rect))
            context?.restoreGState()
        } else {
            UIImage(systemName: "music.note", withConfiguration: UIImage.SymbolConfiguration(pointSize: 23))?
                .withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: rect.insetBy(dx: 12, dy: 12))
        }

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let x = rect.maxX + 13
        let width = bounds.width - x - 18
        (item.title as NSString).draw(in: CGRect(x: x, y: bounds.midY - 22, width: width, height: 25),
            withAttributes: [.font: UIFont.systemFont(ofSize: 19, weight: .semibold),
                             .foregroundColor: UIColor.white, .paragraphStyle: style])
        (item.artistLine as NSString).draw(in: CGRect(x: x, y: bounds.midY + 5, width: width, height: 22),
            withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.white.withAlphaComponent(0.78),
                             .paragraphStyle: style])
    }

    private func sample(for buffer: CVPixelBuffer, at now: Double) -> CMSampleBuffer? {
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
        if format == nil {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                                                         formatDescriptionOut: &format)
        }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 60),
                                       presentationTimeStamp: CMTime(seconds: now, preferredTimescale: 60_000),
                                       decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer,
                       formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample, let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
              let entry = CFArrayGetValueAtIndex(attachments, 0) else { return nil }
        let flags = Unmanaged<CFMutableDictionary>.fromOpaque(entry).takeUnretainedValue()
        CFDictionarySetValue(flags, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                             Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        return sample
    }
}

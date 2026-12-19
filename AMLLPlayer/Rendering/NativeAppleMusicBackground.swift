import CoreImage
import ImageIO
import MetalKit
import SwiftUI

private struct NativeAppleArtworkPixels: Sendable {
    let rgba: [UInt8]
    let uploadImage: CGImage
    let fallback: CGImage

    init?(_ data: Data) {
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 256
              ] as CFDictionary),
              let ctx = CGContext(
                  data: nil,
                  width: 128,
                  height: 128,
                  bitsPerComponent: 8,
                  bytesPerRow: 512,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let bytes = ctx.data else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 128, height: 128))
        rgba = Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: 128 * 512))
        guard let small = ctx.makeImage() else { return nil }

        // Phase 2 conditional CoreGraphics preparation prior to MTKTextureLoader(SRGB: false).
        let needsRedraw = image.colorSpace?.model == .monochrome
            || image.alphaInfo == .noneSkipFirst
            || image.alphaInfo == .premultipliedFirst
        if needsRedraw {
            let w = min(image.width, 256)
            let h = min(image.height, 256)
            if let prep = CGContext(
                data: nil,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) {
                prep.interpolationQuality = .high
                prep.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                uploadImage = prep.makeImage() ?? image
            } else {
                uploadImage = image
            }
        } else {
            uploadImage = image
        }

        let input = CIImage(cgImage: small)
        let blurred = input.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 12])
        fallback = Self.context.createCGImage(blurred, from: input.extent) ?? small
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])
}

struct NativeAppleMusicBackground: UIViewRepresentable {
    let url: URL?
    let active: Bool
    let settings: NativeAppleMusicBackgroundConfiguration
    let lyrics: Bool
    let playing: Bool
    let netEase: Bool
    var suppressBlur = false
    var allowsForegroundBlending = false
    var preferredFramesPerSecond: Int? = nil

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func makeCoordinator() -> Driver { Driver() }

    func makeUIView(context: Context) -> AMLLFlowingBackgroundSurface {
        let driver = context.coordinator
        let surface = AMLLFlowingBackgroundSurface(device: driver.renderer?.device)
        // Unlock Display P3 output exclusively for Native Apple Music Backdrop.
        (surface.metal.layer as? CAMetalLayer)?.colorspace = nil
        configureComposition(surface)
        surface.metal.preferredFramesPerSecond = preferredFramesPerSecond ?? 60
        driver.surface = surface
        surface.metal.delegate = driver
        surface.metal.isHidden = true
        return surface
    }

    func updateUIView(_ surface: AMLLFlowingBackgroundSurface, context: Context) {
        configureComposition(surface)
        let targetFPS = preferredFramesPerSecond ?? 60
        if surface.metal.preferredFramesPerSecond != targetFPS {
            surface.metal.preferredFramesPerSecond = targetFPS
        }
        context.coordinator.update(self, reduced: reduced, opaque: opaque)
    }

    private func configureComposition(_ surface: AMLLFlowingBackgroundSurface) {
        let blend = allowsForegroundBlending && !opaque
        for view in [surface as UIView, surface.metal as UIView] {
            guard view.isOpaque != !blend || view.layer.isOpaque != !blend || (blend && view.backgroundColor != .clear) else {
                continue
            }
            view.isOpaque = !blend
            view.layer.isOpaque = !blend
            view.backgroundColor = blend ? .clear : UIColor(white: 0.08, alpha: 1)
        }
    }

    static func dismantleUIView(_ view: AMLLFlowingBackgroundSurface, coordinator: Driver) {
        coordinator.stop()
        view.metal.delegate = nil
    }

    @MainActor
    final class Driver: NSObject, MTKViewDelegate {
        let renderer = NativeAppleBackdropRenderer()
        weak var surface: AMLLFlowingBackgroundSurface?
        private var loading: Task<Void, Never>?
        private var current: URL?
        private var failedURL: URL?
        private var last: Double?
        private var settings = NativeAppleMusicBackgroundConfiguration()
        private var reduced = false
        private var playing = false
        private var lyrics = true
        private var netEase = false
        private var suppressBlur = false
        private var fallbackImage: CGImage?

        func update(_ input: NativeAppleMusicBackground, reduced: Bool, opaque: Bool) {
            self.reduced = reduced
            playing = input.playing
            lyrics = input.lyrics
            netEase = input.netEase
            suppressBlur = input.suppressBlur
            settings = input.settings

            guard input.active, let url = input.url else {
                stop()
                if input.url == nil {
                    current = nil
                    fallbackImage = nil
                    surface?.fallback.image = nil
                    surface?.metal.isHidden = true
                    renderer?.clear()
                }
                return
            }

            guard url != failedURL else { return }
            failedURL = nil

            let running = renderer?.failed == false && !opaque
            ArtworkAudio.shared.listen(self, enabled: running && netEase && settings.audioReactive && !reduced)
            surface?.metal.isPaused = !running
            surface?.metal.isHidden = !running || surface?.fallback.image == nil
            surface?.fallback.isHidden = running
            if !running {
                last = nil
                if let fallbackImage {
                    surface?.fallback.image = UIImage(cgImage: fallbackImage)
                }
            }

            guard current != url else { return }
            loading?.cancel()
            current = url
            loading = Task { [weak self] in
                do {
                    let data = try await ArtworkImageData.load(url)
                    try Task.checkCancellation()
                    let result = await Task.detached(priority: .utility) { NativeAppleArtworkPixels(data) }.value
                    guard let result else { throw URLError(.cannotDecodeContentData) }
                    guard let self, !Task.isCancelled, current == url else { return }
                    fallbackImage = result.fallback
                    surface?.fallback.image = UIImage(cgImage: result.fallback)
                    if let renderer,
                       let texture = try? MTKTextureLoader(device: renderer.device).newTexture(
                           cgImage: result.uploadImage,
                           options: [.SRGB: false]
                       ) {
                        renderer.install(texture: texture)
                    } else {
                        renderer?.install(result.rgba)
                    }
                    renderer?.frame.resetAudio()
                    if let surface {
                        surface.metal.isHidden = surface.metal.isPaused
                        surface.fallback.isHidden = !surface.metal.isPaused
                    }
                    loading = nil
                } catch {
                    guard let self, !Task.isCancelled, current == url else { return }
                    loading = nil
                    current = nil
                    failedURL = url
                    renderer?.clear()
                    surface?.metal.isHidden = true
                    surface?.metal.isPaused = true
                    fallbackImage = nil
                    surface?.fallback.image = nil
                    ArtworkAudio.shared.listen(self, enabled: false)
                }
            }
        }

        func stop() {
            failedURL = nil
            ArtworkAudio.shared.listen(self, enabled: false)
            surface?.metal.isPaused = true
            if loading != nil { current = nil }
            loading?.cancel()
            loading = nil
            last = nil
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let renderer, !renderer.failed else {
                stop()
                if let fallbackImage {
                    surface?.fallback.image = UIImage(cgImage: fallbackImage)
                }
                view.isHidden = true
                surface?.fallback.isHidden = false
                return
            }

            let now = CACurrentMediaTime()
            let dtSeconds = last.map { now - $0 } ?? (1.0 / 60.0)
            last = now
            let displayScale = Double(view.contentScaleFactor > 0 ? view.contentScaleFactor : 3.0)
            let live = playing && settings.audioReactive && !reduced
            let reports = (netEase && live) ? ArtworkAudio.shared.sampleReports(at: now) : nil

            renderer.frame.advance(
                dtSeconds: dtSeconds,
                size: view.bounds.size,
                displayScale: displayScale,
                behindLyrics: lyrics,
                playing: playing,
                reducedMotion: reduced,
                audioReactive: settings.audioReactive,
                bands: nil,
                reports: reports
            )
            renderer.draw(view, suppressBlur: suppressBlur)
        }
    }
}

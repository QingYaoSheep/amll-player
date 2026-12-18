import SwiftUI
import MetalKit
import CoreImage
import ImageIO

struct ArtworkPixels: Sendable {
    let rgba: [UInt8]
    let black: Float
    let fallback: CGImage

    init?(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 256
              ] as CFDictionary),
              let ctx = CGContext(data: nil,width: 128,height: 128,bitsPerComponent: 8,bytesPerRow: 512,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = ctx.data else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image,in: CGRect(x: 0,y: 0,width: 128,height: 128))
        rgba = Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self),count: 128*512))
        var mean = 0.0, square = 0.0, bright = 0.0, white = 0.0, dark = 0.0, chroma = 0.0
        for i in stride(from: 0,to: rgba.count,by: 4) {
            let r = Double(rgba[i])/255, g = Double(rgba[i+1])/255, b = Double(rgba[i+2])/255
            let y = 0.2126*r + 0.7152*g + 0.0722*b, c = max(r,g,b)-min(r,g,b)
            mean += y
            square += y*y
            chroma += c
            if y > 0.6 { bright += 1 }
            if y > 0.5 && c < 0.12 { white += 1 }
            if y < 0.15 { dark += 1 }
        }
        let n = 16384.0
        mean /= n
        let strong = chroma/n > 0.55 || (bright/n > 0.5 && mean > 0.5 && white/n < 0.3 && chroma/n > 0.15)
            || mean > 0.55 || bright/n > 0.60 || (dark/n > 0.3 && bright/n > 0.2 && square/n-mean*mean > 0.09)
        black = strong ? 0.50 : 0.35
        guard let small = ctx.makeImage() else { return nil }
        let input = CIImage(cgImage: small)
        let blurred = input.clampedToExtent().applyingFilter("CIGaussianBlur",parameters: [kCIInputRadiusKey: 12])
        fallback = Self.context.createCGImage(blurred,from: input.extent) ?? small
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])
}

struct AppleMusicBackground: UIViewRepresentable {
    let url: URL?
    let active: Bool
    let settings: AppleMusicBackgroundConfiguration
    let lyrics: Bool
    let playing: Bool
    let netEase: Bool
    var allowsForegroundBlending = false
    var status: ((String) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func makeCoordinator() -> Driver { Driver() }
    func makeUIView(context: Context) -> AMLLFlowingBackgroundSurface {
        let driver = context.coordinator
        let surface = AMLLFlowingBackgroundSurface(device: driver.renderer?.device)
        configureComposition(surface)
        driver.surface = surface
        surface.metal.delegate = driver
        surface.metal.isHidden = true
        return surface
    }
    func updateUIView(_ surface: AMLLFlowingBackgroundSurface, context: Context) {
        configureComposition(surface)
        context.coordinator.update(self, reduced: reduced, opaque: opaque)
    }

    private func configureComposition(_ surface: AMLLFlowingBackgroundSurface) {
        // Match the ordinary Mesh compositing boundary. The shader still writes alpha 1.
        let blend = allowsForegroundBlending && !opaque
        for view in [surface as UIView, surface.metal as UIView] {
            guard view.isOpaque != !blend || view.layer.isOpaque != !blend || (blend && view.backgroundColor != .clear) else { continue }
            view.isOpaque = !blend
            view.layer.isOpaque = !blend
            view.backgroundColor = blend ? .clear : UIColor(white: 0.08, alpha: 1)
        }
    }
    static func dismantleUIView(_ view: AMLLFlowingBackgroundSurface, coordinator: Driver) {
        coordinator.stop()
        view.metal.delegate = nil
    }

    @MainActor final class Driver: NSObject, MTKViewDelegate {
        let renderer = AppleBackgroundRenderer()
        weak var surface: AMLLFlowingBackgroundSurface?
        private var loading: Task<Void,Never>?
        private var current: URL?
        private var last: Double?
        private var settings = AppleMusicBackgroundConfiguration()
        private var reduced = false, playing = false, lyrics = false, netEase = false
        private var report: ((String) -> Void)?
        private var lastStatus = ""
        private var failedURL: URL?
        private var fallbackImage: CGImage?

        private func applyFallbackBrightness() {
            guard let image = fallbackImage else { return }
            let exposure = log2(max(0.000001,settings.brightness))
            let adjusted = CIImage(cgImage: image).applyingFilter("CIExposureAdjust",parameters: ["inputEV": exposure])
            surface?.fallback.image = UIImage(ciImage: adjusted)
        }

        func update(_ input: AppleMusicBackground, reduced: Bool, opaque: Bool) {
            self.reduced = reduced
            playing = input.playing
            lyrics = input.lyrics
            netEase = input.netEase
            report = input.status
            let brightnessChanged = settings.brightness != input.settings.brightness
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
            ArtworkAudio.shared.listen(self,enabled: running && netEase && settings.enabled && !reduced && lyrics && settings.strength > 0)
            surface?.metal.isPaused = !running
            surface?.metal.isHidden = !running || surface?.fallback.image == nil
            surface?.fallback.isHidden = running
            if !running {
                if brightnessChanged || last != nil { applyFallbackBrightness() }
                last = nil
                if lastStatus != "静态背景" {
                    lastStatus = "静态背景"
                    Task { @MainActor [weak self] in self?.report?("静态背景") }
                }
            }
            guard current != url else { return }
            loading?.cancel()
            current = url
            loading = Task { [weak self] in
                do {
                    let data = try await ArtworkImageData.load(url)
                    try Task.checkCancellation()
                    let result = await Task.detached(priority: .utility) { ArtworkPixels(data) }.value
                    guard let result else { throw URLError(.cannotDecodeContentData) }
                    let palette = try await ArtworkPaletteCache.shared.palette(for: result.rgba)
                    guard let self, !Task.isCancelled, current == url else { return }
                    fallbackImage = result.fallback
                    applyFallbackBrightness()
                    renderer?.install(result.rgba, black: result.black, palette: palette)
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
                    ArtworkAudio.shared.listen(self,enabled: false)
                }
            }
        }

        func stop() {
            failedURL = nil
            ArtworkAudio.shared.listen(self,enabled: false)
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
                applyFallbackBrightness()
                view.isHidden = true
                surface?.fallback.isHidden = false
                return
            }
            let now = CACurrentMediaTime()
            let ms = (now-(last ?? now))*1000
            last = now
            let live = playing && lyrics && !reduced && settings.enabled && settings.strength > 0
            let bands = netEase && live ? ArtworkAudio.shared.sample(at: now) : nil
            let status = !live ? "已关闭" : bands != nil ? "音乐律动" : settings.amplitude > 0 ? "柔和呼吸" : "仅流动"
            if lastStatus != status {
                lastStatus = status
                report?(status)
            }
            renderer.frame.advance(ms: ms,size: view.drawableSize,settings: settings,
                                   visible: lyrics,playing: playing,reduced: reduced,bands: bands)
            renderer.draw(view,settings: settings)
        }
    }
}

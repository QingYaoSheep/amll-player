@testable import AMLLPlayer
import XCTest
import MetalKit

final class AppleBackgroundTests: XCTestCase {
    func testRefinementLegacySettingsAndReset() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var original = LyricsRenderConfiguration()
        original.appleBackdrop.brightness = 0.75
        original.appleBackdrop.rotation = 2
        let legacy = try encoder.encode(original)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("\"refined\""))
        var copy = try decoder.decode(LyricsRenderConfiguration.self, from: legacy)
        XCTAssertFalse(copy.appleBackdrop.usesRefinedColors)
        copy.appleBackdrop.usesRefinedColors = true
        let saved = try encoder.encode(copy)
        copy = try decoder.decode(LyricsRenderConfiguration.self, from: saved)
        XCTAssertTrue(copy.appleBackdrop.usesRefinedColors)
        copy.appleBackdrop.usesRefinedColors = false
        XCTAssertEqual(copy.appleBackdrop, original.appleBackdrop)
        copy.appleBackdrop = .init()
        XCTAssertFalse(copy.appleBackdrop.usesRefinedColors)
    }

    func testRefinedTransitionPreservesClocksAndReverses() {
        for hz in [60, 120] {
            var original = AppleBackgroundFrame()
            var tuned = AppleBackgroundFrame()
            var settings = AppleMusicBackgroundConfiguration()
            let size = CGSize(width: 1366, height: 1024)
            func tick(_ frame: inout AppleBackgroundFrame, _ c: AppleMusicBackgroundConfiguration) {
                frame.advance(ms: 1000 / Double(hz), size: size, settings: c, visible: true,
                              playing: true, reduced: false, bands: SIMD3(1, 0.5, 0))
            }
            for i in 0...hz {
                settings.usesRefinedColors = i > 0 && i <= hz / 2
                tick(&original, .init())
                tick(&tuned, settings)
                XCTAssertEqual(tuned.time, original.time)
                XCTAssertEqual(tuned.phase, original.phase)
                XCTAssertEqual(tuned.zoom, original.zoom)
                if i == hz * 15 / 100 { XCTAssertEqual(tuned.refinement, 0.5, accuracy: 1e-6) }
                if i == hz * 30 / 100 { XCTAssertEqual(tuned.refinement, 1) }
            }
            XCTAssertEqual(tuned.refinement, 0)
            XCTAssertEqual(tuned.pulse, SIMD2(1, 0.5))
            settings.usesRefinedColors = true
            for _ in 0..<(hz / 10) { tick(&tuned, settings) }
            let middle = tuned.refinement
            settings.usesRefinedColors = false
            tick(&tuned, settings)
            XCTAssertLessThan(tuned.refinement, middle)
            XCTAssertGreaterThan(tuned.refinement, middle - 0.01)
            tuned.advance(ms: 50, size: size, settings: settings, visible: true,
                          playing: false, reduced: false, bands: nil)
            XCTAssertEqual(tuned.pulse, .zero)
        }
    }

    func testPaletteRetargetsFromVisibleColors() {
        let a = ArtworkPalette(rgba: [255, 0, 0, 255])
        let b = ArtworkPalette(rgba: [0, 255, 0, 255])
        let c = ArtworkPalette(rgba: [0, 0, 255, 255])
        let visible = a.mixed(with: b, fraction: 0.25)
        XCTAssertEqual(visible.primary, SIMD3(0.75, 0.25, 0))
        XCTAssertEqual(visible.mixed(with: c, fraction: 0), visible)
        XCTAssertEqual(visible.mixed(with: c, fraction: 1), c)
    }

    func testPaletteIsDeterministicAndRejectsIsolatedGlints() {
        func cover(_ pixel: [UInt8], _ count: Int = 16384) -> [UInt8] {
            Array(repeating: pixel, count: count).flatMap { $0 }
        }
        for level: UInt8 in [0, 12, 142, 250, 255] {
            let palette = ArtworkPalette(rgba: cover([level, level, level, 255]))
            for color in [palette.primary, palette.secondary, palette.accent, palette.shadow] {
                XCTAssertEqual(color.x, color.y)
                XCTAssertEqual(color.x, color.z)
                XCTAssertEqual(color.x, Float(level)/255, accuracy: 0.001)
            }
        }
        let red = cover([202, 8, 54, 255], 6000)
        let blue = cover([14, 58, 133, 255], 3300)
        let shadow = cover([22, 5, 11, 255], 7080)
        let white = cover([255, 255, 255, 255], 4)
        let first = ArtworkPalette(rgba: red + blue + shadow + white)
        XCTAssertEqual(first, ArtworkPalette(rgba: white + shadow + blue + red))
        XCTAssertGreaterThan(first.primary.x, 0.7)
        XCTAssertGreaterThan(first.secondary.z, 0.45)
        XCTAssertLessThan(first.shadow.x, 0.1)
    }

    func testReferenceFrameAndIndependentClocks() {
        var frame = AppleBackgroundFrame()
        var c = AppleMusicBackgroundConfiguration()
        for _ in 0..<5 {
            frame.advance(ms: 100,size: CGSize(width: 1366,height: 1024),settings: c,
                          visible: true,playing: true,reduced: false,bands: SIMD3(repeating: 1))
        }
        XCTAssertEqual(frame.phase,0.35560371875,accuracy: 1e-8)
        XCTAssertEqual(frame.blur,65.000299994,accuracy: 1e-8)
        XCTAssertEqual(frame.zoom,1.33,accuracy: 1e-8)
        XCTAssertEqual(frame.saturation,2.166,accuracy: 1e-8)
        XCTAssertEqual(frame.contrast,1.076,accuracy: 1e-8)
        let before = frame
        c.rotation = 0
        frame.advance(ms: 16,size: CGSize(width: 1366,height: 1024),settings: c,
                      visible: true,playing: false,reduced: false,bands: nil)
        XCTAssertEqual(frame.time,before.time)
        XCTAssertNotEqual(frame.phase,before.phase)
        XCTAssertEqual(frame.zoom,1,accuracy: 1e-8)
    }

    func testDefaultNoInputAndVisibilityProfiles() {
        let settings = AppleMusicBackgroundConfiguration()
        XCTAssertEqual(settings.brightness,1)
        XCTAssertEqual(settings.amplitude,0)
        for (size,shown,hidden) in [(CGSize(width: 1366,height: 1024),60.0,100.0),
                                   (CGSize(width: 645,height: 1100),42.5,80.0),
                                   (CGSize(width: 1206,height: 2622),47.5,80.0)] {
            var f = AppleBackgroundFrame()
            for visible in [true,false] {
                let before = f.grid
                for _ in 0..<120 {
                    f.advance(ms: 20,size: size,settings: settings,visible: visible,
                              playing: true,reduced: false,bands: nil)
                }
                XCTAssertGreaterThan(f.grid,before)
                XCTAssertEqual(f.zoom,visible ? 1 : 1.25,accuracy: 1e-8)
                XCTAssertEqual(f.saturation,visible ? 2 : 2.5,accuracy: 1e-8)
                XCTAssertEqual(f.blur,visible ? shown : hidden,accuracy: 1e-8)
            }
        }
    }

    func testSilentSamplesDoNotBreathe() {
        var settings = AppleMusicBackgroundConfiguration()
        settings.amplitude = 0.03
        for fps in [60,120] {
            for silent in [true,false] {
                var f = AppleBackgroundFrame()
                for _ in 0..<(2*fps) {
                    f.advance(ms: 1000/Double(fps),size: CGSize(width: 402,height: 874),settings: settings,
                              visible: true,playing: true,reduced: false,bands: silent ? .zero : nil)
                }
                XCTAssertEqual(f.zoom,silent ? 1 : 1.03,accuracy: 1e-6)
                XCTAssertEqual(f.blur,42.5)
            }
        }
    }

    func testBands() {
        for (dominant,bin) in [4,40,256].enumerated() {
            var fft = ArtworkSpectrum()
            let signal: [Float] = (0..<2048).map { Float(sin(Double($0*bin)*Double.pi/1024)) }
            for _ in 0..<4 { fft.push(signal,rate: 48000) }
            fft.advance(8.0/120)
            for i in 0..<3 {
                XCTAssertEqual(fft.bands[i],i == dominant ? 0.99999940744 : 0,accuracy: 1e-6)
            }
        }
    }

    func testSettings() throws {
        var config = LyricsRenderConfiguration()
        config.backgroundMode = .flowing
        config.flowingBackground = .init(rotationSpeed: 4,distortion: 8,blur: 75)
        let old = try JSONDecoder().decode(LyricsRenderConfiguration.self,from: JSONEncoder().encode(config))
        XCTAssertEqual(old.appleBackdrop,.init())
        config.appleBackdrop.brightness = 3
        XCTAssertEqual(config.appleBackdrop.brightness,2)
        config.appleBackdrop.brightness = 0.75
        config.appleBackdrop.rotation = 0.5
        config.appleBackdrop.speed = 0
        config.appleBackdrop.speed = 2
        XCTAssertEqual(config.appleBackdrop.rotation,1)
        config.appleBackdrop.period = 40
        config.appleBackdrop.amplitude = -1
        config.appleBackdrop.enabled = false
        let result = try JSONDecoder().decode(LyricsRenderConfiguration.self,from: JSONEncoder().encode(config))
        XCTAssertEqual(result.appleBackdrop.brightness,0.75)
        XCTAssertEqual(result.appleBackdrop.period,10)
        XCTAssertEqual(result.appleBackdrop.amplitude,0)
        XCTAssertFalse(result.appleBackdrop.enabled)
        XCTAssertEqual(result.flowingBackground,old.flowingBackground)
    }

    @MainActor func testMetalEdgeCoverageAndGreyscale() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try XCTUnwrap(AppleBackgroundRenderer())
        let pixel: [UInt8] = [212, 100, 65, 255]
        let cover = Array(repeating: pixel, count: 128 * 128).flatMap { $0 }
        renderer.install(cover, black: 0.35, palette: ArtworkPalette(rgba: cover))
        var settings = AppleMusicBackgroundConfiguration()
        settings.saturation = 0
        settings.distortion = 1.5
        for (w,h) in [(144,72),(72,144)] {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,width: w,height: h,mipmapped: false)
            desc.storageMode = .shared
            desc.usage = .renderTarget
            let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: desc))
            var samples: [UInt8] = []
            for blur in [0.0,1,2] {
                settings.blur = blur
                settings.brightness = 0.8 + blur*0.2
                renderer.frame.advance(ms: 100,size: CGSize(width: w,height: h),settings: settings,
                                       visible: true,playing: false,reduced: false,bands: nil)
                renderer.frame.lyric = 1
                let command = try XCTUnwrap(renderer.render(to: target,settings: settings))
                command.waitUntilCompleted()
                XCTAssertEqual(command.status,.completed)
                var bytes = [UInt8](repeating: 0,count: w*h*4)
                bytes.withUnsafeMutableBytes {
                    target.getBytes($0.baseAddress!,bytesPerRow: w*4,from: MTLRegionMake2D(0,0,w,h),mipmapLevel: 0)
                }
                samples.append(bytes[0])
                for i in [0,w-1,w*(h-1),w*h-1,w*h/2+w/2] {
                    XCTAssertGreaterThan(bytes[i*4],55)
                    XCTAssertEqual(bytes[i*4],bytes[i*4+2])
                    XCTAssertEqual(bytes[i*4+3],255)
                }
            }
            XCTAssertLessThan(samples[0],samples[1])
            XCTAssertLessThan(samples[1],samples[2])
        }
    }

    @MainActor func testRefinedMetalTransitionsAndEdges() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try XCTUnwrap(AppleBackgroundRenderer())
        let colors: [[UInt8]] = [[202,8,54,255], [227,184,13,255], [14,58,133,255], [22,5,11,255]]
        let pixels = (0..<16384).flatMap { colors[$0 / 4096] }
        let palette = ArtworkPalette(rgba: pixels)
        renderer.install(pixels, black: 0.35, palette: palette)
        var config = AppleMusicBackgroundConfiguration()
        config.usesRefinedColors = true
        config.distortion = 1.5
        for (w,h) in [(256,176), (176,256), (120,256)] {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            desc.storageMode = .shared
            desc.usage = .renderTarget
            let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: desc))
            func render() throws -> [UInt8] {
                let command = try XCTUnwrap(renderer.render(to: target, settings: config))
                command.waitUntilCompleted()
                XCTAssertEqual(command.status, .completed)
                var result = [UInt8](repeating: 0, count: w*h*4)
                result.withUnsafeMutableBytes {
                    target.getBytes($0.baseAddress!, bytesPerRow: w*4, from: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0)
                }
                return result
            }
            config.saturation = 1
            config.blur = 0
            renderer.frame.advance(ms: 16, size: CGSize(width: w, height: h), settings: config,
                                   visible: true, playing: true, reduced: false, bands: nil)
            XCTAssertEqual(renderer.frame.refinement, 1)
            renderer.frame.lyric = 1
            let a = try render()
            XCTAssertTrue(stride(from: 0, to: a.count, by: 4).allSatisfy {
                a[$0+3] == 255 && max(a[$0], a[$0+1], a[$0+2]) > 0
            })
            for _ in 0..<5 {
                renderer.frame.advance(ms: 100, size: CGSize(width: w, height: h), settings: config,
                                       visible: true, playing: true, reduced: false, bands: SIMD3(repeating: 1))
            }
            let b = try render()
            XCTAssertTrue(a != b)
            config.saturation = 0
            config.blur = 1
            // Match the display loop, which resolves saturation and audio gain before encoding.
            renderer.frame.advance(ms: 16, size: CGSize(width: w, height: h), settings: config,
                                   visible: true, playing: true, reduced: false, bands: SIMD3(repeating: 1))
            XCTAssertEqual(renderer.frame.saturation, 0)
            let grey = try render()
            for offset in stride(from: 0, to: grey.count, by: 4) {
                let blue: UInt8 = grey[offset]
                let green: UInt8 = grey[offset + 1]
                let red: UInt8 = grey[offset + 2]
                let alpha: UInt8 = grey[offset + 3]
                if blue != green || green != red || alpha != 255 {
                    XCTFail("Expected opaque grey at byte offset \(offset), got \(red) \(green) \(blue) \(alpha)")
                    break
                }
            }
        }
    }

    @MainActor func testKernelResourcesAndPipelines() throws {
        let file = try XCTUnwrap(Bundle.main.url(forResource: "BlossomBlur",withExtension: "json"))
        let table = try JSONDecoder().decode([ArtworkKernel].self,from: Data(contentsOf: file))
        XCTAssertEqual(table.count,821)
        XCTAssertNil(ArtworkKernel.plan(table,radius: 0))
        for entry in table {
            let plan = try XCTUnwrap(ArtworkKernel.plan(table,radius: entry.radius))
            XCTAssertEqual(plan.0.weights,entry.weights)
            XCTAssertNil(plan.1)
        }
        if MTLCreateSystemDefaultDevice() != nil { XCTAssertNotNil(AppleBackgroundRenderer()) }
    }
}

@testable import AMLLPlayer
import XCTest
import MetalKit

final class AppleBackgroundTests: XCTestCase {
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
        renderer.install(cover,black: 0.35)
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

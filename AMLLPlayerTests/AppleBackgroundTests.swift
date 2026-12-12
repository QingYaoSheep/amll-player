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

    func testSilentSamplesDoNotBreathe() {
        for fps in [60,120] {
            for silent in [true,false] {
                var f = AppleBackgroundFrame()
                for _ in 0..<(2*fps) {
                    f.advance(ms: 1000/Double(fps),size: CGSize(width: 402,height: 874),settings: .init(),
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
        config.appleBackdrop.rotation = 0.5
        config.appleBackdrop.speed = 0
        config.appleBackdrop.speed = 2
        XCTAssertEqual(config.appleBackdrop.rotation,1)
        config.appleBackdrop.period = 40
        config.appleBackdrop.amplitude = -1
        config.appleBackdrop.enabled = false
        let result = try JSONDecoder().decode(LyricsRenderConfiguration.self,from: JSONEncoder().encode(config))
        XCTAssertEqual(result.appleBackdrop.period,10)
        XCTAssertEqual(result.appleBackdrop.amplitude,0)
        XCTAssertFalse(result.appleBackdrop.enabled)
        XCTAssertEqual(result.flowingBackground,old.flowingBackground)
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

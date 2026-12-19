@testable import AMLLPlayer
import CoreGraphics
import MetalKit
import XCTest

final class NativeAppleBackdropTests: XCTestCase {
    func testModeProfilesAndSigmaMatchReverseEngineeredTable() {
        let cases: [(CGSize, Bool, Double, Double, Double, Double)] = [
            (CGSize(width: 390, height: 844), true, 2.0, 85, 1.0, 63.75),
            (CGSize(width: 390, height: 844), false, 2.4, 160, 0.2, 120.0),
            (CGSize(width: 1366, height: 1024), true, 2.4, 120, 1.0, 90.0),
            (CGSize(width: 1366, height: 1024), false, 2.9, 200, 0.2, 150.0),
        ]
        for (size, behindLyrics, expectedSat, expectedBlur, expectedIntensity, expectedSigma) in cases {
            let profile = NativeAppleBackdropModeProfile.resolve(
                width: size.width,
                height: size.height,
                behindLyrics: behindLyrics
            )
            XCTAssertEqual(profile.wide, size.width > size.height)
            XCTAssertEqual(profile.saturation, expectedSat, accuracy: 1e-8)
            XCTAssertEqual(profile.blurTarget, expectedBlur, accuracy: 1e-8)
            XCTAssertEqual(profile.intensity, expectedIntensity, accuracy: 1e-8)

            var frame = NativeAppleBackdropFrame()
            frame.blurRadius = expectedBlur
            frame.advance(
                dtSeconds: 1.0 / 60.0,
                size: size,
                displayScale: 3.0,
                behindLyrics: behindLyrics,
                playing: false,
                reducedMotion: false,
                audioReactive: false,
                bands: nil
            )
            XCTAssertEqual(Double(frame.sigma), expectedSigma, accuracy: 1e-4)
        }
    }

    func testTimingCurvesTransitionsAndReduceMotion() {
        XCTAssertEqual(NativeAppleBackdropFrame.timing(0.5, 0.42, 0.58), 0.5, accuracy: 1e-7)
        XCTAssertEqual(NativeAppleBackdropFrame.timing(0, 0, 0.3), 0, accuracy: 1e-7)
        XCTAssertEqual(NativeAppleBackdropFrame.timing(1, 0, 0.3), 1, accuracy: 1e-7)

        var normal = NativeAppleBackdropFrame()
        var reduced = NativeAppleBackdropFrame()
        normal.beginCrossfade()
        normal.pinch = 0
        for _ in 0..<24 {
            normal.advance(
                dtSeconds: 1.0 / 60.0,
                size: CGSize(width: 390, height: 844),
                displayScale: 3.0,
                behindLyrics: true,
                playing: true,
                reducedMotion: false,
                audioReactive: true,
                bands: nil
            )
            reduced.advance(
                dtSeconds: 1.0 / 60.0,
                size: CGSize(width: 390, height: 844),
                displayScale: 3.0,
                behindLyrics: true,
                playing: true,
                reducedMotion: true,
                audioReactive: true,
                bands: nil
            )
        }
        XCTAssertEqual(normal.textureTransitionMix, 1.0, accuracy: 1e-5)
        XCTAssertEqual(normal.pinchMix, 1.0, accuracy: 1e-5)
        XCTAssertEqual(normal.blurRadius, 85.0, accuracy: 1e-4)
        XCTAssertEqual(normal.time / 10.0, reduced.time, accuracy: 1e-6)
        XCTAssertEqual(NativeAppleBackdropFrame.darkBlackScrimAlpha, 0.5, accuracy: 1e-6)
    }

    func testUniformsEncodingMatchesExactAIRLayout() {
        var frame = NativeAppleBackdropFrame()
        frame.advance(
            dtSeconds: 1.0 / 60.0,
            size: CGSize(width: 390, height: 844),
            displayScale: 3.0,
            behindLyrics: true,
            playing: true,
            reducedMotion: false,
            audioReactive: true,
            bands: SIMD3(1, 0.5, 0.25)
        )
        let bytes = frame.encodeUniforms()
        XCTAssertEqual(bytes.count, 368)

        func readFloat(_ offset: Int) -> Float {
            bytes.withUnsafeBytes { raw in
                raw.loadUnaligned(fromByteOffset: offset, as: Float.self)
            }
        }
        func readInt16(_ offset: Int) -> Int16 {
            bytes.withUnsafeBytes { raw in
                raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)
            }
        }

        XCTAssertEqual(readFloat(0), Float(frame.time), accuracy: 1e-6)
        XCTAssertEqual(readFloat(80), 1.4, accuracy: 1e-6)
        XCTAssertEqual(readInt16(144), -1)
        XCTAssertEqual(readFloat(148), 120, accuracy: 1e-6)
        XCTAssertEqual(readFloat(160), 0.7, accuracy: 1e-6)
        XCTAssertEqual(readFloat(208), -0.25, accuracy: 1e-6)
        XCTAssertEqual(readFloat(212), 0.15, accuracy: 1e-6)
        XCTAssertEqual(readInt16(224), -1)
        XCTAssertEqual(readFloat(228), 70, accuracy: 1e-6)
        XCTAssertEqual(readFloat(240), 0.7, accuracy: 1e-6)
        XCTAssertEqual(readFloat(288), 0.7, accuracy: 1e-6)
        XCTAssertEqual(readFloat(292), 0.7, accuracy: 1e-6)
        XCTAssertEqual(readInt16(304), 0)
        XCTAssertEqual(readFloat(308), 90, accuracy: 1e-6)
        XCTAssertEqual(readFloat(332), 4.0, accuracy: 1e-6)
        XCTAssertEqual(readInt16(336), 390)
        XCTAssertEqual(readInt16(338), 844)
        XCTAssertEqual(readFloat(340), 2.0, accuracy: 1e-6)
        XCTAssertEqual(readFloat(344), 0.1, accuracy: 1e-6)
        XCTAssertEqual(readFloat(348), 0.5, accuracy: 1e-6)
        XCTAssertEqual(readFloat(352), 1.0, accuracy: 1e-6)
        XCTAssertEqual(readFloat(356), 0.5, accuracy: 1e-6)
        XCTAssertEqual(readFloat(360), 0.25, accuracy: 1e-6)
    }

    func testAudioReactiveBreathingFallbackAndDecay() {
        var frame = NativeAppleBackdropFrame()
        for _ in 0..<180 {
            frame.advance(
                dtSeconds: 1.0 / 60.0,
                size: CGSize(width: 390, height: 844),
                displayScale: 3.0,
                behindLyrics: true,
                playing: true,
                reducedMotion: false,
                audioReactive: true,
                bands: nil
            )
        }
        XCTAssertGreaterThan(frame.zoom, 1.005)
        XCTAssertLessThan(frame.zoom, 1.04)

        for _ in 0..<120 {
            frame.advance(
                dtSeconds: 1.0 / 60.0,
                size: CGSize(width: 390, height: 844),
                displayScale: 3.0,
                behindLyrics: true,
                playing: false,
                reducedMotion: false,
                audioReactive: true,
                bands: nil
            )
        }
        XCTAssertEqual(frame.zoom, 1.0, accuracy: 1e-4)
    }

    func testOriginalMeshAndLUTAssetsDecodeAccurately() throws {
        let meshURL = try XCTUnwrap(Bundle.main.url(forResource: "AppleMusicNativeMeshes", withExtension: "json"))
        let asset = try NativeAppleBackdropMeshAsset.load(from: meshURL)
        XCTAssertEqual(asset.wide.count, 5)
        XCTAssertEqual(asset.compact.count, 5)
        var totalEndpoints = 0
        for pair in asset.wide {
            XCTAssertEqual(pair.side, 8)
            XCTAssertEqual(pair.from.points.count, 81)
            XCTAssertEqual(pair.to.points.count, 81)
            totalEndpoints += pair.from.points.count + pair.to.points.count
        }
        for pair in asset.compact {
            XCTAssertEqual(pair.side, 5)
            XCTAssertEqual(pair.from.points.count, 36)
            XCTAssertEqual(pair.to.points.count, 36)
            totalEndpoints += pair.from.points.count + pair.to.points.count
        }
        XCTAssertEqual(totalEndpoints, 1170)

        let lutURL = try XCTUnwrap(Bundle.main.url(forResource: "AppleMusicNativeLUT", withExtension: "png"))
        let lut = try XCTUnwrap(NativeAppleBackdropMeshAsset.decodeLUT(from: lutURL))
        XCTAssertEqual(lut.count, 32 * 1024 * 4)
        func pixel(x: Int, y: Int, z: Int) -> [UInt8] {
            let offset = ((z * 32 + y) * 32 + x) * 4
            return [lut[offset], lut[offset + 1], lut[offset + 2]]
        }
        XCTAssertEqual(pixel(x: 0, y: 0, z: 0), [0, 0, 0])
        XCTAssertEqual(pixel(x: 31, y: 0, z: 0), [177, 14, 15])
        XCTAssertEqual(pixel(x: 0, y: 31, z: 0), [0, 254, 0])
        XCTAssertEqual(pixel(x: 0, y: 0, z: 31), [9, 9, 181])
        XCTAssertEqual(pixel(x: 31, y: 31, z: 31), [255, 255, 255])
    }

    @MainActor
    func testMetalPipelineRendersOpaquePortraitAndLandscapeWithoutCornerGaps() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try XCTUnwrap(NativeAppleBackdropRenderer())
        let pixel: [UInt8] = [212, 100, 65, 255]
        let cover = Array(repeating: pixel, count: 128 * 128).flatMap { $0 }
        renderer.install(cover)

        for (w, h) in [(144, 72), (72, 144)] {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: w,
                height: h,
                mipmapped: false
            )
            desc.storageMode = .shared
            desc.usage = .renderTarget
            let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: desc))
            renderer.frame.advance(
                dtSeconds: 1.0 / 60.0,
                size: CGSize(width: w, height: h),
                displayScale: 2.0,
                behindLyrics: true,
                playing: true,
                reducedMotion: false,
                audioReactive: true,
                bands: SIMD3(0.4, 0.2, 0.1)
            )
            let command = try XCTUnwrap(renderer.render(to: target))
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)

            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            bytes.withUnsafeMutableBytes { raw in
                target.getBytes(
                    raw.baseAddress!,
                    bytesPerRow: w * 4,
                    from: MTLRegionMake2D(0, 0, w, h),
                    mipmapLevel: 0
                )
            }
            for i in [0, w - 1, w * (h - 1), w * h - 1, (h / 2) * w + (w / 2)] {
                let sum = Int(bytes[i * 4]) + Int(bytes[i * 4 + 1]) + Int(bytes[i * 4 + 2])
                XCTAssertGreaterThan(sum, 20)
                XCTAssertEqual(bytes[i * 4 + 3], 255)
            }
        }
    }
}

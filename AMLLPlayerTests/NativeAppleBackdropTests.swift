@testable import AMLLPlayer
import CoreGraphics
import MetalKit
import XCTest

final class NativeAppleBackdropTests: XCTestCase {
    func testModeProfilesAndSigmaMatchReverseEngineeredTable() {
        let cases: [(CGSize, Bool, Double, Double, Double, Double)] = [
            (CGSize(width: 390, height: 844), true, 2.4, 85, 1.0, 63.75),
            (CGSize(width: 390, height: 844), false, 2.8, 160, 0.2, 120.0),
            (CGSize(width: 1366, height: 1024), true, 2.8, 120, 1.0, 90.0),
            (CGSize(width: 1366, height: 1024), false, 3.3, 200, 0.2, 150.0),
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
        XCTAssertEqual(normal.postPinchSigma, 5.25, accuracy: 1e-4)
        XCTAssertEqual(NativeAppleBackdropFrame.calibratedBlackScrimAlpha, 0.45, accuracy: 1e-6)
        XCTAssertEqual(NativeAppleBackdropFrame.calibratedWhiteScrimAlpha, 0.07, accuracy: 1e-6)
        XCTAssertEqual(NativeAppleBackdropFrame.lightBlackScrimAlpha, 0.35, accuracy: 1e-6)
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
        XCTAssertEqual(readFloat(340), 2.4, accuracy: 1e-6)
        XCTAssertEqual(readFloat(344), 0.07, accuracy: 1e-6)
        XCTAssertEqual(readFloat(348), 0.45, accuracy: 1e-6)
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

    func testCatmullClarkSubdivisionAndFoldRelaxationEliminatePortraitFolds() throws {
        let meshURL = try XCTUnwrap(Bundle.main.url(forResource: "AppleMusicNativeMeshes", withExtension: "json"))
        let asset = try NativeAppleBackdropMeshAsset.load(from: meshURL)

        func assertCornersPreserved(raw: [[Float]], side: Int, sub: (side: Int, points: [SIMD2<Float>])) {
            let nRaw = side + 1
            let nSub = sub.side + 1
            let corners = [
                (0, 0),
                (side, 0),
                (0, side),
                (side, side),
            ]
            for (cx, cy) in corners {
                let rawPt = raw[cy * nRaw + cx]
                let subX = cx == 0 ? 0 : sub.side
                let subY = cy == 0 ? 0 : sub.side
                let subPt = sub.points[subY * nSub + subX]
                XCTAssertEqual(subPt.x, rawPt[0], accuracy: 1e-5)
                XCTAssertEqual(subPt.y, rawPt[1], accuracy: 1e-5)
            }
        }

        func invertedCount(from: [SIMD2<Float>], to: [SIMD2<Float>], side: Int, warpMix: Float) -> Int {
            let n = side + 1
            @inline(__always)
            func pos(_ x: Int, _ y: Int) -> SIMD2<Float> {
                let k = y * n + x
                return from[k] * (1.0 - warpMix) + to[k] * warpMix
            }
            @inline(__always)
            func cross(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float {
                u.x * v.y - u.y * v.x
            }
            var count = 0
            for y in 0..<side {
                for x in 0..<side {
                    let a = pos(x, y)
                    let b = pos(x + 1, y)
                    let c = pos(x, y + 1)
                    let d = pos(x + 1, y + 1)
                    if cross(b - a, c - a) < 0 { count += 1 }
                    if cross(d - b, c - b) < 0 { count += 1 }
                }
            }
            return count
        }

        for pair in asset.compact {
            let fromSub = try XCTUnwrap(NativeAppleBackdropMeshAsset.subdividedGrid(
                points: pair.from.points,
                side: pair.side,
                levels: 2,
                relaxFolds: true
            ))
            let toSub = try XCTUnwrap(NativeAppleBackdropMeshAsset.subdividedGrid(
                points: pair.to.points,
                side: pair.side,
                levels: 2,
                relaxFolds: true
            ))
            XCTAssertEqual(fromSub.side, 20)
            XCTAssertEqual(fromSub.points.count, 441)
            XCTAssertEqual(toSub.side, 20)
            XCTAssertEqual(toSub.points.count, 441)
            assertCornersPreserved(raw: pair.from.points, side: pair.side, sub: fromSub)
            assertCornersPreserved(raw: pair.to.points, side: pair.side, sub: toSub)
            for w in [Float(0.0), 0.25, 0.5, 0.75, 1.0] {
                XCTAssertEqual(invertedCount(from: fromSub.points, to: toSub.points, side: fromSub.side, warpMix: w), 0)
            }
        }

        for pair in asset.wide {
            let fromSub = try XCTUnwrap(NativeAppleBackdropMeshAsset.subdividedGrid(
                points: pair.from.points,
                side: pair.side,
                levels: 2,
                relaxFolds: true
            ))
            let toSub = try XCTUnwrap(NativeAppleBackdropMeshAsset.subdividedGrid(
                points: pair.to.points,
                side: pair.side,
                levels: 2,
                relaxFolds: true
            ))
            XCTAssertEqual(fromSub.side, 32)
            XCTAssertEqual(fromSub.points.count, 1089)
            XCTAssertEqual(toSub.side, 32)
            XCTAssertEqual(toSub.points.count, 1089)
            assertCornersPreserved(raw: pair.from.points, side: pair.side, sub: fromSub)
            assertCornersPreserved(raw: pair.to.points, side: pair.side, sub: toSub)
        }
    }

    @MainActor
    func testMetalPipelineSoftPostBlurAndLightScrimOutput() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try XCTUnwrap(NativeAppleBackdropRenderer())
        let topPixel: [UInt8] = [40, 80, 140, 255]
        let bottomPixel: [UInt8] = [210, 180, 150, 255]
        var cover: [UInt8] = []
        cover.reserveCapacity(128 * 128 * 4)
        for y in 0..<128 {
            let px = y < 64 ? topPixel : bottomPixel
            for _ in 0..<128 {
                cover.append(contentsOf: px)
            }
        }
        renderer.install(cover)

        let w = 144
        let h = 288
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
            displayScale: 3.0,
            behindLyrics: true,
            playing: true,
            reducedMotion: false,
            audioReactive: false,
            bands: nil
        )
        let command = try XCTUnwrap(renderer.render(to: target, suppressBlur: false))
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
            XCTAssertGreaterThan(sum, 30)
            XCTAssertEqual(bytes[i * 4 + 3], 255)
        }
        var maxStep = 0
        for y in 8..<(h - 8) {
            for x in 8..<(w - 8) {
                let idx = (y * w + x) * 4
                let rightIdx = (y * w + x + 1) * 4
                let downIdx = ((y + 1) * w + x) * 4
                for c in 0..<3 {
                    let dx = abs(Int(bytes[rightIdx + c]) - Int(bytes[idx + c]))
                    let dy = abs(Int(bytes[downIdx + c]) - Int(bytes[idx + c]))
                    maxStep = max(maxStep, max(dx, dy))
                }
            }
        }
        XCTAssertLessThan(maxStep, 40)
    }

    @MainActor
    func testMetalPipelineCalibratedWarmCoverProducesRichSaturation() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try XCTUnwrap(NativeAppleBackdropRenderer())
        let pixel: [UInt8] = [91, 46, 10, 255]
        let cover = Array(repeating: pixel, count: 128 * 128).flatMap { $0 }
        renderer.install(cover)

        let w = 144
        let h = 288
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
            displayScale: 3.0,
            behindLyrics: true,
            playing: false,
            reducedMotion: false,
            audioReactive: false,
            bands: nil
        )
        let command = try XCTUnwrap(renderer.render(to: target, suppressBlur: false))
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
        let centerOffset = ((h / 2) * w + (w / 2)) * 4
        let b = Int(bytes[centerOffset])
        let g = Int(bytes[centerOffset + 1])
        let r = Int(bytes[centerOffset + 2])
        let a = Int(bytes[centerOffset + 3])
        XCTAssertEqual(a, 255)
        XCTAssertGreaterThan(r, g)
        XCTAssertGreaterThan(g, b)
        XCTAssertGreaterThanOrEqual(r, 50)
        XCTAssertLessThan(b, 40)
        XCTAssertGreaterThanOrEqual(Double(r - b) / Double(max(1, r)), 0.65)
    }

    func testPhase2AudioSpectrumFIFODecayAndPreShapingIntensity() {
        var lyrics = NativeAppleBackdropSpectrum()
        var normal = NativeAppleBackdropSpectrum()
        // Total power 100 -> g = 40 dB; scaled = [0.9, 0.5, 0.2] * 40 / 120 = [0.3, 0.167, 0.067]
        let bands = SIMD3<Float>(0.9, 0.5, 0.2)
        lyrics.report(bands: bands, total: 100, behindLyrics: true)
        normal.report(bands: bands, total: 100, behindLyrics: false)

        let outLyrics1 = lyrics.step()
        let outNormal1 = normal.step()
        XCTAssertGreaterThan(outLyrics1.x, 0)
        XCTAssertGreaterThan(outNormal1.x, 0)
        // Non-lyrics 0.2 intensity is applied BEFORE cubic smootherstep, so output < 0.2 * lyrics output.
        XCTAssertLessThan(outNormal1.x, outLyrics1.x * 0.2)

        // Feed full FIFO then push zeros and verify per-channel decay ordering: low (1/50) < mid (1/100) < high (1/1000) < overall (1/1)
        var decaySpec = NativeAppleBackdropSpectrum()
        for _ in 0..<4 {
            decaySpec.reportSynthetic(SIMD4<Float>(1, 1, 1, 1), behindLyrics: true)
        }
        _ = decaySpec.step()
        for _ in 0..<4 {
            decaySpec.pushZero()
        }
        let afterDecay = decaySpec.step()
        XCTAssertLessThan(afterDecay.w, afterDecay.x)
        XCTAssertLessThan(afterDecay.x, afterDecay.y)
        XCTAssertLessThan(afterDecay.y, afterDecay.z)
        XCTAssertFalse(afterDecay.x.isNaN || afterDecay.y.isNaN || afterDecay.z.isNaN || afterDecay.w.isNaN)

        // Drain to zero smoothly with repeated zero pushes.
        for _ in 0..<24 {
            decaySpec.pushZero()
            _ = decaySpec.step()
        }
        XCTAssertEqual(decaySpec.power.w, 0, accuracy: 1e-4)
    }

    func testLUTCacheProduces32PlanesAndMatchesReferenceVoxels() throws {
        let lutURL = try XCTUnwrap(Bundle.main.url(forResource: "AppleMusicNativeLUT", withExtension: "png"))
        let planes = try XCTUnwrap(NativeAppleBackdropLUTCache.extractPlanes(from: lutURL))
        XCTAssertEqual(planes.count, 32)
        for plane in planes {
            XCTAssertEqual(plane.count, 4096)
        }
        func voxel(x: Int, y: Int, z: Int) -> [UInt8] {
            let plane = planes[z]
            let offset = (y * 32 + x) * 4
            return [plane[plane.startIndex + offset], plane[plane.startIndex + offset + 1], plane[plane.startIndex + offset + 2]]
        }
        XCTAssertEqual(voxel(x: 0, y: 0, z: 0), [0, 0, 0])
        XCTAssertEqual(voxel(x: 31, y: 0, z: 0), [177, 14, 15])
        XCTAssertEqual(voxel(x: 0, y: 31, z: 0), [0, 254, 0])
        XCTAssertEqual(voxel(x: 0, y: 0, z: 31), [9, 9, 181])
        XCTAssertEqual(voxel(x: 31, y: 31, z: 31), [255, 255, 255])
    }

    @MainActor
    func testMetalPipelineContinuousMidCrossfadeTrackSwitch() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try XCTUnwrap(NativeAppleBackdropRenderer())
        let w = 144
        let h = 288
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.storageMode = .shared
        desc.usage = .renderTarget
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: desc))

        func solidCover(_ pixel: [UInt8]) -> [UInt8] {
            Array(repeating: pixel, count: 128 * 128).flatMap { $0 }
        }
        func stepAndRender() throws -> (command: any MTLCommandBuffer, bytes: [UInt8]) {
            renderer.frame.advance(
                dtSeconds: 1.0 / 60.0,
                size: CGSize(width: w, height: h),
                displayScale: 3.0,
                behindLyrics: true,
                playing: true,
                reducedMotion: false,
                audioReactive: false,
                bands: nil
            )
            let command = try XCTUnwrap(renderer.render(to: target, suppressBlur: false))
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
            return (command, bytes)
        }
        func assertOpaqueNonBlack(_ bytes: [UInt8]) {
            for i in [0, w - 1, w * (h - 1), w * h - 1, (h / 2) * w + (w / 2)] {
                let sum = Int(bytes[i * 4]) + Int(bytes[i * 4 + 1]) + Int(bytes[i * 4 + 2])
                XCTAssertGreaterThan(sum, 30)
                XCTAssertEqual(bytes[i * 4 + 3], 255)
            }
        }

        // Track A (deep blue)
        renderer.install(solidCover([30, 70, 160, 255]))
        let resA = try stepAndRender()
        assertOpaqueNonBlack(resA.bytes)

        // Track B (warm amber) -> advance 4 frames mid-crossfade
        renderer.install(solidCover([180, 90, 20, 255]))
        for _ in 0..<3 {
            renderer.frame.advance(
                dtSeconds: 1.0 / 60.0,
                size: CGSize(width: w, height: h),
                displayScale: 3.0,
                behindLyrics: true,
                playing: true,
                reducedMotion: false,
                audioReactive: false,
                bands: nil
            )
        }
        XCTAssertGreaterThan(renderer.frame.textureTransitionMix, 0)
        XCTAssertLessThan(renderer.frame.textureTransitionMix, 1)
        let resB = try stepAndRender()
        assertOpaqueNonBlack(resB.bytes)

        // Track C (emerald) triggered MID-crossfade (copies A/B blend into history)
        renderer.install(solidCover([30, 160, 80, 255]))
        let resC = try stepAndRender()
        assertOpaqueNonBlack(resC.bytes)
    }

    @MainActor
    func testMetalPipelineFinalOutputDithersSmoothGradientWithoutFlatBands() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try XCTUnwrap(NativeAppleBackdropRenderer())
        let topPixel: [UInt8] = [30, 52, 78, 255]
        let bottomPixel: [UInt8] = [62, 86, 114, 255]
        var cover: [UInt8] = []
        cover.reserveCapacity(128 * 128 * 4)
        for y in 0..<128 {
            let px = y < 64 ? topPixel : bottomPixel
            for _ in 0..<128 {
                cover.append(contentsOf: px)
            }
        }
        renderer.install(cover)

        let w = 256
        let h = 160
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
            playing: false,
            reducedMotion: false,
            audioReactive: false,
            bands: nil
        )
        let command = try XCTUnwrap(renderer.render(to: target, suppressBlur: false))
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

        var maxFlatRun = 0
        var maxJump = 0
        for y in [40, 80, 120] {
            var prevB = -1
            var prevG = -1
            var prevR = -1
            var runLen = 0
            for x in 16..<(w - 16) {
                let off = (y * w + x) * 4
                let b = Int(bytes[off])
                let g = Int(bytes[off + 1])
                let r = Int(bytes[off + 2])
                let a = Int(bytes[off + 3])
                XCTAssertEqual(a, 255)
                if b == prevB && g == prevG && r == prevR {
                    runLen += 1
                } else {
                    if prevR >= 0 {
                        let jump = max(abs(r - prevR), max(abs(g - prevG), abs(b - prevB)))
                        maxJump = max(maxJump, jump)
                    }
                    prevB = b
                    prevG = g
                    prevR = r
                    runLen = 1
                }
                maxFlatRun = max(maxFlatRun, runLen)
            }
        }
        XCTAssertLessThan(maxFlatRun, 24)
        XCTAssertLessThanOrEqual(maxJump, 12)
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

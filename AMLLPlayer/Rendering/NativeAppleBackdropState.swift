import CoreGraphics
import Foundation
import simd

struct NativeAppleMusicBackgroundConfiguration: Codable, Equatable, Sendable {
    var audioReactive: Bool = true
}

struct NativeAppleBackdropModeProfile: Equatable, Sendable {
    static let saturationCalibrationOffset = 0.4

    let wide: Bool
    let saturation: Double
    let blurTarget: Double
    let intensity: Double

    static func resolve(width: Double, height: Double, behindLyrics: Bool) -> Self {
        let wide = width > height
        if wide {
            return behindLyrics
                ? Self(wide: true, saturation: 2.4 + saturationCalibrationOffset, blurTarget: 120, intensity: 1.0)
                : Self(wide: true, saturation: 2.9 + saturationCalibrationOffset, blurTarget: 200, intensity: 0.2)
        } else {
            return behindLyrics
                ? Self(wide: false, saturation: 2.0 + saturationCalibrationOffset, blurTarget: 85, intensity: 1.0)
                : Self(wide: false, saturation: 2.4 + saturationCalibrationOffset, blurTarget: 160, intensity: 0.2)
        }
    }
}

/// Phase 2 reverse-engineered 4-sample weighted audio spectrum FIFO with
/// per-channel decay divisors (50, 100, 1000, 1), 0.5 smoothing, and smootherstep.
struct NativeAppleBackdropSpectrum: Sendable {
    private var recent = Array(repeating: SIMD4<Float>.zero, count: 4)
    private(set) var target = SIMD4<Float>.zero
    private(set) var power = SIMD4<Float>.zero

    private static func unit(_ x: Float) -> Float {
        x.isFinite ? min(1, max(0, x)) : 0
    }

    mutating func report(bands: SIMD3<Float>, total: Float, behindLyrics: Bool) {
        let g: Float = (total > 0 && total.isFinite) ? (20.0 * log10f(total)) : 0
        let intensity: Float = behindLyrics ? 1.0 : 0.2
        let scaled = bands * g / 120.0
        let value = SIMD4<Float>(
            Self.unit(scaled.x),
            Self.unit(scaled.y),
            Self.unit(scaled.z),
            Self.unit(g)
        ) * intensity
        recent.removeFirst()
        recent.append(value)
    }

    mutating func reportSynthetic(_ raw: SIMD4<Float>, behindLyrics: Bool) {
        let intensity: Float = behindLyrics ? 1.0 : 0.2
        let value = SIMD4<Float>(
            Self.unit(raw.x),
            Self.unit(raw.y),
            Self.unit(raw.z),
            Self.unit(raw.w)
        ) * intensity
        recent.removeFirst()
        recent.append(value)
    }

    mutating func pushZero() {
        recent.removeFirst()
        recent.append(.zero)
    }

    mutating func reset() {
        recent = Array(repeating: .zero, count: 4)
        target = .zero
        power = .zero
    }

    mutating func step() -> SIMD4<Float> {
        var sum = SIMD4<Float>.zero
        for i in 0..<4 {
            sum += recent[i] * (Float(i + 1) / 10.0)
        }
        target = simd_max(sum, target - target / SIMD4<Float>(50, 100, 1000, 1))
        power += (target - power) * 0.5
        var out = SIMD4<Float>.zero
        for i in 0..<4 {
            let x = Self.unit(power[i])
            out[i] = x * x * x * (x * (x * 6 - 15) + 10)
        }
        return out
    }
}

/// CPU simulation mirroring iOS 27 (24A437) MediaCoreUI.Backdrop.CompositeRenderer.
/// Produces exact 368-byte AIR-aligned Uniforms payloads.
struct NativeAppleBackdropFrame: Sendable {
    static let uniformsByteCount = 368
    static let defaultCrossfadeDuration = 0.8
    static let calibratedBlackScrimAlpha: Float = 0.45
    static let calibratedWhiteScrimAlpha: Float = 0.07
    static let lightBlackScrimAlpha: Float = 0.35
    static let darkBlackScrimAlpha: Float = 0.5
    static let whiteScrimAlpha: Float = 0.1
    static let downsampleFactor: Float = 4.0
    static let postPinchBlurRadiusPoints: Float = 3.5

    var time = 0.0
    var blurRadius = 80.0
    var transition = 1.0
    var pinch = 1.0
    var breathPhase = 0.0
    var crossfadeDuration = NativeAppleBackdropFrame.defaultCrossfadeDuration

    private(set) var wide = false
    private(set) var width: Int16 = 390
    private(set) var height: Int16 = 844
    private(set) var displayScale = 3.0
    private(set) var saturation: Float = 2.4
    private(set) var textureTransitionMix: Float = 1.0
    private(set) var warpMix: Float = 0.5
    private(set) var pinchMix: Float = 1.0
    private(set) var sigma: Float = 60.0
    private(set) var postPinchSigma: Float = 5.25
    var spectrum = NativeAppleBackdropSpectrum()
    var spectrumPower = SIMD4<Float>.zero

    var zoom: Double {
        let energy = Double(spectrumPower.x) * 0.9 + Double(spectrumPower.y) * 0.1
        return 1.0 + 0.33 * energy * energy
    }

    static func timing(_ x: Double, _ a: Double, _ b: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<45 {
            let t = (lo + hi) * 0.5
            let r = 1.0 - t
            if 3.0 * t * r * (a * r + b * t) + t * t * t < x {
                lo = t
            } else {
                hi = t
            }
        }
        return lo * lo * (3.0 - 2.0 * lo)
    }

    mutating func beginCrossfade() {
        transition = 0
        textureTransitionMix = 0
    }

    mutating func setImmediateCover() {
        transition = 1
        textureTransitionMix = 1
    }

    mutating func resetAudio() {
        spectrum.reset()
        spectrumPower = .zero
        breathPhase = 0
    }

    mutating func advance(
        dtSeconds: Double,
        size: CGSize,
        displayScale: Double,
        behindLyrics: Bool,
        playing: Bool,
        reducedMotion: Bool,
        audioReactive: Bool,
        bands: SIMD3<Double>?,
        reports: [ArtworkSpectrumReport]? = nil
    ) {
        let safeW = size.width.isFinite && size.width > 0 ? Double(size.width) : 390
        let safeH = size.height.isFinite && size.height > 0 ? Double(size.height) : 844
        let safeScale = displayScale.isFinite && displayScale > 0 ? displayScale : 3.0
        let rawDT = min(max(dtSeconds.isFinite ? dtSeconds : (1.0 / 60.0), 0), 0.05)
        let dt = reducedMotion ? rawDT * 0.1 : rawDT

        time += dt
        let profile = NativeAppleBackdropModeProfile.resolve(width: safeW, height: safeH, behindLyrics: behindLyrics)
        let safeDuration = max(0.05, crossfadeDuration)
        transition = min(1, max(0, transition + 2.0 * dt / safeDuration))
        pinch = min(1, max(0, pinch + (behindLyrics ? 1.0 : -1.0) * 2.0 * dt / safeDuration))

        // Match original +/-1 per 60 Hz draw convergence.
        let blurDelta = profile.blurTarget - blurRadius
        let maxBlurStep = rawDT * 60.0
        if abs(blurDelta) <= maxBlurStep {
            blurRadius = profile.blurTarget
        } else {
            blurRadius += blurDelta > 0 ? maxBlurStep : -maxBlurStep
        }

        if audioReactive && playing && !reducedMotion {
            if let reports {
                // Phase 2 raw FFT reports fed into 4-sample weighted FIFO with pre-shaping intensity.
                for r in reports {
                    spectrum.report(bands: r.bands, total: r.total, behindLyrics: behindLyrics)
                }
                spectrumPower = spectrum.step()
            } else if let bands {
                // Direct band injection preserved for deterministic unit tests.
                let scale = profile.intensity
                let target = SIMD4<Float>(
                    Float(min(1, max(0, bands.x * scale))),
                    Float(min(1, max(0, bands.y * scale))),
                    Float(min(1, max(0, bands.z * scale))),
                    0
                )
                spectrumPower = target
            } else {
                // Gentle breathing fallback for Apple Music / Spotify routed through the same Phase 2 FIFO.
                breathPhase += rawDT * (2.0 * .pi / 5.6)
                if breathPhase >= 2.0 * .pi { breathPhase -= 2.0 * .pi }
                let pulse = Float(0.5 - 0.5 * cos(breathPhase))
                spectrum.reportSynthetic(
                    SIMD4<Float>(0.32 * pulse, 0.24 * pulse, 0.18 * pulse, 0.25 * pulse),
                    behindLyrics: behindLyrics
                )
                spectrumPower = spectrum.step()
            }
        } else {
            spectrum.pushZero()
            spectrumPower = spectrum.step()
            for i in 0..<4 {
                if abs(spectrumPower[i]) < 1e-4 { spectrumPower[i] = 0 }
            }
        }

        wide = profile.wide
        width = Int16(clamping: Int(safeW))
        height = Int16(clamping: Int(safeH))
        self.displayScale = safeScale
        saturation = Float(profile.saturation)
        textureTransitionMix = Float(Self.timing(transition, 0.0, 0.3))
        warpMix = Float((sin(time / 3.5) + 1.0) * 0.5)
        pinchMix = Float(Self.timing(pinch, 0.42, 0.58))
        sigma = Float(blurRadius * safeScale / 4.0)
        postPinchSigma = Float(Double(Self.postPinchBlurRadiusPoints) * safeScale / 2.0)
    }

    /// Encodes exact 368-byte Metal AIR Uniforms layout without relying on Swift struct packing.
    func encodeUniforms() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Self.uniformsByteCount)
        func writeFloat(_ value: Float, at offset: Int) {
            var v = value
            withUnsafeBytes(of: &v) { src in
                bytes.replaceSubrange(offset..<(offset + 4), with: src)
            }
        }
        func writeInt16(_ value: Int16, at offset: Int) {
            var v = value
            withUnsafeBytes(of: &v) { src in
                bytes.replaceSubrange(offset..<(offset + 2), with: src)
            }
        }
        func writeMatrix(sx: Float, sy: Float, tx: Float = 0, ty: Float = 0, at offset: Int) {
            // Column-major 4x4 matrix.
            writeFloat(sx, at: offset + 0)
            writeFloat(sy, at: offset + 20)
            writeFloat(1.0, at: offset + 40)
            writeFloat(tx, at: offset + 48)
            writeFloat(ty, at: offset + 52)
            writeFloat(1.0, at: offset + 60)
        }
        func writeModel(sx: Float, sy: Float, tx: Float, ty: Float, parent: Int16, timeScale: Float, at offset: Int) {
            writeMatrix(sx: sx, sy: sy, tx: tx, ty: ty, at: offset)
            writeInt16(parent, at: offset + 64)
            writeFloat(timeScale, at: offset + 68)
        }

        let safeH = max(1, Int(height))
        let aspect = Float(max(1, Int(width))) / Float(safeH)

        writeFloat(Float(time), at: 0)
        writeMatrix(sx: max(1.0, 1.0 / aspect), sy: max(1.0, aspect), at: 16)
        writeModel(sx: 1.4, sy: 1.4, tx: 0, ty: 0, parent: -1, timeScale: 120, at: 80)
        writeModel(sx: 0.7, sy: 0.7, tx: -0.25, ty: 0.15, parent: -1, timeScale: 70, at: 160)
        writeModel(sx: 0.7, sy: 0.7, tx: 0.7, ty: 0.7, parent: 0, timeScale: 90, at: 240)
        writeFloat(textureTransitionMix, at: 320)
        writeFloat(warpMix, at: 324)
        writeFloat(pinchMix, at: 328)
        writeFloat(Self.downsampleFactor, at: 332)
        writeInt16(width, at: 336)
        writeInt16(height, at: 338)
        writeFloat(saturation, at: 340)
        writeFloat(Self.calibratedWhiteScrimAlpha, at: 344)
        writeFloat(Self.calibratedBlackScrimAlpha, at: 348)
        writeFloat(spectrumPower.x, at: 352)
        writeFloat(spectrumPower.y, at: 356)
        writeFloat(spectrumPower.z, at: 360)
        writeFloat(spectrumPower.w, at: 364)
        return bytes
    }
}

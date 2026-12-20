import Foundation

extension LyricsRenderConfiguration {
    func resolvedLyricBlurMaximum(isPad: Bool) -> Double {
        if animationStyle == .appleMusic164 {
            let options = appleMusicAnimation ?? .init()
            if options.usesNative273Scale {
                let base = LyricsAnimationBlur.maximum(LyricsAnimationBlur.level(lyricBlurLevel, isPad: false))
                return base * LyricsXNativeDefaults.blurMax / 8
            }
            let base = LyricsAnimationBlur.maximum(LyricsAnimationBlur.level(lyricBlurLevel, isPad: isPad))
            return base * 6 / 8
        }
        if tabletTypography != nil { return TabletLyricTypography.maximumBlur(level: lyricBlurLevel) }
        return LyricsAnimationBlur.maximum(LyricsAnimationBlur.level(lyricBlurLevel, isPad: isPad))
    }
}

enum LyricsAnimationBlur {
    static func level(_ saved: Int?, isPad: Bool) -> Int {
        min(10, max(1, saved ?? (isPad ? 3 : 5)))
    }

    static func maximum(_ level: Int) -> Double {
        let level = Double(Self.level(level, isPad: false))
        return level <= 5 ? 1 + (level - 1) * 1.75 : 8 + (level - 5) * 0.8
    }

    static func near(_ maximum: Double) -> Double { min(2, maximum * 0.4) }

    static func blossom(distance: Int, special: Bool = false, maximum: Double = 6) -> Double {
        let source = special ? 6 : min(6, max(0, (Double(distance) - 0.25) * 1.25))
        return source * maximum / 6
    }

    /// iOS 27 LyricsX native blur (`ed1f9c`, `ed28c8`, `ed9a58`, `ee0a4c`):
    /// caps at 4 pt (scaled around default level 5), uses 3 pt on exit-remove path,
    /// and skips positive blur writes when increased contrast is active (always allowing 0 reset).
    static func native273(distance: Int, removing: Bool = false,
                          increasedContrast: Bool = false, enabled: Bool = true,
                          maximum: Double = LyricsXNativeDefaults.blurMax) -> Double {
        guard distance > 0 else { return 0 }
        guard enabled, !increasedContrast else { return 0 }
        let raw = removing ? LyricsXNativeDefaults.blurExitRemove : Double(distance)
        let capped = min(LyricsXNativeDefaults.blurMax, max(0, raw))
        return capped * maximum / LyricsXNativeDefaults.blurMax
    }

    static func native273Scaled(_ rawRadius: Double, maximum: Double = LyricsXNativeDefaults.blurMax) -> Double {
        min(LyricsXNativeDefaults.blurMax, max(0, rawRadius)) * maximum / LyricsXNativeDefaults.blurMax
    }

    static func displayRadius(_ radius: Double, style: LyricsAnimationStyle) -> Double {
        style == .appleMusic164 && radius <= 0.1 ? 0 : radius
    }

    static func radius(distance: Int, compact: Bool, calibrated: Bool, maximum: Double) -> Double {
        guard distance != 0 else { return 0 }
        if calibrated {
            let base = switch distance {
            case ..<0: min(8, 3 + Double(-distance - 1) * 1.25)
            case 1: 1.8
            case 2: 2.7
            default: 4.5 + Double(min(6, distance) - 3) * (3.5 / 3)
            }
            return base * maximum / 8
        }
        let legacy = Double(distance < 0 ? 2 - distance : distance) * (compact ? 0.8 : 1)
        return min(5, legacy) * maximum / 5
    }

    static func weights(radius: Double, maximum: Double?) -> (sharp: Float, near: Float, far: Float) {
        guard let maximum, maximum > 0 else { return (1, 0, 0) }
        let radius = min(maximum, max(0, radius))
        let near = Self.near(maximum)
        if radius <= near {
            let mix = Float(radius / near)
            return (1 - mix, mix, 0)
        }
        let mix = Float((radius - near) / (maximum - near))
        return (0, 1 - mix, mix)
    }
}

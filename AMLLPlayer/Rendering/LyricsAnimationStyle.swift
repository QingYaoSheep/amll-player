import Foundation

/// Names describe selectable presentation styles, not an Apple implementation source.
enum LyricsAnimationStyle: String, Codable, CaseIterable, Sendable {
    case amll
    case appleMusic164

    var title: String { self == .amll ? "AMLL" : "Apple Music 16.4" }

    init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .amll
    }
}

/// Only motion choices belong to a style; typography, time offsets and HDR are shared.
struct LyricsAnimationOptions: Codable, Equatable, Sendable {
    var enableSpring = true
    var enableScale = true
    var blurInactive = true
    var lyricBlurLevel: Int?
    var emphasizeWords = true
    var hidePassedLines = false
    var marquee = true
    var gradientWidth = AMLLMotionMetrics.wordFadeWidthInEms
    var advance = 0.3

    init() {}

    init(_ configuration: LyricsRenderConfiguration) {
        enableSpring = configuration.enableSpring; enableScale = configuration.enableScale
        blurInactive = configuration.blurInactive; emphasizeWords = configuration.emphasizeWords
        lyricBlurLevel = configuration.lyricBlurLevel
        hidePassedLines = configuration.hidePassedLines; marquee = configuration.marquee
        gradientWidth = configuration.gradientWidth; advance = configuration.advance
    }

    func validated() -> Self {
        var copy = self
        copy.lyricBlurLevel = lyricBlurLevel.map { LyricsAnimationBlur.level($0, isPad: false) }
        copy.gradientWidth = gradientWidth.isFinite ? min(1, max(0, gradientWidth)) : AMLLMotionMetrics.wordFadeWidthInEms
        copy.advance = advance.isFinite ? min(1, max(0, advance)) : 0.3
        return copy
    }

    func apply(to configuration: inout LyricsRenderConfiguration) {
        configuration.enableSpring = enableSpring; configuration.enableScale = enableScale
        configuration.blurInactive = blurInactive; configuration.emphasizeWords = emphasizeWords
        configuration.lyricBlurLevel = lyricBlurLevel
        configuration.hidePassedLines = hidePassedLines; configuration.marquee = marquee
        configuration.gradientWidth = gradientWidth; configuration.advance = advance
    }
}

struct LyricsAnimationProfiles: Codable, Equatable, Sendable {
    var selected = LyricsAnimationStyle.amll
    var amll: LyricsAnimationOptions?
    var appleMusic164: LyricsAnimationOptions?

    init() {}

    private enum CodingKeys: String, CodingKey { case selected, amll, appleMusic164 }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        selected = try values.decodeIfPresent(LyricsAnimationStyle.self, forKey: .selected) ?? .amll
        amll = try values.decodeIfPresent(LyricsAnimationOptions.self, forKey: .amll)
        appleMusic164 = try values.decodeIfPresent(LyricsAnimationOptions.self, forKey: .appleMusic164)
    }

    subscript(_ style: LyricsAnimationStyle) -> LyricsAnimationOptions? {
        get { style == .amll ? amll : appleMusic164 }
        set {
            switch style {
            case .amll: amll = newValue
            case .appleMusic164: appleMusic164 = newValue
            }
        }
    }
}

extension LyricsRenderConfiguration {
    static let appleMusic164PhoneGradientWidthInEms = 0.7
    static let appleMusic164CalibratedLiftPoints = 2.3
    static let appleMusic164LiftMultiplier = 1.15

    var animationStyle: LyricsAnimationStyle { animationProfiles?.selected ?? .amll }

    var usesCalibratedApple164Appearance: Bool {
        animationStyle == .appleMusic164 && (appleMusicAnimation ?? .init()).usesCalibratedAppearance
    }

    var resolvedWordGradientWidthInEms: Double {
        guard animationStyle == .appleMusic164 else { return gradientWidth }
        return tabletTypography == nil
            ? Self.appleMusic164PhoneGradientWidthInEms
            : AMLLMotionMetrics.wordFadeWidthInEms
    }

    func wordFloatLiftUnit(fontPointSize: Double, isBackground: Bool) -> Double {
        if usesCalibratedApple164Appearance {
            return Self.appleMusic164CalibratedLiftPoints / (isBackground ? 0.1 : 0.05)
        }
        if animationStyle == .appleMusic164 {
            return fontPointSize * Self.appleMusic164LiftMultiplier
        }
        return fontPointSize
    }

    mutating func selectAnimationStyle(_ style: LyricsAnimationStyle) {
        guard style != animationStyle else { return }
        var profiles = animationProfiles ?? .init()
        let current = LyricsAnimationOptions(self).validated()
        profiles[profiles.selected] = current
        var next = profiles[style] ?? current
        if profiles[style] == nil { next.lyricBlurLevel = nil }
        profiles.selected = style
        profiles[style] = next
        next.apply(to: &self)
        animationProfiles = profiles
    }

    mutating func restoreCurrentAnimationDefaults() {
        if animationStyle == .appleMusic164 { appleMusicAnimation = .init() }
        let defaults = LyricsAnimationOptions()
        defaults.apply(to: &self)
        if var profiles = animationProfiles {
            profiles[profiles.selected] = defaults
            animationProfiles = profiles
        }
    }
}

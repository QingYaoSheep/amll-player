import Foundation
import Observation

enum LyricsPresentationProfile: String, Codable, CaseIterable, Sendable {
    /// The unified AMLL page: the Apple Music-derived shell with the native
    /// AMLL lyric motion engine. It is the only built-in presentation profile.
    case amll
    case custom

    /// `appleMusic26` was the temporary name used by the previous build. Map
    /// that stored value to the unified AMLL profile instead of invalidating
    /// existing preferences during the merge.
    init?(rawValue: String) {
        switch rawValue {
        case "amll", "appleMusic26": self = .amll
        case "custom": self = .custom
        default: return nil
        }
    }
}

/// The seven responsive font presets exposed by AMLL's react-full player.
/// Values are evaluated in points (CSS px == pt in the reference harness).
enum AMLLLyricSizePreset: String, Codable, CaseIterable, Sendable {
    case tiny
    case extraSmall = "extra-small"
    case small
    case medium
    case large
    case extraLarge = "extra-large"
    case huge

    func pointSize(width: Double, height: Double) -> Double {
        let widthTerm: Double
        let heightTerm: Double
        let minimum: Double
        switch self {
        case .tiny:
            heightTerm = 0.025; widthTerm = 0.0125; minimum = 10
        case .extraSmall:
            heightTerm = 0.03; widthTerm = 0.015; minimum = 10
        case .small:
            heightTerm = 0.04; widthTerm = 0.02; minimum = 12
        case .medium:
            heightTerm = 0.05; widthTerm = 0.025; minimum = 14
        case .large:
            heightTerm = 0.06; widthTerm = 0.03; minimum = 16
        case .extraLarge:
            heightTerm = 0.07; widthTerm = 0.035; minimum = 18
        case .huge:
            heightTerm = 0.08; widthTerm = 0.04; minimum = 20
        }
        return max(minimum, max(max(0, height) * heightTerm, max(0, width) * widthTerm))
    }
}

struct LyricsRenderConfiguration: Codable, Equatable, Sendable {
    enum BackgroundMode: String, Codable, CaseIterable {
        case mesh, meshColorMode2, pixi, appleMusicNative, flowing, solid, gradient

        var isMesh: Bool { self == .mesh || self == .meshColorMode2 }
        var isAppleBackdrop: Bool { self == .flowing || self == .appleMusicNative }
    }
    struct BackgroundColor: Codable, Equatable, Sendable {
        var red: Double
        var green: Double
        var blue: Double
        static let sourceDefault = Self(red: 17.0 / 255, green: 17.0 / 255, blue: 17.0 / 255)
    }

    enum CoverLayout: String, Codable, CaseIterable { case automatic, normal, immersive }
    enum Credits: String, Codable, CaseIterable {
        case hidden, lyricAuthor, songwriters, preferLyricAuthor, preferSongwriters

        func content(in document: LyricsDocument) -> LyricsCreditContent? {
            let authors = [document.lyricAuthor].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let writers = document.songwriters.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let author: LyricsCreditContent? = authors.isEmpty ? nil : .init(kind: .lyricAuthor, names: authors)
            let writer: LyricsCreditContent? = writers.isEmpty ? nil : .init(kind: .songwriters, names: writers)
            switch self {
            case .hidden: return nil
            case .lyricAuthor: return author
            case .songwriters: return writer
            case .preferLyricAuthor: return author ?? writer
            case .preferSongwriters: return writer ?? author
            }
        }
    }

    var translation = true
    var romanization = true
    var romanizationFirst = false
    var fontSize: Double = 32
    /// `nil` retains the explicit point-size setting used by the old native
    /// renderer. AMLL profiles can opt into one of the responsive presets;
    /// keeping this optional makes v1/v2 settings and hand-authored fixtures
    /// decode without changing their geometry.
    var sizePreset: AMLLLyricSizePreset? = nil
    var bold = true
    var tracking: Double = 0
    var blurInactive = true
    var lyricBlurLevel: Int?
    var emphasizeWords = true
    var enableSpring = true
    var enableScale = true
    /// Optional so installed configurations and reference replays keep AMLL motion.
    var animationProfiles: LyricsAnimationProfiles?
    var appleMusicAnimation: LyricsBlossomAnimationOptions?
    var hidePassedLines = false
    var alwaysPostpositionBackground = false
    /// AMLL stores the feather width as an em value; 0.5 tracks the rendered font size.
    var gradientWidth: Double = AMLLMotionMetrics.wordFadeWidthInEms
    var anchor: Double = 0.28
    var advance: Double = 0.3
    var showLyrics = true
    /// Independent of animated artwork; absent in installed preferences means off.
    var immersiveLyrics: Bool?
    var coverLayout: CoverLayout = .automatic
    var showTitle = true
    var showArtist = true
    var showAlbum = false
    var showVolume = true
    var showControls = true
    var credits: Credits = .preferLyricAuthor
    var marquee = true
    var remainingTime = false
    var backgroundBlur: Double = 40
    var backgroundMode: BackgroundMode?
    var flowingBackground: FlowingBackgroundConfiguration?
    var appleMusicBackground: AppleMusicBackgroundConfiguration?
    var appleBackdrop: AppleMusicBackgroundConfiguration {
        get { appleMusicBackground ?? .init() }
        set { appleMusicBackground = newValue.validated() }
    }
    var nativeAppleMusicBackground: NativeAppleMusicBackgroundConfiguration?
    var nativeAppleBackdrop: NativeAppleMusicBackgroundConfiguration {
        get { nativeAppleMusicBackground ?? .init() }
        set { nativeAppleMusicBackground = newValue }
    }
    var backgroundColor: BackgroundColor?
    var backgroundGradientEnd: BackgroundColor?
    // Optional additions retain decoding compatibility with installed v2 preferences.
    var horizontalPadding: Double?
    var paragraphSpacing: Double?
    /// Window-derived values exist only on a renderer configuration copy.
    var tabletTypography: TabletLyricTypography?
    var auxiliaryScale: Double?
    var backgroundDimming: Double?
    var artworkCornerRadius: Double?
    var showMetadata: Bool?
    /// Absent in older storage; upgrading must not enable extended brightness.
    var hdr: LyricsHDRConfiguration?
    var obsceneWordMask: AMLLObsceneWordMask?
    /// Missing in older preferences; upgrades must not enable video downloads.
    var animatedArtwork: AnimatedArtworkConfiguration?

    /// AMLL's source player chooses the medium responsive preset by default;
    /// the explicit point size remains as a compatibility fallback for the
    /// legacy renderer and hand-authored fixtures.
    static var amllDefault: Self {
        var value = Self()
        value.sizePreset = nil
        value.fontSize = 32
        value.auxiliaryScale = 0.5
        return value
    }

    func auxiliaryText(for line: LyricLine, displayingInlineRomanization: Bool = false) -> [String] {
        auxiliaryEntries(for: line, displayingInlineRomanization: displayingInlineRomanization).map(\.text)
    }

    func auxiliaryEntries(for line: LyricLine, displayingInlineRomanization: Bool = false) -> [(kind: LyricsAuxiliaryKind, text: String)] {
        let translationText = translation ? line.translation : ""
        let generated = line.generatedRomanization?.map(\.romanized).joined(separator: " ") ?? ""
        let wordRomanization = line.words.compactMap(\.romanWord).joined(separator: " ")
        // Ruby is rendered by Core Text above the matching word. Legacy
        // string ruby is also promoted to that layer, so it must never leak
        // into the translation/romanization rows a second time.
        // A provider may include both word annotations and a line assembled
        // from those same annotations. Once the words are drawn inline, only
        // a distinct provider-supplied line belongs in the auxiliary row.
        let normalizedWordRomanization = wordRomanization.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let normalizedLineRomanization = line.romanization.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let normalizedGenerated = generated.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var romanizationRows: [String] = []
        if romanization {
            if !generated.isEmpty {
                if !displayingInlineRomanization { romanizationRows.append(generated) }
                if !normalizedLineRomanization.isEmpty && normalizedLineRomanization != normalizedGenerated {
                    romanizationRows.append(line.romanization)
                }
            } else if displayingInlineRomanization {
                if normalizedLineRomanization != normalizedWordRomanization {
                    romanizationRows.append(line.romanization)
                }
            } else {
                romanizationRows.append(line.romanization.isEmpty ? wordRomanization : line.romanization)
            }
        }
        let translated: [(kind: LyricsAuxiliaryKind, text: String)] = translationText.isEmpty ? [] : [(.translation, translationText)]
        let romanized: [(kind: LyricsAuxiliaryKind, text: String)] = romanizationRows.filter { !$0.isEmpty }.map { (.romanization, $0) }
        return romanizationFirst ? romanized + translated : translated + romanized
    }

    func accessibilityText(for line: LyricLine, displayingInlineRomanization: Bool) -> String {
        let mainText: String = if displayingInlineRomanization, romanization {
            if let generated = line.generatedRomanization, !generated.isEmpty {
                generated.flatMap { [$0.sourceText, $0.romanized] }.joined(separator: ", ")
            } else {
                // Read the same source words that Core Text shapes.
                line.words.flatMap { word -> [String] in
                    let body = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let pronunciation = word.romanWord?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return [body, pronunciation].filter { !$0.isEmpty }
                }.joined(separator: ", ")
            }
        } else {
            line.text
        }
        return ([mainText] + auxiliaryText(for: line, displayingInlineRomanization: displayingInlineRomanization))
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    func resolvedFontSize(width: Double, height: Double) -> Double {
        let base = sizePreset?.pointSize(width: width, height: height) ?? fontSize
        return base.isFinite ? max(10, base) : 32
    }

    func validated() -> Self {
        var copy = self
        copy.fontSize = fontSize.isFinite
            ? (tabletTypography == nil ? min(52, max(24, fontSize)) : max(10, fontSize)) : 32
        copy.tracking = tracking.isFinite ? min(3, max(-1, tracking)) : 0
        copy.gradientWidth = gradientWidth.isFinite
            ? min(1, max(0, gradientWidth)) : AMLLMotionMetrics.wordFadeWidthInEms
        let minimumAnchor = immersiveLyrics == true ? ImmersiveLyricsLayout.focusAnchor : 0.2
        copy.anchor = anchor.isFinite
            ? (tabletTypography == nil ? min(0.7, max(minimumAnchor, anchor)) : min(0.92, max(0.08, anchor))) : 0.28
        copy.advance = advance.isFinite ? min(1, max(0, advance)) : 0.3
        copy.appleMusicAnimation = appleMusicAnimation?.validated()
        copy.lyricBlurLevel = lyricBlurLevel.map { LyricsAnimationBlur.level($0, isPad: false) }
        if var profiles = animationProfiles {
            profiles.amll = profiles.amll?.validated()
            profiles.appleMusic164 = profiles.appleMusic164?.validated()
            profiles[profiles.selected] = LyricsAnimationOptions(copy)
            copy.animationProfiles = profiles
        }
        copy.backgroundBlur = backgroundBlur.isFinite ? min(80, max(0, backgroundBlur)) : 40
        copy.flowingBackground = flowingBackground?.validated()
        copy.appleMusicBackground = appleMusicBackground?.validated()
        copy.horizontalPadding = horizontalPadding.map { $0.isFinite ? min(60, max(12, $0)) : 20 }
        copy.paragraphSpacing = paragraphSpacing.map { $0.isFinite ? min(60, max(0, $0)) : 0 }
        copy.auxiliaryScale = auxiliaryScale.map { $0.isFinite ? min(1, max(0.3, $0)) : 0.5 }
        copy.backgroundDimming = backgroundDimming.map { $0.isFinite ? min(0.8, max(0, $0)) : 0.16 }
        copy.artworkCornerRadius = artworkCornerRadius.map { $0.isFinite ? min(40, max(0, $0)) : 12 }
        return copy
    }
}

@MainActor @Observable
final class LyricsRenderPreferences {
    var profile: LyricsPresentationProfile {
        didSet {
            if !switchingProfile {
                persist()
            }
        }
    }

    var configuration: LyricsRenderConfiguration {
        didSet {
            guard !switchingProfile else { return }
            if profile == .custom {
                migratedCustomConfiguration = configuration.validated()
            }
            persist()
        }
    }

    private(set) var migratedCustomConfiguration: LyricsRenderConfiguration?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var switchingProfile = false
    private static let key = "lyrics.render.v2"
    private static let legacyKey = "lyrics.render.v1"
    private struct Stored: Codable {
        var version: Int
        var profile: LyricsPresentationProfile
        var configuration: LyricsRenderConfiguration
        var migratedCustomConfiguration: LyricsRenderConfiguration?
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        profile = .amll
        configuration = .amllDefault
        if let data = defaults.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.version == 2
        {
            profile = stored.profile
            if stored.profile == .amll {
                let baseline = LyricsRenderConfiguration.amllDefault
                configuration = stored.configuration.validated()
                migratedCustomConfiguration = stored.migratedCustomConfiguration?.validated()
                    ?? (stored.configuration == baseline ? nil : stored.configuration.validated())
            } else {
                configuration = stored.configuration.validated()
                migratedCustomConfiguration = configuration
            }
            return
        }
        guard let data = defaults.data(forKey: Self.legacyKey),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        // Fill newly added fields from defaults; retain settings written by the interrupted Plan 5 build.
        let values: [String: Any]
        if let version = object["version"] as? Int {
            guard version == 1, let stored = object["configuration"] as? [String: Any] else { return }
            values = stored
        } else {
            values = object
        }
        guard let baseline = try? JSONEncoder().encode(LyricsRenderConfiguration()),
              var merged = try? JSONSerialization.jsonObject(with: baseline) as? [String: Any] else { return }
        merged.merge(values) { _, saved in saved }
        if let mode = merged["credits"] as? String, ["visible", "preferred"].contains(mode) {
            merged["credits"] = LyricsRenderConfiguration.Credits.preferLyricAuthor.rawValue
        }
        if let mergedData = try? JSONSerialization.data(withJSONObject: merged),
           var decoded = try? JSONDecoder().decode(LyricsRenderConfiguration.self, from: mergedData)
        {
            // Preserve the previous values as an opt-in custom-layout backup.
            // Keep the existing compatibility profile active until the native
            // AMLL page has passed device sign-off; migration must not silently
            // change the user's page geometry.
            if values["gradientWidth"] != nil {
                decoded.gradientWidth /= max(1, decoded.fontSize)
            }
            migratedCustomConfiguration = decoded.validated()
            profile = .amll
            configuration = .amllDefault
            persist()
        }
    }

    func activate(_ newProfile: LyricsPresentationProfile) {
        guard newProfile != profile else { return }
        if profile == .custom {
            migratedCustomConfiguration = configuration.validated()
        }
        switchingProfile = true
        profile = newProfile
        configuration = switch newProfile {
        case .amll: .amllDefault
        case .custom: migratedCustomConfiguration ?? .init()
        }
        switchingProfile = false
        persist()
    }

    func restoreAMLLDefaults() {
        switchingProfile = true
        profile = .amll
        configuration = .amllDefault
        switchingProfile = false
        persist()
    }

    func restore(profile newProfile: LyricsPresentationProfile,
                 current: LyricsRenderConfiguration,
                 savedCustom: LyricsRenderConfiguration?) {
        switchingProfile = true
        profile = newProfile
        configuration = current.validated()
        migratedCustomConfiguration = savedCustom?.validated() ?? (newProfile == .custom ? current.validated() : nil)
        switchingProfile = false
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(Stored(version: 2, profile: profile,
                                                          configuration: configuration.validated(),
                                                          migratedCustomConfiguration: migratedCustomConfiguration)) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

struct LyricsCreditContent: Equatable {
    enum Kind: String { case lyricAuthor, songwriters }
    var kind: Kind
    var names: [String]
}

struct RenderQualityPolicy: Equatable, Sendable {
    var frameRate: Int
    var blur: Bool
    var emphasis: Bool
    static func resolve(maximumFPS: Int, reduceMotion: Bool) -> Self {
        Self(frameRate: reduceMotion ? 60 : max(60, min(120, maximumFPS)),
             blur: !reduceMotion, emphasis: !reduceMotion)
    }
}

struct AccessibilityLyricsSnapshot: Equatable {
    var current: [String]
    var previous: String?
    var next: String?
    var canSeek: Bool
}

struct LyricsViewport: Equatable {
    var width: Double
    var height: Double
    var offset: Double
}

@MainActor
protocol LyricsRendering: AnyObject {
    func resumeFollowing()
    func stop()
}

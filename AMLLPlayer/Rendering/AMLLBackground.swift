import SwiftUI

/// Once selected, each renderer keeps its context until the lyric page closes.
struct AMLLBackground: View {
    var artworkURL: URL?
    var active: Bool
    var blur: Double
    var mode: LyricsRenderConfiguration.BackgroundMode
    var color: LyricsRenderConfiguration.BackgroundColor = .sourceDefault
    var gradientEnd: LyricsRenderConfiguration.BackgroundColor = .sourceDefault
    var flowing: FlowingBackgroundConfiguration = .init()
    var apple: AppleMusicBackgroundConfiguration = .init()
    var nativeApple: NativeAppleMusicBackgroundConfiguration = .init()
    var lyricsVisible = true
    var playing = false
    var netEase = false
    var dimming: Double = 0
    /// Allow ordinary lyric Plus Lighter to include the Mesh surface. Pixel
    /// output remains opaque; immersive backgrounds retain their existing path.
    var meshForegroundBlending = false
    /// Presentation override; never writes the user's background preferences.
    var suppressBlur = false
    /// Optional frame-rate cap (e.g., 60 FPS in immersive mode to save GPU behind blurred/video layers).
    var preferredFramesPerSecond: Int? = nil

    var effectiveMeshBlur: Double { suppressBlur ? 0 : blur }
    var effectiveFlowingConfiguration: FlowingBackgroundConfiguration {
        var value = flowing
        if suppressBlur { value.blur = 0 }
        return value
    }

    private var effectiveApple: AppleMusicBackgroundConfiguration {
        var result = apple
        if suppressBlur { result.blur = 0 }
        return result
    }

    var body: some View {
        ZStack {
            if mode == .solid {
                color.swiftUIColor
            }
            if mode == .gradient {
                LinearGradient(colors: [color.swiftUIColor, gradientEnd.swiftUIColor], startPoint: .top, endPoint: .bottom)
            }
            if mode.isMesh {
                AMLLMeshBackground(artworkURL: artworkURL, active: active && mode.isMesh, blur: effectiveMeshBlur,
                                   colorMode: mode == .meshColorMode2 ? .colorMode2 : .original,
                                   seed: blendProbeSeed,
                                   allowsForegroundBlending: meshForegroundBlending,
                                   preferredFramesPerSecond: preferredFramesPerSecond)
            }
            if mode == .pixi {
                AMLLPixiBackground(artworkURL: artworkURL, active: active && mode == .pixi, blurEnabled: !suppressBlur,
                                   preferredFramesPerSecond: preferredFramesPerSecond)
            }
            if mode == .appleMusicNative {
                NativeAppleMusicBackground(url: artworkURL, active: active, settings: nativeApple,
                                           lyrics: lyricsVisible, playing: playing, netEase: netEase,
                                           suppressBlur: suppressBlur,
                                           allowsForegroundBlending: meshForegroundBlending,
                                           preferredFramesPerSecond: preferredFramesPerSecond)
            }
            if mode == .flowing {
                AppleMusicBackground(url: artworkURL, active: active, settings: effectiveApple,
                                     lyrics: lyricsVisible, playing: playing, netEase: netEase,
                                     allowsForegroundBlending: meshForegroundBlending)
            }
        }
        .overlay { Color.black.opacity(dimming) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var blendProbeSeed: UInt32? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--lyrics-blending-mesh-ui-testing") { return 0x626C656E }
        #endif
        return nil
    }
}

extension LyricsRenderConfiguration.BackgroundColor {
    var swiftUIColor: Color {
        func component(_ value: Double) -> Double {
            value.isFinite ? min(1, max(0, value)) : 17.0 / 255
        }
        return Color(.sRGB, red: component(red), green: component(green), blue: component(blue), opacity: 1)
    }
}

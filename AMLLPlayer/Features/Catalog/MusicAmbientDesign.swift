import CoreGraphics
import SwiftUI
import UIKit
import simd

/// Extracted OkLab + edge-color theme for seamless artwork-to-background fusion.
/// All values are immutable `Sendable` SIMD vectors so rendering modifiers stay Swift 6 safe.
struct MusicArtworkTheme: Sendable, Equatable {
    typealias RGB = SIMD3<Float>

    let primary: RGB
    let secondary: RGB
    let accent: RGB
    let shadow: RGB
    let bottomEdge: RGB
    let topEdge: RGB

    static let defaultTheme = MusicArtworkTheme(
        primary: RGB(0.76, 0.16, 0.28),
        secondary: RGB(0.32, 0.18, 0.56),
        accent: RGB(0.95, 0.34, 0.44),
        shadow: RGB(0.10, 0.05, 0.11),
        bottomEdge: RGB(0.26, 0.09, 0.18),
        topEdge: RGB(0.55, 0.14, 0.30)
    )

    static func extract(from image: CGImage) -> MusicArtworkTheme {
        let size = 48
        let bytesPerRow = size * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * size)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress,
                      width: size,
                      height: size,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: space,
                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drawn else { return .defaultTheme }

        let palette = ArtworkPalette(rgba: bytes)
        let bottomEdge = averageEdgeColor(bytes: bytes, width: size, rows: 39 ..< size) ?? palette.shadow
        let topEdge = averageEdgeColor(bytes: bytes, width: size, rows: 0 ..< 7) ?? palette.primary

        return MusicArtworkTheme(
            primary: clamped(palette.primary),
            secondary: clamped(palette.secondary),
            accent: clamped(palette.accent),
            shadow: clamped(palette.shadow),
            bottomEdge: clamped(bottomEdge),
            topEdge: clamped(topEdge)
        )
    }

    /// 9 colors for a 3×3 `MeshGradient` adapted to light or dark appearance.
    func meshColors(for colorScheme: ColorScheme) -> [Color] {
        if colorScheme == .dark {
            let topLeft = Self.color(Self.adaptDark(topEdge, minL: 0.18, maxL: 0.42))
            let topCenter = Self.color(Self.adaptDark(primary, minL: 0.20, maxL: 0.44))
            let topRight = Self.color(Self.adaptDark(accent, minL: 0.18, maxL: 0.40))

            let midLeft = Self.color(Self.adaptDark(secondary, minL: 0.14, maxL: 0.34))
            let midCenter = Self.color(Self.adaptDark(Self.mix(primary, bottomEdge, 0.42), minL: 0.14, maxL: 0.32))
            let midRight = Self.color(Self.adaptDark(Self.mix(accent, shadow, 0.45), minL: 0.12, maxL: 0.30))

            let darkFloor = RGB(0.03, 0.03, 0.04)
            let botLeft = Self.color(darkFloor)
            let botCenter = Self.color(darkFloor)
            let botRight = Self.color(darkFloor)
            return [topLeft, topCenter, topRight, midLeft, midCenter, midRight, botLeft, botCenter, botRight]
        } else {
            let white = RGB(0.99, 0.99, 1.0)
            let topLeft = Self.color(Self.adaptLight(topEdge, whiteMix: 0.76))
            let topCenter = Self.color(Self.adaptLight(primary, whiteMix: 0.78))
            let topRight = Self.color(Self.adaptLight(accent, whiteMix: 0.80))

            let midLeft = Self.color(Self.adaptLight(secondary, whiteMix: 0.84))
            let midCenter = Self.color(Self.adaptLight(Self.mix(primary, bottomEdge, 0.4), whiteMix: 0.85))
            let midRight = Self.color(Self.adaptLight(accent, whiteMix: 0.88))

            let botLeft = Color(uiColor: .systemBackground)
            let botCenter = Color(uiColor: .systemBackground)
            let botRight = Color(uiColor: .systemBackground)
            return [topLeft, topCenter, topRight, midLeft, midCenter, midRight, botLeft, botCenter, botRight]
        }
    }

    /// Deep saturated bottom melt color for full-bleed posters and artist hero portraits.
    func bottomBleedColor(for colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            return Self.color(Self.adaptDark(Self.mix(bottomEdge, shadow, 0.35), minL: 0.09, maxL: 0.24))
        }
        return Self.color(Self.adaptDark(Self.mix(bottomEdge, primary, 0.25), minL: 0.12, maxL: 0.32))
    }

    /// Page-surface color that sits seamlessly right beneath a full-bleed artist hero.
    func heroFloorColor(for colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            return Self.color(Self.mix(Self.adaptDark(bottomEdge, minL: 0.08, maxL: 0.20), RGB(0.03, 0.03, 0.04), 0.48))
        }
        return Self.color(Self.adaptLight(Self.mix(bottomEdge, primary, 0.30), whiteMix: 0.82))
    }

    /// Vibrant accent tint for play pills, shadows, and interactive glow rings.
    func accentGlow(for colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            return Self.color(Self.boostSaturation(Self.adaptDark(accent, minL: 0.38, maxL: 0.62), factor: 1.25))
        }
        return Self.color(Self.boostSaturation(Self.adaptDark(primary, minL: 0.28, maxL: 0.50), factor: 1.20))
    }

    /// Relative sRGB luminance of the RGB triple (`[0, 1]`).
    static func luminance(_ rgb: RGB) -> Float {
        0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
    }

    private static func averageEdgeColor(bytes: [UInt8], width: Int, rows: Range<Int>) -> RGB? {
        var sum = RGB.zero
        var totalWeight: Float = 0
        for row in rows {
            for col in 0 ..< width {
                let offset = (row * width + col) * 4
                let a = Float(bytes[offset + 3]) / 255.0
                guard a > 0.05 else { continue }
                let r = Float(bytes[offset]) / 255.0
                let g = Float(bytes[offset + 1]) / 255.0
                let b = Float(bytes[offset + 2]) / 255.0
                // Undo premultiplied alpha safely.
                let unpremul = RGB(min(1, r / a), min(1, g / a), min(1, b / a))
                let weight = a
                sum += unpremul * weight
                totalWeight += weight
            }
        }
        guard totalWeight > 0 else { return nil }
        return sum / totalWeight
    }

    private static func clamped(_ rgb: RGB) -> RGB {
        RGB(min(1, max(0, rgb.x)), min(1, max(0, rgb.y)), min(1, max(0, rgb.z)))
    }

    private static func mix(_ a: RGB, _ b: RGB, _ t: Float) -> RGB {
        clamped(a + (b - a) * t)
    }

    private static func boostSaturation(_ rgb: RGB, factor: Float) -> RGB {
        let l = luminance(rgb)
        return clamped(RGB(l, l, l) + (rgb - RGB(l, l, l)) * factor)
    }

    private static func adaptDark(_ rgb: RGB, minL: Float, maxL: Float) -> RGB {
        var color = boostSaturation(rgb, factor: 1.24)
        let lum = max(0.001, luminance(color))
        let targetLum = min(maxL, max(minL, lum))
        color = clamped(color * (targetLum / lum))
        return color
    }

    private static func adaptLight(_ rgb: RGB, whiteMix: Float) -> RGB {
        let vibrant = boostSaturation(rgb, factor: 1.32)
        return mix(vibrant, RGB(0.99, 0.99, 1.0), whiteMix)
    }

    private static func color(_ rgb: RGB) -> Color {
        Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }
}

@MainActor
final class MusicArtworkThemeCache {
    static let shared = MusicArtworkThemeCache()
    private var cache: [String: MusicArtworkTheme] = [:]
    private var order: [String] = []
    private let capacity = 32

    private init() {}

    func cached(for url: URL?) -> MusicArtworkTheme? {
        guard let key = url?.absoluteString else { return nil }
        return cache[key]
    }

    func theme(for url: URL?, image: UIImage? = nil) async -> MusicArtworkTheme {
        let key = url?.absoluteString
        if let key, let hit = cache[key] {
            order.removeAll { $0 == key }
            order.append(key)
            return hit
        }

        let resolvedCG: CGImage?
        if let cg = image?.cgImage {
            resolvedCG = cg
        } else if let url {
            let loaded = await CatalogImageCache.shared.image(url, pixels: 96)
            resolvedCG = loaded?.cgImage
        } else {
            resolvedCG = nil
        }

        guard let cg = resolvedCG, !Task.isCancelled else {
            return .defaultTheme
        }

        let extracted = await Task.detached(priority: .utility) {
            MusicArtworkTheme.extract(from: cg)
        }.value

        guard !Task.isCancelled else { return extracted }

        if let key {
            cache[key] = extracted
            order.removeAll { $0 == key }
            order.append(key)
            while order.count > capacity {
                let evicted = order.removeFirst()
                cache.removeValue(forKey: evicted)
            }
        }
        return extracted
    }
}

/// Adaptive full-bleed `MeshGradient` ambient aurora canvas that seamlessly fades into system background.
struct MusicAmbientCanvas: View {
    let theme: MusicArtworkTheme
    var height: CGFloat = 620
    var intensity: Double = 1.0
    var animated = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let restingPoints: [SIMD2<Float>] = [
        SIMD2(0.0, 0.0), SIMD2(0.5, 0.0), SIMD2(1.0, 0.0),
        SIMD2(0.0, 0.44), SIMD2(0.52, 0.40), SIMD2(1.0, 0.48),
        SIMD2(0.0, 1.0), SIMD2(0.5, 1.0), SIMD2(1.0, 1.0),
    ]

    var body: some View {
        ZStack(alignment: .top) {
            baseColor.ignoresSafeArea()

            if reduceTransparency {
                LinearGradient(
                    stops: [
                        .init(color: theme.accentGlow(for: colorScheme).opacity(colorScheme == .dark ? 0.20 * intensity : 0.10 * intensity), location: 0.0),
                        .init(color: theme.accentGlow(for: colorScheme).opacity(colorScheme == .dark ? 0.06 * intensity : 0.03 * intensity), location: 0.55),
                        .init(color: .clear, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: max(620, height))
                .ignoresSafeArea(edges: .top)
            } else {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: Self.restingPoints,
                    colors: theme.meshColors(for: colorScheme),
                    smoothsColors: true
                )
                .opacity(colorScheme == .dark ? min(1, 0.94 * intensity) : min(1, 0.96 * intensity))
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: .white.opacity(0.96), location: 0.24),
                            .init(color: .white.opacity(0.76), location: 0.44),
                            .init(color: .white.opacity(0.44), location: 0.62),
                            .init(color: .white.opacity(0.18), location: 0.78),
                            .init(color: .white.opacity(0.05), location: 0.90),
                            .init(color: .white.opacity(0.01), location: 0.96),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(height: max(620, height))
                .ignoresSafeArea(edges: .top)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: theme)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var baseColor: Color {
        if colorScheme == .dark {
            return Color(red: 0.03, green: 0.03, blue: 0.04)
        }
        return Color(uiColor: .systemBackground)
    }
}

/// Melts the lower portion of an album cover or artist portrait into a progressive blur + sampled bleed color,
/// or dissolves smoothly to clear alpha (`dissolvesToClear`) so full-bleed hero portraits merge seamlessly with zero boundary.
struct SeamlessArtworkBleed: View {
    let image: UIImage?
    var placeholderSymbol: String = "music.note"
    var theme: MusicArtworkTheme = .defaultTheme
    var bleedColor: Color
    var blurStart: CGFloat = 0.42
    var blurRadius: CGFloat = 26
    var parallaxOffsetX: CGFloat = 0
    var alignment: Alignment = .center
    var dissolvesToClear: Bool = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let oversizeW = size.width + abs(parallaxOffsetX) * 2 + 24
            ZStack {
                if !dissolvesToClear {
                    LinearGradient(
                        colors: [
                            theme.accentGlow(for: .dark).opacity(0.85),
                            bleedColor,
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                } else if image == nil {
                    LinearGradient(
                        stops: [
                            .init(color: theme.accentGlow(for: .dark).opacity(0.55), location: 0.0),
                            .init(color: theme.accentGlow(for: .dark).opacity(0.20), location: 0.6),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }

                if let image {
                    if dissolvesToClear {
                        // Layer 1: Crisp portrait fading cleanly to clear alpha before reaching hero bottom.
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: oversizeW, height: size.height, alignment: alignment)
                            .offset(x: parallaxOffsetX)
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .white, location: 0.0),
                                        .init(color: .white, location: 0.38),
                                        .init(color: .white.opacity(0.78), location: 0.54),
                                        .init(color: .white.opacity(0.24), location: 0.70),
                                        .init(color: .clear, location: 0.84),
                                        .init(color: .clear, location: 1.0),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .frame(width: size.width, height: size.height)
                            .clipped()

                        // Layer 2: Bell-curved blurred & saturated echo dissolving gently to transparent at bottom.
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: oversizeW * 1.12, height: size.height * 1.10, alignment: alignment)
                            .offset(x: parallaxOffsetX)
                            .saturation(1.25)
                            .blur(radius: max(blurRadius, 34), opaque: false)
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: .clear, location: 0.24),
                                        .init(color: .white.opacity(0.55), location: 0.44),
                                        .init(color: .white.opacity(0.95), location: 0.60),
                                        .init(color: .white.opacity(0.58), location: 0.78),
                                        .init(color: .white.opacity(0.16), location: 0.91),
                                        .init(color: .clear, location: 1.0),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .frame(width: size.width, height: size.height)
                            .clipped()
                    } else {
                        // Layer 1: Crisp hero artwork.
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: oversizeW, height: size.height, alignment: alignment)
                            .offset(x: parallaxOffsetX)
                            .clipped()

                        // Layer 2: Progressive blurred lower melt layer.
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: oversizeW * 1.08, height: size.height * 1.06, alignment: alignment)
                            .offset(x: parallaxOffsetX)
                            .saturation(1.22)
                            .blur(radius: blurRadius, opaque: false)
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: .clear, location: max(0.0, blurStart - 0.06)),
                                        .init(color: .white.opacity(0.45), location: min(0.95, blurStart + 0.16)),
                                        .init(color: .white.opacity(0.92), location: min(0.98, blurStart + 0.34)),
                                        .init(color: .white, location: 1.0),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                            .frame(width: size.width, height: size.height)
                            .clipped()
                    }
                } else {
                    Image(systemName: placeholderSymbol)
                        .font(.system(size: 72, weight: .light))
                        .foregroundStyle(.white.opacity(0.32))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, max(24, size.height * 0.18))
                }

                // Layer 3: Sampled bottom-edge color melt (omitted when dissolving straight onto ambient canvas).
                if !dissolvesToClear {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .clear, location: max(0.0, blurStart)),
                            .init(color: bleedColor.opacity(0.34), location: min(0.95, blurStart + 0.22)),
                            .init(color: bleedColor.opacity(0.76), location: min(0.98, blurStart + 0.42)),
                            .init(color: bleedColor, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

/// Groups adjacent Liquid Glass surfaces so iOS 26/27 morphs and fuses their fluid refraction.
struct MusicLiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

/// Tactile press button style inspired by Apple Fluid Interfaces (instant down response).
struct MusicTactilePressStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.965
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// Pure vertical scroll-reveal curve: cards entering from the bottom blur and slide upward into focus.
enum MusicCardScrollRevealCurve {
    struct State: Equatable, Sendable {
        let blurRadius: Double
        let offsetY: Double
        let scale: Double
        let opacity: Double
    }

    static func evaluate(phase: Double, reduceMotion: Bool) -> State {
        let clamped = max(-1.0, min(1.0, phase))
        if clamped > 0 {
            let eased = clamped * clamped * (3.0 - 2.0 * clamped)
            if reduceMotion {
                return State(blurRadius: 0, offsetY: 0, scale: 1.0, opacity: 1.0 - eased * 0.25)
            }
            return State(
                blurRadius: eased * 10.0,
                offsetY: eased * 38.0,
                scale: 1.0 - eased * 0.055,
                opacity: 1.0 - eased * 0.62
            )
        } else if clamped < 0 {
            let exit = min(1.0, abs(clamped))
            if reduceMotion {
                return State(blurRadius: 0, offsetY: 0, scale: 1.0, opacity: 1.0 - exit * 0.12)
            }
            return State(
                blurRadius: exit * 2.5,
                offsetY: 0,
                scale: 1.0 - exit * 0.02,
                opacity: 1.0 - exit * 0.16
            )
        }
        return State(blurRadius: 0, offsetY: 0, scale: 1.0, opacity: 1.0)
    }
}

struct MusicScrollBlurRevealModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let motionDisabled = reduceMotion
        content.scrollTransition(.interactive(timingCurve: .easeOut), axis: .vertical) { view, phase in
            let state = MusicCardScrollRevealCurve.evaluate(phase: phase.value, reduceMotion: motionDisabled)
            return view
                .blur(radius: state.blurRadius)
                .offset(y: state.offsetY)
                .scaleEffect(state.scale)
                .opacity(state.opacity)
        }
    }
}

extension View {
    func musicScrollBlurReveal() -> some View {
        modifier(MusicScrollBlurRevealModifier())
    }

    /// Suppresses iOS 26/27 automatic frosted scroll-edge pocket bars at the top of borderless pages.
    @ViewBuilder
    func musicHideTopScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }

    /// Removes SwiftUI's built-in navigation bar chrome for fully custom borderless floating headers.
    func musicBorderlessNavigation() -> some View {
        toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
            .toolbarTitleDisplayMode(.inline)
    }
}

/// Re-enables UIKit's native interactive edge-swipe-back gesture when SwiftUI hides the navigation bar.
struct MusicInteractivePopEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context _: Context) -> PopEnablerController {
        PopEnablerController()
    }

    func updateUIViewController(_ uiViewController: PopEnablerController, context _: Context) {
        uiViewController.enablePopGesture()
    }

    @MainActor
    final class PopEnablerController: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            enablePopGesture()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            enablePopGesture()
        }

        func enablePopGesture() {
            guard let nav = navigationController else { return }
            nav.interactivePopGestureRecognizer?.isEnabled = true
            nav.interactivePopGestureRecognizer?.delegate = nil
        }
    }
}

/// Native `UISearchTextField` embedded cleanly inside a borderless Liquid Glass capsule without any SwiftUI nav bar.
/// Preserves native `XCUIElement.ElementType.searchField` accessibility for UI tests.
struct MusicLiquidGlassSearchField: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var prompt: String
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UISearchTextField {
        let field = UISearchTextField(frame: .zero)
        field.delegate = context.coordinator
        field.placeholder = prompt
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.background = nil
        field.clearButtonMode = .whileEditing
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.leftView = nil
        field.leftViewMode = .never
        field.font = UIFont.preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = .label
        field.tintColor = UIColor(named: "MusicAccent") ?? .systemPink
        field.addTarget(context.coordinator, action: #selector(Coordinator.textDidChange(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UISearchTextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text {
            field.text = text
        }
        if field.placeholder != prompt {
            field.placeholder = prompt
        }
        if isFocused, !field.isFirstResponder {
            Task { @MainActor [weak field] in
                if let field, field.window != nil, !field.isFirstResponder {
                    field.becomeFirstResponder()
                }
            }
        } else if !isFocused, field.isFirstResponder {
            Task { @MainActor [weak field] in
                if let field, field.isFirstResponder {
                    field.resignFirstResponder()
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: MusicLiquidGlassSearchField

        init(_ parent: MusicLiquidGlassSearchField) {
            self.parent = parent
        }

        @objc func textDidChange(_ sender: UITextField) {
            let next = sender.text ?? ""
            if parent.text != next {
                parent.text = next
            }
        }

        func textFieldDidBeginEditing(_: UITextField) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textFieldDidEndEditing(_: UITextField) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            textField.resignFirstResponder()
            return true
        }
    }
}

/// Pure typography specification helper for Apple Music style artist display headers.
enum ArtistDisplayTypography {
    struct Spec: Equatable, Sendable {
        let usesExpandedWidth: Bool
        let tracking: CGFloat
        let isHeavy: Bool
        let isCJK: Bool
    }

    static func spec(for name: String, baseSize: CGFloat) -> Spec {
        let scalars = name.unicodeScalars.filter { !$0.properties.isWhitespace }
        let cjkCount = scalars.filter { isCJK($0) }.count
        let predominantlyCJK = !scalars.isEmpty && Double(cjkCount) / Double(scalars.count) >= 0.35
        if predominantlyCJK {
            return Spec(
                usesExpandedWidth: false,
                tracking: -baseSize * 0.015,
                isHeavy: false,
                isCJK: true
            )
        }
        return Spec(
            usesExpandedWidth: true,
            tracking: -baseSize * 0.028,
            isHeavy: true,
            isCJK: false
        )
    }

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return (0x4E00 ... 0x9FFF).contains(v)
            || (0x3400 ... 0x4DBF).contains(v)
            || (0x3040 ... 0x30FF).contains(v)
            || (0xAC00 ... 0xD7AF).contains(v)
            || (0x20000 ... 0x2A6DF).contains(v)
    }
}

/// Apple Music style artist display title: SF Pro Expanded Heavy for Latin names, balanced bold for CJK,
/// staggered blur-spring entrance, and a subtle one-shot specular liquid shimmer sweep.
struct ArtistDisplayNameView: View {
    let name: String
    var baseSize: CGFloat = 44
    var alignment: TextAlignment = .leading
    var foreground: Color = .white

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var appeared = false
    @State private var shimmerProgress: CGFloat = -0.6

    var body: some View {
        let spec = ArtistDisplayTypography.spec(for: name, baseSize: baseSize)
        let font = displayFont(spec: spec)
        let words = segments(for: name)

        Group {
            if reduceMotion || typeSize.isAccessibilitySize || words.count <= 1 {
                styledText(name, font: font, spec: spec)
                    .offset(y: appeared || reduceMotion ? 0 : 14)
                    .opacity(appeared || reduceMotion ? 1 : 0)
                    .blur(radius: appeared || reduceMotion ? 0 : 5)
                    .animation(reduceMotion ? nil : .spring(response: 0.56, dampingFraction: 0.84), value: appeared)
            } else {
                // Keep natural wrapping with staggered line/word reveal feel.
                HStack(alignment: .firstTextBaseline, spacing: spec.isCJK ? 0 : baseSize * 0.24) {
                    ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                        styledText(word, font: font, spec: spec)
                            .offset(y: appeared ? 0 : 18)
                            .opacity(appeared ? 1 : 0)
                            .blur(radius: appeared ? 0 : 6)
                            .animation(
                                .spring(response: 0.54, dampingFraction: 0.84).delay(Double(index) * 0.045),
                                value: appeared
                            )
                    }
                }
                .minimumScaleFactor(0.58)
                .lineLimit(2)
            }
        }
        .overlay {
            if !reduceMotion {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .white.opacity(0.62), location: 0.5),
                            .init(color: .clear, location: 1.0),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: max(80, w * 0.42))
                    .offset(x: shimmerProgress * (w + 120))
                    .blendMode(.plusLighter)
                }
                .mask {
                    styledText(name, font: font, spec: spec)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isHeader)
        .onAppear {
            guard !appeared else { return }
            if reduceMotion {
                appeared = true
                return
            }
            withAnimation {
                appeared = true
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.95)) {
                    shimmerProgress = 1.25
                }
            }
        }
    }

    private func displayFont(spec: ArtistDisplayTypography.Spec) -> Font {
        let base = Font.system(size: baseSize, weight: spec.isHeavy ? .heavy : .bold, design: .default)
        return spec.usesExpandedWidth ? base.width(.expanded) : base
    }

    private func styledText(_ text: String, font: Font, spec: ArtistDisplayTypography.Spec) -> some View {
        Text(text)
            .font(font)
            .tracking(spec.tracking)
            .foregroundStyle(foreground)
            .multilineTextAlignment(alignment)
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 1.0 : 0.62)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }

    private func segments(for text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        if parts.count >= 2 && parts.count <= 4 && trimmed.count <= 22 {
            return parts
        }
        return [trimmed]
    }
}

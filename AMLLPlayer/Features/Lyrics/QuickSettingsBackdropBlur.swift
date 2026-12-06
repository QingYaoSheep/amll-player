import CoreGraphics
import SwiftUI

/// Layout geometry for the Control Center style quick-settings system backdrop.
/// Keeps full blur strength behind the panel while feathering smoothly upward above it.
struct QuickSettingsBackdropBlurGeometry: Equatable, Sendable {
    static let defaultBlurRadius: CGFloat = 26
    static let defaultFadeHeight: CGFloat = 84
    static let defaultDimmingOpacity: Double = 0.20

    let width: CGFloat
    let panelHeight: CGFloat
    let effectiveFadeHeight: CGFloat
    let blurRadius: CGFloat
    let dimmingOpacity: Double

    init(
        width: CGFloat,
        panelHeight: CGFloat,
        availableAbove: CGFloat,
        blurRadius: CGFloat = defaultBlurRadius,
        fadeHeight: CGFloat = defaultFadeHeight,
        dimmingOpacity: Double = defaultDimmingOpacity
    ) {
        let safeWidth = width.isFinite ? max(0, width) : 0
        let safePanelHeight = panelHeight.isFinite ? max(0, panelHeight) : 0
        let safeAvailableAbove = availableAbove.isFinite ? max(0, availableAbove) : 0
        let safeFadeHeight = fadeHeight.isFinite ? max(0, fadeHeight) : 0
        let safeBlurRadius = blurRadius.isFinite ? max(0, blurRadius) : 0
        let safeDimmingOpacity = dimmingOpacity.isFinite ? min(1, max(0, dimmingOpacity)) : 0

        self.width = safeWidth
        self.panelHeight = safePanelHeight
        self.effectiveFadeHeight = min(safeFadeHeight, safeAvailableAbove)
        self.blurRadius = safeBlurRadius
        self.dimmingOpacity = safeDimmingOpacity
    }

    var totalHeight: CGFloat {
        panelHeight + effectiveFadeHeight
    }

    var profile: ImmersiveBackgroundBlurProfile {
        ImmersiveBackgroundBlurProfile(
            frame: CGRect(x: 0, y: 0, width: width, height: totalHeight),
            fullStrengthY: effectiveFadeHeight
        )
    }

    func dimmingStops(samples: Int = 16) -> [(location: Double, opacity: Double)] {
        guard totalHeight > 0 else {
            return [(0, 0), (1, 0)]
        }
        guard effectiveFadeHeight > 0 else {
            return [(0, dimmingOpacity), (1, dimmingOpacity)]
        }

        let count = max(1, samples)
        let activeProfile = profile
        var stops: [(location: Double, opacity: Double)] = []
        stops.reserveCapacity(count + 2)

        for index in 0 ... count {
            let t = Double(index) / Double(count)
            let y = CGFloat(t) * effectiveFadeHeight
            let location = min(1, max(0, Double(y / totalHeight)))
            let strength = Double(activeProfile.strength(at: y))
            stops.append((location, dimmingOpacity * strength))
        }

        if effectiveFadeHeight < totalHeight {
            stops.append((1.0, dimmingOpacity))
        }
        return stops
    }
}

/// Bridges `ImmersiveBackdropBlurView` so quick settings reuse the exact same system
/// `CABackdropLayer` variable-blur & fallback stack as immersive lyrics.
struct QuickSettingsBackdropBlurView: UIViewRepresentable {
    let geometry: QuickSettingsBackdropBlurGeometry
    let hidden: Bool

    func makeUIView(context _: Context) -> ImmersiveBackdropBlurView {
        ImmersiveBackdropBlurView()
    }

    func updateUIView(_ uiView: ImmersiveBackdropBlurView, context _: Context) {
        uiView.configure(
            profile: geometry.profile,
            radius: geometry.blurRadius,
            topFeatherLength: 0,
            opacity: 1.0,
            clearThroughY: 0,
            hidden: hidden || geometry.totalHeight <= 0 || geometry.width <= 0
        )
    }
}

struct QuickSettingsControlCenterBackdrop: View {
    let geometry: QuickSettingsBackdropBlurGeometry
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency {
                VStack(spacing: 0) {
                    Color.clear.frame(height: geometry.effectiveFadeHeight)
                    Color(uiColor: .secondarySystemBackground).frame(height: geometry.panelHeight)
                }
            } else {
                ZStack {
                    QuickSettingsBackdropBlurView(geometry: geometry, hidden: false)
                    LinearGradient(
                        stops: geometry.dimmingStops().map {
                            Gradient.Stop(color: .black.opacity($0.opacity), location: $0.location)
                        },
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
        .frame(width: geometry.width, height: geometry.totalHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

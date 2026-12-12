import CoreGraphics
import SwiftUI

/// Layout geometry for the Control Center style quick-settings system backdrop.
/// Keeps soft blur behind the lower half of the backdrop while feathering smoothly
/// from its vertical midpoint up to zero right at the top boundary.
struct QuickSettingsBackdropBlurGeometry: Equatable, Sendable {
    static let defaultBlurRadius: CGFloat = 14
    static let defaultTopExtension: CGFloat = 140
    static let defaultDimmingOpacity: Double = 0.14

    let width: CGFloat
    let panelHeight: CGFloat
    let effectiveTopExtension: CGFloat
    let blurRadius: CGFloat
    let dimmingOpacity: Double

    init(
        width: CGFloat,
        panelHeight: CGFloat,
        availableAbove: CGFloat,
        blurRadius: CGFloat = defaultBlurRadius,
        topExtension: CGFloat = defaultTopExtension,
        dimmingOpacity: Double = defaultDimmingOpacity
    ) {
        let safeWidth = width.isFinite ? max(0, width) : 0
        let safePanelHeight = panelHeight.isFinite ? max(0, panelHeight) : 0
        let safeAvailableAbove = availableAbove.isFinite ? max(0, availableAbove) : 0
        let safeTopExtension = topExtension.isFinite ? max(0, topExtension) : 0
        let safeBlurRadius = blurRadius.isFinite ? max(0, blurRadius) : 0
        let safeDimmingOpacity = dimmingOpacity.isFinite ? min(1, max(0, dimmingOpacity)) : 0

        self.width = safeWidth
        self.panelHeight = safePanelHeight
        self.effectiveTopExtension = min(safeTopExtension, safeAvailableAbove)
        self.blurRadius = safeBlurRadius
        self.dimmingOpacity = safeDimmingOpacity
    }

    var totalHeight: CGFloat {
        panelHeight + effectiveTopExtension
    }

    var fadeHeight: CGFloat {
        totalHeight * 0.5
    }

    var controlsTopFadeHeight: CGFloat {
        effectiveTopExtension
    }

    var profile: ImmersiveBackgroundBlurProfile {
        ImmersiveBackgroundBlurProfile(
            frame: CGRect(x: 0, y: 0, width: width, height: totalHeight),
            fullStrengthY: fadeHeight
        )
    }

    func dimmingStops(samples: Int = 24) -> [(location: Double, opacity: Double)] {
        guard totalHeight > 0 else {
            return [(0, 0), (1, 0)]
        }
        guard fadeHeight > 0 else {
            return [(0, dimmingOpacity), (1, dimmingOpacity)]
        }

        let count = max(1, samples)
        let activeProfile = profile
        var stops: [(location: Double, opacity: Double)] = []
        stops.reserveCapacity(count + 2)

        for index in 0 ... count {
            let t = Double(index) / Double(count)
            let y = CGFloat(t) * fadeHeight
            let location = min(1, max(0, Double(y / totalHeight)))
            let strength = Double(activeProfile.strength(at: y))
            stops.append((location, dimmingOpacity * strength))
        }

        if fadeHeight < totalHeight {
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
                    Color.clear.frame(height: geometry.effectiveTopExtension)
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

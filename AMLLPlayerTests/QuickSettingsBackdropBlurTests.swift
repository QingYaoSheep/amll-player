@testable import AMLLPlayer
import XCTest

@MainActor final class QuickSettingsBackdropBlurTests: XCTestCase {
    func testGeometryFeathersFromVerticalMidpointToZeroAtTopEdge() {
        let geometry = QuickSettingsBackdropBlurGeometry(
            width: 393,
            panelHeight: 500,
            availableAbove: 300
        )

        XCTAssertEqual(geometry.blurRadius, 14, accuracy: 0.001)
        XCTAssertEqual(geometry.effectiveTopExtension, 140, accuracy: 0.001)
        XCTAssertEqual(geometry.controlsTopFadeHeight, 140, accuracy: 0.001)
        XCTAssertEqual(geometry.dimmingOpacity, 0.14, accuracy: 0.001)
        XCTAssertEqual(geometry.totalHeight, 640, accuracy: 0.001)
        XCTAssertEqual(geometry.fadeHeight, 320, accuracy: 0.001)

        let profile = geometry.profile
        XCTAssertEqual(profile.frame, CGRect(x: 0, y: 0, width: 393, height: 640))
        XCTAssertEqual(profile.fullStrengthY, 320, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 0), 0, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 160), 0.5, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 320), 1, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 640), 1, accuracy: 0.001)

        let stops = geometry.dimmingStops()
        XCTAssertEqual(stops.first?.location ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(stops.first?.opacity ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(stops.last?.location ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(stops.last?.opacity ?? -1, 0.14, accuracy: 0.0001)
        let midpointStop = stops.first { abs($0.location - 0.5) < 0.001 }
        XCTAssertEqual(midpointStop?.opacity ?? -1, 0.14, accuracy: 0.001)
    }

    func testGeometryClampsTopExtensionWhenAvailableSpaceAboveIsSmall() {
        let geometry = QuickSettingsBackdropBlurGeometry(
            width: 852,
            panelHeight: 320,
            availableAbove: 40
        )

        XCTAssertEqual(geometry.effectiveTopExtension, 40, accuracy: 0.001)
        XCTAssertEqual(geometry.controlsTopFadeHeight, 40, accuracy: 0.001)
        XCTAssertEqual(geometry.totalHeight, 360, accuracy: 0.001)
        XCTAssertEqual(geometry.fadeHeight, 180, accuracy: 0.001)
        XCTAssertEqual(geometry.profile.strength(at: 0), 0, accuracy: 0.001)
        XCTAssertEqual(geometry.profile.strength(at: 180), 1, accuracy: 0.001)
    }

    func testImmersiveBackdropViewAcceptsQuickSettingsProfileAndHidesWhenDisabled() {
        let geometry = QuickSettingsBackdropBlurGeometry(
            width: 393,
            panelHeight: 480,
            availableAbove: 200
        )
        let view = ImmersiveBackdropBlurView()

        view.configure(
            profile: geometry.profile,
            radius: geometry.blurRadius,
            topFeatherLength: 0,
            opacity: 1.0,
            clearThroughY: 0,
            hidden: false
        )
        XCTAssertFalse(view.isHidden)
        XCTAssertEqual(view.currentProfile, geometry.profile)

        view.configure(
            profile: geometry.profile,
            radius: geometry.blurRadius,
            topFeatherLength: 0,
            opacity: 1.0,
            clearThroughY: 0,
            hidden: true
        )
        XCTAssertTrue(view.isHidden)
    }
}

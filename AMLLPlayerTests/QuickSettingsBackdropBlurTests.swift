@testable import AMLLPlayer
import XCTest

@MainActor final class QuickSettingsBackdropBlurTests: XCTestCase {
    func testGeometryFeathersAbovePanelAndHoldsFullBlurAcrossPanelHeight() {
        let geometry = QuickSettingsBackdropBlurGeometry(
            width: 393,
            panelHeight: 510,
            availableAbove: 300
        )

        XCTAssertEqual(geometry.blurRadius, 26, accuracy: 0.001)
        XCTAssertEqual(geometry.effectiveFadeHeight, 84, accuracy: 0.001)
        XCTAssertEqual(geometry.dimmingOpacity, 0.20, accuracy: 0.001)
        XCTAssertEqual(geometry.totalHeight, 594, accuracy: 0.001)

        let profile = geometry.profile
        XCTAssertEqual(profile.frame, CGRect(x: 0, y: 0, width: 393, height: 594))
        XCTAssertEqual(profile.fullStrengthY, 84, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 0), 0, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 42), 0.5, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 84), 1, accuracy: 0.001)
        XCTAssertEqual(profile.strength(at: 594), 1, accuracy: 0.001)

        let stops = geometry.dimmingStops()
        XCTAssertEqual(stops.first?.location ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(stops.first?.opacity ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(stops.last?.location ?? -1, 1, accuracy: 0.0001)
        XCTAssertEqual(stops.last?.opacity ?? -1, 0.20, accuracy: 0.0001)
        let junctionStop = stops.first { abs($0.location - Double(84.0 / 594.0)) < 0.001 }
        XCTAssertEqual(junctionStop?.opacity ?? -1, 0.20, accuracy: 0.001)
    }

    func testGeometryClampsFadeHeightWhenAvailableSpaceAboveIsSmall() {
        let geometry = QuickSettingsBackdropBlurGeometry(
            width: 852,
            panelHeight: 320,
            availableAbove: 40
        )

        XCTAssertEqual(geometry.effectiveFadeHeight, 40, accuracy: 0.001)
        XCTAssertEqual(geometry.totalHeight, 360, accuracy: 0.001)
        XCTAssertEqual(geometry.profile.strength(at: 0), 0, accuracy: 0.001)
        XCTAssertEqual(geometry.profile.strength(at: 40), 1, accuracy: 0.001)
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

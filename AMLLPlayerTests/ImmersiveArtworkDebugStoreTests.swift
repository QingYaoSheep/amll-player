@testable import AMLLPlayer
import XCTest

@MainActor final class ImmersiveArtworkDebugStoreTests: XCTestCase {
    func testButtonVisibilityPersistsWithoutChangingLayerCalibration() throws {
        let suite = "artwork-debug-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ImmersiveArtworkDebugStore(defaults: defaults)
        XCTAssertEqual(store.configuration, .calibratedDefault)
        XCTAssertTrue(store.showsButton, "Existing installations retain the visible button")
        store.configuration[.transition].y = 36
        store.configuration.blurRadius = 48
        let tuning = store.configuration
        store.showsButton = false
        let restored = ImmersiveArtworkDebugStore(defaults: defaults)
        XCTAssertFalse(restored.showsButton)
        XCTAssertEqual(restored.configuration, tuning)
        restored.reset()
        XCTAssertEqual(restored.configuration, .calibratedDefault)
        XCTAssertFalse(restored.showsButton, "Resetting layers must not change the user's button preference")
        restored.showsButton = true
        XCTAssertTrue(ImmersiveArtworkDebugStore(defaults: defaults).showsButton)
    }

    func testApprovedDefaultMatchesTheProvidedCalibration() throws {
        let expected = Data(#"{"blurRadius":16,"layers":{"background":{"enabled":true,"height":1,"opacity":1,"width":1,"x":0,"y":0},"bottomFade":{"enabled":false,"height":0.17,"opacity":1,"width":1,"x":0,"y":-224},"dimming":{"enabled":true,"height":1,"opacity":0.18,"width":1,"x":0,"y":0},"reflection":{"enabled":true,"height":0.78,"opacity":1,"width":1,"x":0,"y":-30},"transition":{"enabled":true,"height":1.6,"opacity":1,"width":1,"x":0,"y":184},"video":{"enabled":true,"height":1,"opacity":1,"width":1,"x":0,"y":0}},"order":["transition","reflection","bottomFade","video","dimming","background"],"topFeatherLength":0}"#.utf8)
        XCTAssertEqual(
            ImmersiveArtworkDebugConfiguration.calibratedDefault,
            try JSONDecoder().decode(ImmersiveArtworkDebugConfiguration.self, from: expected)
        )
    }

    func testUpgradeReplacesThePreviousPresetAndEnablesCustomReflection() throws {
        let suite = "artwork-upgrade-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "AMLL.temporaryImmersiveLayerTuning.v1"
        var old = ImmersiveArtworkDebugConfiguration.calibratedDefault
        old.blurRadius = 12
        old.topFeatherLength = 66
        old[.dimming].opacity = 0
        old[.bottomFade] = .init(enabled: false, y: -119, height: 0.14)
        old[.reflection] = .init(y: -53, height: 0.6)
        old[.transition] = .init(y: 206, height: 2, opacity: 0.99)
        defaults.set(try JSONEncoder().encode(old), forKey: key)
        XCTAssertEqual(ImmersiveArtworkDebugStore(defaults: defaults).configuration, .calibratedDefault)

        var previousDecoupled = ImmersiveArtworkDebugConfiguration.calibratedDefault
        previousDecoupled.blurRadius = 10
        previousDecoupled.topFeatherLength = 80
        previousDecoupled[.dimming].opacity = 0.12
        previousDecoupled[.bottomFade] = .init(enabled: false, y: -224, height: 0.17)
        previousDecoupled[.reflection] = .init(y: -78, height: 0.41000000000000003, opacity: 0.9400000000000001)
        previousDecoupled[.transition] = .init(y: 0, height: 0.88)
        defaults.set(try JSONEncoder().encode(previousDecoupled), forKey: key)
        XCTAssertEqual(ImmersiveArtworkDebugStore(defaults: defaults).configuration, .calibratedDefault)

        var legacyCoupled = previousDecoupled
        legacyCoupled[.transition] = .init(y: 174, height: 2)
        defaults.set(try JSONEncoder().encode(legacyCoupled), forKey: key)
        XCTAssertEqual(ImmersiveArtworkDebugStore(defaults: defaults).configuration, .calibratedDefault)

        old[.reflection].enabled = false
        old[.reflection].y = -40
        defaults.set(try JSONEncoder().encode(old), forKey: key)
        let custom = ImmersiveArtworkDebugStore(defaults: defaults).configuration
        XCTAssertTrue(custom[.reflection].enabled)
        XCTAssertEqual(custom[.reflection].y, -40)
        XCTAssertEqual(custom.blurRadius, 12)
    }
}

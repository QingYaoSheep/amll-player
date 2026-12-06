@testable import AMLLPlayer
import SwiftUI
import XCTest

@MainActor final class AppHapticsTests: XCTestCase {
    func testFeedbackIsEnabledByDefaultAndRespectsPreferenceAndForeground() throws {
        let suite = "app-haptics-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var active = true
        var events: [AppHaptics.Event] = []
        let haptics = AppHaptics(defaults: defaults, isActive: { active }, emit: { events.append($0) })

        haptics.play(.success)
        defaults.set(false, forKey: AppHaptics.preferenceKey)
        haptics.play(.selection)
        defaults.set(true, forKey: AppHaptics.preferenceKey)
        active = false
        haptics.play(.roomActivity)
        active = true
        haptics.play(.roomActivity)
        haptics.play(.controlTap)

        XCTAssertEqual(events, [.success, .roomActivity, .controlTap])
    }

    func testSwitchOnlyPulsesForChangedWritesAndFollowsTheNewPreference() throws {
        let suite = "app-haptics-toggle-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var events: [AppHaptics.Event] = []
        let haptics = AppHaptics(defaults: defaults, isActive: { true }, emit: { events.append($0) })
        let toggle = Binding(get: { haptics.isEnabled }, set: { defaults.set($0, forKey: AppHaptics.preferenceKey) })
            .hapticSelection(using: haptics)

        toggle.wrappedValue = true
        toggle.wrappedValue = false
        XCTAssertFalse(haptics.isEnabled)
        XCTAssertTrue(events.isEmpty)
        toggle.wrappedValue = true
        XCTAssertTrue(haptics.isEnabled)
        XCTAssertEqual(events, [.selection])
    }

    func testControlTapBindingPulsesLightImpactOnChangedWritesOnly() {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: AppHaptics.preferenceKey)
        defaults.set(true, forKey: AppHaptics.preferenceKey)
        defer {
            if let original { defaults.set(original, forKey: AppHaptics.preferenceKey) }
            else { defaults.removeObject(forKey: AppHaptics.preferenceKey) }
        }

        var value = false
        var events: [AppHaptics.Event] = []
        let haptics = AppHaptics(defaults: defaults, isActive: { true }, emit: { events.append($0) })
        let binding = Binding(get: { value }, set: { value = $0 }).hapticControlTap(using: haptics)

        binding.wrappedValue = false
        XCTAssertTrue(events.isEmpty)
        binding.wrappedValue = true
        binding.wrappedValue = false
        XCTAssertEqual(events, [.controlTap, .controlTap])
    }
}

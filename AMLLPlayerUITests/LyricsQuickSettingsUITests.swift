import XCTest
import UIKit

final class LyricsQuickSettingsUITests: XCTestCase {
    @MainActor func testFineAnimationStylesSaveIndependentOptionsAndKeepLyricsPage() {
        let app = lyricsApp()
        app.launchArguments += ["--quick-settings-preferences-suite", "quick-settings-ui-animation-style-" + UUID().uuidString]
        func revealSetting(_ element: XCUIElement, towardTop: Bool = false) {
            // The accessibility frame must be inside the unobscured viewport.
            func fullyVisible() -> Bool {
                guard element.exists, element.isHittable else { return false }
                let frame = element.frame
                return frame.minY >= app.frame.minY + 140 && frame.maxY <= app.frame.maxY - 100
            }
            for _ in 0 ..< 14 {
                if fullyVisible() { break }
                let above = element.exists && element.frame.minY < app.frame.minY + 140
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                let end = start.withOffset(CGVector(dx: 0, dy: above || (!element.exists && towardTop) ? 180 : -180))
                start.press(forDuration: 0.05, thenDragTo: end)
            }
            XCTAssertTrue(fullyVisible(), element.debugDescription)
        }
        func openAnimationSettings() {
            app.launch()
            XCTAssertTrue(app.buttons["musicSourceMenu"].waitForExistence(timeout: 15))
            app.buttons["musicSourceMenu"].tap()
            XCTAssertTrue(app.buttons["openSettings"].waitForExistence(timeout: 3))
            app.buttons["openSettings"].tap()
            let appearance = app.buttons["lyricsAppearanceSettingsLink"]
            XCTAssertTrue(appearance.waitForExistence(timeout: 4))
            appearance.tap()
            let fine = app.buttons["lyricsAnimationSettings"]
            for _ in 0 ..< 8 where !fine.isHittable { app.swipeUp() }
            XCTAssertTrue(fine.isHittable)
            fine.tap()
        }
        func select(_ name: String) {
            let style = app.buttons["lyricsAnimationStyle"]
            revealSetting(style, towardTop: true)
            style.tap()
            app.buttons[name].firstMatch.tap()
        }
        openAnimationSettings()
        XCTAssertFalse(app.buttons["blossomPreset"].exists)
        select("Apple Music")
        XCTAssertTrue(app.buttons["blossomPreset"].exists)
        app.buttons["blossomPreset"].tap()
        app.buttons["26.4"].firstMatch.tap()
        XCTAssertEqual(app.buttons["blossom.background"].value as? String, "26")
        XCTAssertEqual(app.buttons["blossom.scale"].value as? String, "26.4")
        let selection = app.buttons["blossom.selection"]
        revealSetting(selection)
        XCTAssertEqual(selection.value as? String, "27")
        let maximum = app.steppers["blossom.maximum"]
        XCTAssertTrue(maximum.exists)
        XCTAssertFalse(maximum.isEnabled)
        selection.tap()
        app.buttons["16.4 advance"].firstMatch.tap()
        XCTAssertTrue(maximum.isEnabled)
        maximum.buttons["blossom.maximum-Increment"].tap()
        XCTAssertEqual(maximum.value as? String, "3")
        revealSetting(app.buttons["blossomPreset"], towardTop: true)
        XCTAssertEqual(app.buttons["blossomPreset"].value as? String, "Custom")
        capture(app, name: "Lyrics-animation-version-controls")
        let scale = app.switches["animationStyleScale"]
        revealSetting(scale)
        scale.tap()
        let scaleDisabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '0'"), object: scale)
        XCTAssertEqual(XCTWaiter.wait(for: [scaleDisabled], timeout: 3), .completed)
        select("AMLL")
        revealSetting(scale)
        XCTAssertEqual(scale.value as? String, "1")
        select("Apple Music")
        revealSetting(scale)
        XCTAssertEqual(scale.value as? String, "0")
        capture(app, name: "Lyrics-fine-animation-style")
        app.navigationBars["Fine Animation Controls"].buttons["BackButton"].tap()
        XCTAssertTrue(app.navigationBars.buttons["BackButton"].firstMatch.waitForExistence(timeout: 3))
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.buttons["BackButton"].firstMatch.waitForExistence(timeout: 3))
        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.buttons["openNowPlaying"].waitForExistence(timeout: 4))
        app.buttons["openNowPlaying"].tap()
        XCTAssertTrue(app.buttons["lyricsDisplayOptions"].waitForExistence(timeout: 4))
        app.terminate()
        openAnimationSettings()
        XCTAssertEqual(app.buttons["lyricsAnimationStyle"].value as? String, "Apple Music")
        XCTAssertEqual(app.buttons["blossomPreset"].value as? String, "Custom")
        revealSetting(selection)
        XCTAssertEqual(selection.value as? String, "16.4 advance")
        XCTAssertTrue(maximum.isEnabled)
        revealSetting(scale)
        XCTAssertEqual(app.switches["animationStyleScale"].value as? String, "0")
    }

    @MainActor func testImmersiveLyricsModeStaysOpenPersistsAndFallsBackInLandscape() {
        for legacy in [false, true] {
            let app = lyricsApp()
            app.launchArguments += ["--immersive-lyrics-ui-testing", "--quick-settings-preferences-suite", "quick-settings-ui-" + UUID().uuidString]
            if legacy { app.launchArguments += ["--lyrics-custom-profile-ui-testing"] }
            openPanel(app)
            let toggle = app.buttons["quickSettingsImmersiveLyrics"]
            reveal(toggle, in: app)
            XCTAssertEqual(toggle.value as? String, "Off")
            toggle.tap()
            XCTAssertTrue(panel(app).exists)
            XCTAssertEqual(toggle.value as? String, "On")
            closePanel(app)
            let information = app.descendants(matching: .any)["immersiveLyricsInformation"].firstMatch
            XCTAssertTrue(information.waitForExistence(timeout: 4))
            let canvas = app.descendants(matching: .any)[legacy ? "nativeLyricsScroll" : "amllNativeLyricsDisplay"].firstMatch
            XCTAssertTrue(canvas.exists)
            let artist = information.staticTexts["Fixture Artist"].firstMatch
            XCTAssertTrue(artist.exists)
            let geometryReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                abs(canvas.frame.minY - artist.frame.maxY) <= 2
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [geometryReady], timeout: 4), .completed,
                "Canvas \(canvas.frame), artist \(artist.frame), legacy \(legacy)")
            XCTAssertEqual(canvas.frame.minY, artist.frame.maxY, accuracy: 2,
                "The upper lyric fade must start at the artist's bottom edge")
            let controlsReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"),
                object: app.buttons["immersiveLyricsPlayPause"])
            XCTAssertEqual(XCTWaiter.wait(for: [controlsReady], timeout: 4), .completed)
            XCTAssertTrue(app.buttons["immersiveLyricsPlayPause"].isHittable)
            capture(app, name: legacy ? "Immersive-lyrics-custom" : "Immersive-lyrics-native")
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(information.waitForNonExistence(timeout: 4))
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(information.waitForExistence(timeout: 4))
            app.terminate()
            openPanel(app)
            reveal(app.buttons["quickSettingsImmersiveLyrics"], in: app)
            XCTAssertEqual(app.buttons["quickSettingsImmersiveLyrics"].value as? String, "On")
            app.buttons["quickSettingsImmersiveLyrics"].tap()
            XCTAssertTrue(panel(app).exists)
            closePanel(app)
            XCTAssertTrue(information.waitForNonExistence(timeout: 4))
            app.terminate()
        }
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor func testGlobalLyricDelayCanBeAdjustedAndRestoredThroughThePanel() {
        let app = lyricsApp()
        app.launchArguments += ["--quick-settings-preferences-suite", "quick-settings-ui-" + UUID().uuidString]
        openPanel(app)
        XCTAssertFalse(app.buttons["quickSettingsGlobalDelayMinus"].exists)
        XCTAssertFalse(app.buttons["quickSettingsGlobalDelayPlus"].exists)
        XCTAssertFalse(app.buttons["quickSettingsOffsetMinus"].exists)
        XCTAssertFalse(app.buttons["quickSettingsOffsetPlus"].exists)
        let delaySlider = app.descendants(matching: .any)["quickSettingsGlobalDelay"].firstMatch
        let reset = app.buttons["quickSettingsGlobalDelayReset"]
        let value = app.staticTexts["quickSettingsGlobalDelayValue"]
        reveal(delaySlider, in: app)
        XCTAssertTrue(delaySlider.isHittable)
        delaySlider.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertNotEqual(value.label, "+0.0 s")
        let adjustedValue = value.label
        closePanel(app)
        app.terminate()
        openPanel(app)
        reveal(reset, in: app)
        XCTAssertEqual(value.label, adjustedValue, "Global delay survives relaunch")
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertEqual(value.label, "+0.0 s")
        let offsetSlider = app.descendants(matching: .any)["quickSettingsOffsetSlider"].firstMatch
        reveal(offsetSlider, in: app)
        XCTAssertTrue(offsetSlider.isHittable)
        XCTAssertTrue(app.descendants(matching: .any)["quickSettingsOffset"].firstMatch.exists)
        XCTAssertTrue(app.buttons["quickSettingsOffsetReset"].exists)
    }

    @MainActor func testQuickSettingsStayOpenAcrossLyricVisibilityChanges() {
        let app = XCUIApplication()
        app.launchArguments += ["--lyrics-ui-testing", "--skip-welcome-ui-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["openNowPlaying"].waitForExistence(timeout: 15))
        app.buttons["openNowPlaying"].tap()
        app.buttons["lyricsDisplayOptions"].tap()
        let panel = app.descendants(matching: .any)["lyricsQuickSettingsPanel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 3), "The display options must open a bottom quick-settings panel.")
        app.buttons["toggleLyricsVisibility"].tap()
        XCTAssertTrue(panel.exists, "Changing appearance must keep the panel open.")
        app.buttons["toggleLyricsVisibility"].tap()
        XCTAssertTrue(panel.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["amllNativeLyricsDisplay"].firstMatch.exists)
        app.buttons["closeLyricsPlayer"].tap()
        XCTAssertTrue(app.buttons["openNowPlaying"].waitForExistence(timeout: 3))
    }

    @MainActor func testAppearanceChangesPersistThroughTheProductionPanel() {
        let app = lyricsApp()
        app.launchArguments += ["--quick-settings-preferences-suite", "quick-settings-ui-" + UUID().uuidString]
        openPanel(app)
        for id in ["toggleLyricsVisibility", "quickSettingsTranslation", "quickSettingsRomanization", "quickSettingsHDR"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertTrue(["On", "Off"].contains(button.value as? String ?? ""))
        }
        let translation = app.buttons["quickSettingsTranslation"]
        let lyrics = app.buttons["toggleLyricsVisibility"]
        XCTAssertEqual(lyrics.frame.midY, translation.frame.midY, accuracy: 1)
        XCTAssertLessThan(lyrics.frame.maxX, translation.frame.minX)
        XCTAssertFalse(app.descendants(matching: .any)["lyricsQuickSettingsHandle"].firstMatch.exists)
        XCTAssertFalse(app.buttons["closeLyricsQuickSettings"].exists)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let scroll = app.scrollViews["lyricsQuickSettingsScroll"]
            XCTAssertEqual(scroll.frame.width, app.frame.width, accuracy: 1)
            XCTAssertLessThanOrEqual(scroll.frame.maxY, app.frame.maxY)
            XCTAssertLessThan(app.frame.maxY - scroll.frame.maxY, 50, "The panel should sit at the bottom safe area")
        }
        XCTAssertTrue(translation.exists)
        let previous = translation.value as? String
        translation.tap()
        let changedValue = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", previous ?? "On"), object: translation)
        XCTAssertEqual(XCTWaiter.wait(for: [changedValue], timeout: 3), .completed)
        let changed = translation.value as? String
        XCTAssertTrue(panel(app).exists)
        XCTAssertFalse(app.buttons["quickSettingsAutoSize"].exists)
        XCTAssertFalse(app.buttons["quickSettingsRoute.appearance"].exists)
        let font = app.descendants(matching: .any)["quickSettingsFontSize"].firstMatch
        reveal(font, in: app)
        XCTAssertTrue(font.isHittable)
        font.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        let updatedFont = font.value as? String ?? ""
        XCTAssertNotEqual(updatedFont, "")
        let sleepTile = app.buttons["quickSettingsSleepTimerButton"]
        reveal(sleepTile, in: app)
        XCTAssertFalse(app.descendants(matching: .any)["quickSettingsSleepTimer"].firstMatch.exists)
        sleepTile.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quickSettingsSleepTimer"].firstMatch.waitForExistence(timeout: 2))
        capture(app, name: "Quick-settings-appearance")
        app.terminate()
        openPanel(app)
        XCTAssertEqual(app.buttons["quickSettingsTranslation"].value as? String, changed)
        let restoredFont = app.descendants(matching: .any)["quickSettingsFontSize"].firstMatch
        reveal(restoredFont, in: app)
        XCTAssertEqual(restoredFont.value as? String, updatedFont)
        closePanel(app)
    }

    @MainActor func testOutsideTapClosesOnlyThePanelAndRotationKeepsItUsable() {
        let app = lyricsApp()
        openPanel(app)
        let scroll = app.scrollViews["lyricsQuickSettingsScroll"]
        let lyricsTile = app.buttons["toggleLyricsVisibility"]
        XCTAssertGreaterThan(lyricsTile.frame.minY, app.frame.height * 0.3)
        XCTAssertEqual(scroll.frame.maxY, app.frame.maxY, accuracy: 2)
        let restingTopY = lyricsTile.frame.minY
        closePanel(app)
        XCTAssertTrue(panel(app).waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["lyricsDisplayOptions"].exists)
        app.buttons["lyricsDisplayOptions"].tap()
        XCTAssertTrue(panel(app).waitForExistence(timeout: 3))
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            lyricsTile.isHittable && abs(lyricsTile.frame.minY - restingTopY) < 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 3), .completed)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(panel(app).waitForExistence(timeout: 3))
        XCTAssertTrue(scroll.isHittable)
        capture(app, name: "Quick-settings-landscape")
        closePanel(app)
        XCTAssertTrue(panel(app).waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["closeLyricsPlayer"].isHittable)
    }

    @MainActor func testQuickSettingsRoutesToExistingPagesFromBothLyricsLayouts() {
        for legacy in [false, true] {
            let app = lyricsApp()
            if legacy { app.launchArguments += ["--lyrics-custom-profile-ui-testing"] }
            openPanel(app)
            let scroll = app.scrollViews["lyricsQuickSettingsScroll"]
            XCTAssertFalse(app.buttons["quickSettingsRoute.appearance"].exists)
            let search = app.buttons["quickSettingsRoute.lyricsSearch"]
            reveal(search, in: app)
            XCTAssertTrue(search.isHittable)
            search.tap()
            let query = app.textFields["quickSettingsLyricsSearchField"]
            XCTAssertTrue(query.waitForExistence(timeout: 4))
            XCTAssertFalse(scroll.isHittable)
            query.tap()
            query.typeText("Fixture")
            XCTAssertEqual(query.value as? String, "Fixture")
            app.buttons["closeLyricsQuickSettingsDestination"].tap()
            XCTAssertTrue(app.buttons["lyricsDisplayOptions"].waitForExistence(timeout: 3))
            app.terminate()
        }
    }

    @MainActor func testMinimalQuickSettingsOmitsHeaderChromeAndDismissesOnOutsideTap() {
        let app = lyricsApp()
        openPanel(app)
        XCTAssertFalse(app.descendants(matching: .any)["lyricsQuickSettingsHandle"].firstMatch.exists)
        XCTAssertFalse(app.buttons["closeLyricsQuickSettings"].exists)
        XCTAssertTrue(app.buttons["quickSettingsTranslation"].isHittable)
        capture(app, name: "Quick-settings-icon-buttons")
        closePanel(app)
        XCTAssertTrue(panel(app).waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["lyricsDisplayOptions"].isHittable)
        XCTAssertTrue(app.descendants(matching: .any)["amllNativeLyricsDisplay"].firstMatch.exists)
    }

    @MainActor func testBackgroundAndOffsetApplyWithoutClosingTheMenu() {
        let app = lyricsApp()
        openPanel(app)
        let selector = app.descendants(matching: .any)["quickSettingsBackground"].firstMatch
        reveal(selector, in: app)
        selector.tap()
        app.buttons["Apple Music Background"].tap()
        XCTAssertTrue(panel(app).exists)
        XCTAssertTrue(app.buttons["quickSettingsAppleBackgroundMore"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.switches["Follow Music Beat"].exists)
        selector.tap()
        app.buttons["Mesh (Color Mode 2)"].tap()
        XCTAssertTrue(panel(app).exists)
        let background = app.descendants(matching: .any)["quickSettingsBackground"].firstMatch
        XCTAssertTrue(displayedText(background).contains("Color Mode 2"))
        let offsetSlider = app.descendants(matching: .any)["quickSettingsOffsetSlider"].firstMatch
        reveal(offsetSlider, in: app)
        XCTAssertTrue(offsetSlider.isHittable)
        offsetSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5)).tap()
        XCTAssertTrue(panel(app).exists)
        XCTAssertNotEqual(app.descendants(matching: .any)["quickSettingsOffset"].firstMatch.value as? String, "+0.0 s")
        app.buttons["quickSettingsOffsetReset"].tap()
        XCTAssertEqual(app.descendants(matching: .any)["quickSettingsOffset"].firstMatch.value as? String, "+0.0 s")
        capture(app, name: "Quick-settings-operations")
        closePanel(app)
        XCTAssertTrue(panel(app).waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["amllNativeLyricsDisplay"].firstMatch.exists)
    }

    @MainActor func testAppleMusicAndNetEasePlaybackControlsUseTheirExistingQueues() {
        for service in ["appleMusic", "netease"] {
            let app = lyricsApp()
            app.launchArguments += ["--quick-settings-service", service]
            openPanel(app)
            let scroll = app.scrollViews["lyricsQuickSettingsScroll"]
            let shuffle = app.buttons["quickSettingsShuffle"]
            reveal(shuffle, in: app)
            XCTAssertTrue(shuffle.isHittable)
            XCTAssertEqual(shuffle.value as? String, "Off")
            shuffle.tap()
            let acknowledged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'On'"), object: shuffle)
            XCTAssertEqual(XCTWaiter.wait(for: [acknowledged], timeout: 4), .completed)
            let repeatPicker = app.descendants(matching: .any)["quickSettingsRepeat"].firstMatch
            reveal(repeatPicker, in: app)
            repeatPicker.tap()
            // Select the visible native menu action. Its accessible label can
            // identify the UIKit action when an identifier resolves to a
            // separate, non-hittable SwiftUI menu description.
            let options = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                "quickSettingsRepeatOption.one", "Repeat One"))
            var visibleOption: XCUIElement?
            let menuReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                visibleOption = options.allElementsBoundByIndex.first { $0.isHittable }
                return visibleOption != nil
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [menuReady], timeout: 8), .completed, app.debugDescription)
            guard let visibleOption else { return }
            visibleOption.tap()
            let menuClosed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !options.allElementsBoundByIndex.contains { $0.isHittable }
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [menuClosed], timeout: 4), .completed)
            XCTAssertTrue(panel(app).exists)
            let repeatAcknowledged = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", "Repeat One"), object: repeatPicker)
            XCTAssertEqual(XCTWaiter.wait(for: [repeatAcknowledged], timeout: 4), .completed)
            let queue = app.buttons["quickSettingsRoute.queue"]
            reveal(queue, in: app)
            queue.tap()
            let title = service == "netease" ? "NetEase Queue" : "System Queue"
            let header = app.staticTexts["lyricsQuickSettingsDestinationTitle"]
            XCTAssertTrue(header.waitForExistence(timeout: 4))
            XCTAssertEqual(header.label, title)
            XCTAssertFalse(app.navigationBars[title].isHittable)
            XCTAssertTrue(app.staticTexts["Fixture Song"].exists)
            XCTAssertFalse(scroll.isHittable)
            capture(app, name: "Quick-settings-queue-\(service)")
            app.buttons["closeLyricsQuickSettingsDestination"].tap()
            XCTAssertTrue(app.buttons["lyricsDisplayOptions"].waitForExistence(timeout: 3))
            app.buttons["lyricsDisplayOptions"].tap()
            reveal(shuffle, in: app)
            XCTAssertEqual(shuffle.value as? String, "On", "Reopening controls must preserve the service's acknowledged state.")
            closePanel(app)
            app.terminate()
        }
    }

    @MainActor private func lyricsApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--lyrics-ui-testing", "--skip-welcome-ui-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        return app
    }

    @MainActor private func openPanel(_ app: XCUIApplication) {
        app.launch()
        XCTAssertTrue(app.buttons["openNowPlaying"].waitForExistence(timeout: 15))
        app.buttons["openNowPlaying"].tap()
        XCTAssertTrue(app.buttons["lyricsDisplayOptions"].waitForExistence(timeout: 3))
        app.buttons["lyricsDisplayOptions"].tap()
        XCTAssertTrue(panel(app).waitForExistence(timeout: 3))
        XCTAssertGreaterThan(app.scrollViews["lyricsQuickSettingsScroll"].frame.height, 100,
                             "The real panel must provide a usable scroll viewport, not just a header.")
    }

    @MainActor private func panel(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["lyricsQuickSettingsPanel"].firstMatch
    }

    @MainActor private func closePanel(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews["lyricsQuickSettingsScroll"]
        for _ in 0 ..< 16 where !element.isHittable {
            let viewport = scroll.frame
            let direction = element.exists && element.frame.midY < viewport.midY ? 1.0 : -1.0
            // A full inertial swipe can skip a row and oscillate between the
            // two ends of a short viewport. Move a small, fixed distance.
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + direction * 0.22))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(element.isHittable, "Target: \(element.debugDescription), viewport: \(scroll.frame)")
    }

    @MainActor private func displayedText(_ element: XCUIElement) -> String {
        element.label + " " + (element.value as? String ?? "")
    }

    @MainActor private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

@testable import AMLLPlayer
import UIKit
import XCTest

@MainActor
final class LyricsAnimationStyleTests: XCTestCase {
    func testBlurLevelsFollowDeviceDefaultsAndStayIndependentOfPresets() throws {
        var configuration = try JSONDecoder().decode(LyricsRenderConfiguration.self,
            from: JSONEncoder().encode(LyricsRenderConfiguration()))
        XCTAssertNil(configuration.lyricBlurLevel)
        XCTAssertEqual(LyricsAnimationBlur.level(configuration.lyricBlurLevel, isPad: false), 5)
        XCTAssertEqual(LyricsAnimationBlur.level(configuration.lyricBlurLevel, isPad: true), 3)
        let maxima = (1 ... 10).map(LyricsAnimationBlur.maximum)
        XCTAssertEqual(maxima, [1, 2.75, 4.5, 6.25, 8, 8.8, 9.6, 10.4, 11.2, 12])
        configuration.lyricBlurLevel = 10
        configuration.selectAnimationStyle(.appleMusic164)
        XCTAssertNil(configuration.lyricBlurLevel)
        configuration.lyricBlurLevel = 3
        var options = LyricsBlossomAnimationOptions()
        options.apply(.appleMusic27)
        configuration.appleMusicAnimation = options
        configuration = try JSONDecoder().decode(LyricsRenderConfiguration.self,
            from: JSONEncoder().encode(configuration.validated()))
        XCTAssertEqual(configuration.lyricBlurLevel, 3)
        configuration.selectAnimationStyle(.amll)
        XCTAssertEqual(configuration.lyricBlurLevel, 10)
        configuration.selectAnimationStyle(.appleMusic164)
        XCTAssertEqual(configuration.lyricBlurLevel, 3)
        configuration.restoreCurrentAnimationDefaults()
        XCTAssertNil(configuration.lyricBlurLevel)
    }

    func testCalibratedBlurAndRetainedLegacyCurve() {
        let calibrated = (-5 ... 6).map {
            LyricsAnimationBlur.radius(distance: $0, compact: true, calibrated: true, maximum: 8)
        }
        XCTAssertEqual(calibrated[0], 8)
        XCTAssertEqual(calibrated[4], 3)
        XCTAssertEqual(calibrated[5], 0)
        XCTAssertEqual(calibrated[6 ... 8], [1.8, 2.7, 4.5])
        XCTAssertEqual(calibrated[11], 8)
        XCTAssertEqual(LyricsAnimationBlur.radius(distance: 1, compact: true, calibrated: false, maximum: 5), 0.8)
        XCTAssertEqual(LyricsAnimationBlur.radius(distance: -1, compact: true, calibrated: false, maximum: 5), 2.4,
                       accuracy: 0.000_001)
        XCTAssertEqual(LyricsAnimationBlur.radius(distance: 20, compact: true, calibrated: true, maximum: 12), 12)
    }

    func testCalibratedBlurReachesNewMaximumWithoutBlurringFocusedRow() {
        let lines = (0 ..< 9).map { i in
            let start = Double(i) * 4
            return LyricLine(id: String(i), text: "Line", start: start, end: start + 3,
                words: [.init(text: "Line", start: start, end: start + 3)], precision: .word)
        }
        for preset in [LyricsBlossomAnimationOptions.Preset.appleMusic164, .advance] {
            var environment = AMLLRenderEnvironment(width: 400, height: 700, screenWidth: 400, fontSize: 32)
            environment.animationStyle = .appleMusic164
            var options = LyricsBlossomAnimationOptions()
            options.apply(preset)
            environment.appleMusicAnimation = options
            environment.lyricBlurMaximum = 8
            var engine = AMLLFrameEngine(document: .init(lines: lines), environment: environment,
                                         heights: Array(repeating: 60, count: lines.count))
            let input = AMLLPlayerInput(position: 5, playing: true)
            let frame = engine.render(input, delta: 0)
            XCTAssertEqual(frame.rows[0].blur, 3, accuracy: 0.001)
            XCTAssertEqual(frame.rows[1].blur, 0)
            XCTAssertEqual(frame.rows[2].blur, 1.8, accuracy: 0.001)
            XCTAssertEqual(frame.rows[3].blur, 2.7, accuracy: 0.001)
            XCTAssertEqual(frame.rows[4].blur, 4.5, accuracy: 0.001)
            XCTAssertEqual(frame.rows[7].blur, 8, accuracy: 0.001)
            engine.handle(.beginBrowsing)
            let browsed = engine.render(input, delta: 0)
            XCTAssertTrue(browsed.rows.allSatisfy { $0.blur == 0 })
        }
    }

    func testOlderAndUnknownStylesKeepSavedAMLLMotionAndOtherPreferences() throws {
        var original = LyricsRenderConfiguration()
        original.advance = 1
        original.enableSpring = false
        original.gradientWidth = 0.75
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        json.removeValue(forKey: "animationProfiles")
        let old = try JSONDecoder().decode(LyricsRenderConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.animationStyle, .amll)
        XCTAssertEqual(old.advance, 1)
        XCTAssertFalse(old.enableSpring)
        json["animationProfiles"] = ["selected": "future-style"]
        let unknown = try JSONDecoder().decode(LyricsRenderConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(unknown.animationStyle, .amll)
        XCTAssertEqual(unknown.gradientWidth, 0.75)
        XCTAssertEqual(unknown.fontSize, original.fontSize)
        json["animationProfiles"] = [:] as [String: Any]
        let empty = try JSONDecoder().decode(LyricsRenderConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(empty.animationStyle, .amll)
        XCTAssertEqual(empty.advance, 1)
        XCTAssertFalse(empty.enableSpring)
    }

    func testStyleSwitchCopiesOnceAndRestoresIndependentOptionsWithoutChangingLayout() throws {
        let name = "animation-style-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = LyricsRenderPreferences(defaults: defaults)
        preferences.configuration.fontSize = 41
        preferences.configuration.anchor = 0.35
        preferences.configuration.advance = 1
        preferences.configuration.enableScale = false
        preferences.configuration.selectAnimationStyle(.appleMusic164)
        XCTAssertEqual(preferences.configuration.advance, 1)
        XCTAssertFalse(preferences.configuration.enableScale)
        preferences.configuration.advance = 0
        preferences.configuration.emphasizeWords = false
        preferences.configuration.selectAnimationStyle(.amll)
        XCTAssertEqual(preferences.configuration.advance, 1)
        XCTAssertTrue(preferences.configuration.emphasizeWords)
        preferences.configuration.selectAnimationStyle(.appleMusic164)
        XCTAssertEqual(preferences.configuration.advance, 0)
        XCTAssertFalse(preferences.configuration.emphasizeWords)
        XCTAssertEqual(preferences.configuration.fontSize, 41)
        XCTAssertEqual(preferences.configuration.anchor, 0.35)
        let restored = LyricsRenderPreferences(defaults: defaults)
        XCTAssertEqual(restored.configuration.animationStyle, .appleMusic164)
        XCTAssertFalse(restored.configuration.emphasizeWords)
        restored.configuration.restoreCurrentAnimationDefaults()
        XCTAssertTrue(restored.configuration.emphasizeWords)
        XCTAssertEqual(restored.configuration.fontSize, 41)
        restored.configuration.selectAnimationStyle(.amll)
        XCTAssertEqual(restored.configuration.advance, 1)
        XCTAssertFalse(restored.configuration.enableScale)
    }

    func testVerifiedFixedSpringSamplesAreIndependentOfFrameRate() {
        for deltas in [Array(repeating: 1.0 / 60, count: 6), Array(repeating: 1.0 / 120, count: 12), [0.013, 0.027, 0.06]] {
            var spring = AMLLSourceSpring(97)
            spring.updateParameters(LyricsAnimationMotion(style: .appleMusic164).mainScale.sourceParameters)
            spring.setTarget(100)
            for delta in deltas { spring.update(delta) }
            // Independently evaluated damped oscillator: m=1, k=100, c=18,
            // x(0)=97, v(0)=0, target=100, t=0.1. Not a button timing curve.
            XCTAssertEqual(spring.position, 97.8310351866891, accuracy: 0.000001)
        }
    }

    func testAMLLExplicitStyleMatchesLegacyEngineAndSwitchRetainsClocksAndPresentation() throws {
        let lines = (0 ..< 5).map { index in
            LyricLine(id: String(index), text: "Line", start: Double(index) * 2, end: Double(index) * 2 + 1.5,
                      words: [.init(text: "Line", start: Double(index) * 2, end: Double(index) * 2 + 1.5)], precision: .word)
        }
        let document = AMLLDisplayDocument(lines: lines)
        for delta in [1.0 / 60, 1.0 / 120, 0.037] {
            var environment = AMLLRenderEnvironment(width: 400, height: 700, screenWidth: 400, fontSize: 32)
            environment.alignPosition = 0.28
            var legacy = AMLLFrameEngine(document: document, environment: environment, heights: Array(repeating: 60, count: 5))
            environment.animationStyle = .amll
            var explicit = AMLLFrameEngine(document: document, environment: environment, heights: Array(repeating: 60, count: 5))
            var time = 0.0
            for _ in 0 ..< 150 {
                time += delta
                let input = AMLLPlayerInput(position: time, playing: true)
                let oldFrame = legacy.render(input, delta: delta)
                let newFrame = explicit.render(input, delta: delta)
                XCTAssertEqual(oldFrame.rows, newFrame.rows)
                XCTAssertEqual(oldFrame.lyricTime, newFrame.lyricTime)
                XCTAssertEqual(oldFrame.focusGroup, newFrame.focusGroup)
            }
            let input = AMLLPlayerInput(position: time, playing: true)
            let before = explicit.render(input, delta: 0)
            let revision = explicit.timeAnchorRevision
            environment.animationStyle = .appleMusic164
            explicit.resize(environment: environment, heights: Array(repeating: 60, count: 5))
            let after = explicit.render(input, delta: 0)
            XCTAssertEqual(explicit.timeAnchorRevision, revision)
            XCTAssertEqual(before.lyricTime, after.lyricTime)
            XCTAssertEqual(before.focusGroup, after.focusGroup)
            for (old, new) in zip(before.rows, after.rows) {
                XCTAssertEqual(old.y, new.y, accuracy: 0.000001)
                XCTAssertEqual(old.scale, new.scale, accuracy: 0.000001)
                XCTAssertEqual(old.wordClock, new.wordClock)
                XCTAssertEqual(old.visualFocus, new.visualFocus)
                XCTAssertEqual(old.brightAlpha, new.brightAlpha, accuracy: 0.000001)
            }
        }
    }

    func testSwitchingSavedSpringModesDuringMotionHasNoPresentationJump() {
        let lines = (0 ..< 5).map { index in
            LyricLine(id: String(index), text: "Line", start: Double(index) * 2, end: Double(index) * 2 + 1.5,
                      words: [.init(text: "Line", start: Double(index) * 2, end: Double(index) * 2 + 1.5)], precision: .word)
        }
        for initialSpring in [true, false] {
            var environment = AMLLRenderEnvironment(width: 400, height: 700, screenWidth: 400, fontSize: 32)
            environment.enableSpring = initialSpring
            var engine = AMLLFrameEngine(document: .init(lines: lines), environment: environment, heights: Array(repeating: 60, count: 5))
            _ = engine.render(.init(position: 0.1, playing: true), delta: 0)
            let input = AMLLPlayerInput(position: 2.1, playing: true)
            _ = engine.render(input, delta: 0.06)
            let before = engine.render(input, delta: 0)
            environment.animationStyle = .appleMusic164
            environment.enableSpring = !initialSpring
            engine.resize(environment: environment, heights: Array(repeating: 60, count: 5))
            let after = engine.render(input, delta: 0)
            for (old, new) in zip(before.rows, after.rows) {
                XCTAssertEqual(old.y, new.y, accuracy: 0.000001)
                XCTAssertEqual(old.scale, new.scale, accuracy: 0.000001)
                XCTAssertEqual(old.wordClock, new.wordClock)
            }
        }
    }

    func testSourcePresetsMatchByFieldsAndManualEditsBecomeCustom() throws {
        var options = LyricsBlossomAnimationOptions()
        XCTAssertEqual(options.matchedPreset, .appleMusic164)
        options.apply(.advance)
        XCTAssertEqual(options.selection, 0)
        XCTAssertEqual(options.matchedPreset, .advance)
        options.apply(.appleMusic264)
        XCTAssertEqual([options.background, options.scale, options.word, options.emphasis, options.selection, options.maximum], [1, 2, 1, 1, 2, 0])
        XCTAssertEqual(options.matchedPreset, .appleMusic264)
        options.maximumLines = 3
        XCTAssertEqual(options.matchedPreset, .custom)
        XCTAssertFalse(options.limitsSelection)
        options.maximumLines = 2
        XCTAssertEqual(options.matchedPreset, .appleMusic264)
        options.apply(.appleMusic27)
        XCTAssertEqual(options.word, 3, "Preset fields use stored values, not the UI's swapped index")
        XCTAssertEqual(options.matchedPreset, .appleMusic27)
        XCTAssertEqual(LyricsBlossomAnimationOptions.Control.word.choices.map(\.value), [0, 1, 3, 2])
        XCTAssertEqual(LyricsBlossomAnimationOptions.Control.word.choices.map(\.title), ["16.4", "26.4", "27", "关闭"])
        let decoded = try JSONDecoder().decode(LyricsBlossomAnimationOptions.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, LyricsBlossomAnimationOptions())
        options.emphasis = 1
        XCTAssertEqual(options.emphasisReleaseWeight(lineTime: 1, wordEnd: 1, reverseElapsed: 0), 1)
        XCTAssertEqual(options.emphasisReleaseWeight(lineTime: 1.125, wordEnd: 1, reverseElapsed: 0), 0.5)
        XCTAssertEqual(options.emphasisReleaseWeight(lineTime: 1.25, wordEnd: 1, reverseElapsed: 0), 0)
    }

    func testSelectionLimitDoesNotChangeOverlappingVoiceClocksOrActualActivity() {
        let lines = (0 ..< 4).map { index in
            LyricLine(id: String(index), text: "Line", start: 0, end: 5,
                      words: [.init(text: "Line", start: 0, end: 5)], precision: .word)
        }
        var environment = AMLLRenderEnvironment(width: 400, height: 700, screenWidth: 400, fontSize: 32)
        environment.animationStyle = .appleMusic164
        var options = LyricsBlossomAnimationOptions()
        options.maximumLines = 3
        environment.appleMusicAnimation = options
        var limited = AMLLFrameEngine(document: .init(lines: lines), environment: environment, heights: Array(repeating: 60, count: 4))
        let before = limited.render(.init(position: 0.5, playing: true), delta: 0)
        XCTAssertTrue(before.rows.allSatisfy(\.active))
        XCTAssertEqual(before.rows.filter { $0.brightAlpha > 0.5 }.count, 3)
        options.selection = 2
        environment.appleMusicAnimation = options
        var unlimited = AMLLFrameEngine(document: .init(lines: lines), environment: environment, heights: Array(repeating: 60, count: 4))
        let after = unlimited.render(.init(position: 0.5, playing: true), delta: 0)
        XCTAssertEqual(after.rows.filter { $0.brightAlpha > 0.5 }.count, 4)
        XCTAssertEqual(before.rows.map(\.wordClock), after.rows.map(\.wordClock))
        XCTAssertEqual(before.lyricTime, after.lyricTime)
    }

    func testFineOptionsSurviveStyleChangesRelaunchAndResetOnlyWithAppleDefaults() throws {
        let name = "animation-versions-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = LyricsRenderPreferences(defaults: defaults)
        preferences.configuration.selectAnimationStyle(.appleMusic164)
        var options = LyricsBlossomAnimationOptions()
        options.apply(.appleMusic264)
        options.selection = 0
        options.maximumLines = 3
        preferences.configuration.appleMusicAnimation = options
        preferences.configuration.selectAnimationStyle(.amll)
        preferences.configuration.restoreCurrentAnimationDefaults()
        XCTAssertEqual(preferences.configuration.appleMusicAnimation, options)
        let restored = LyricsRenderPreferences(defaults: defaults)
        restored.configuration.selectAnimationStyle(.appleMusic164)
        XCTAssertEqual(restored.configuration.appleMusicAnimation, options)
        XCTAssertEqual(restored.configuration.appleMusicAnimation?.matchedPreset, .custom)
        restored.configuration.restoreCurrentAnimationDefaults()
        XCTAssertEqual(restored.configuration.appleMusicAnimation, LyricsBlossomAnimationOptions())
        XCTAssertEqual(restored.configuration.appleMusicAnimation?.matchedPreset, .appleMusic164)
    }

    func testAppleMusic164WordFloatLatchesWithoutDropBackAndIncreasesLift() {
        var clock = AMLLWordAnimationClock()
        XCTAssertEqual(clock.latchedFloatElapsed(wordStart: 0.5, duration: 1, completed: false), 0)
        clock.advance(5, playing: false)
        XCTAssertEqual(clock.latchedFloatElapsed(wordStart: 0.5, duration: 1, completed: false), 0)

        clock.enable(at: 0.8)
        XCTAssertEqual(clock.latchedFloatElapsed(wordStart: 0.5, duration: 1, completed: false), 0.3, accuracy: 0.000_001)
        clock.enable(at: 1.0)
        clock.disable()
        clock.advance(0.2, playing: false)
        XCTAssertEqual(clock.latchedFloatElapsed(wordStart: 0.5, duration: 1, completed: false), 0.7, accuracy: 0.000_001)
        clock.advance(10, playing: false)
        XCTAssertEqual(clock.latchedFloatElapsed(wordStart: 0.5, duration: 1, completed: false), 1.0, accuracy: 0.000_001)

        // Forward seek keeps completed rows lifted, backward seek resets unplayed rows.
        let reset = AMLLWordAnimationClock()
        XCTAssertEqual(reset.latchedFloatElapsed(wordStart: 0.5, duration: 1.4, completed: true), 1.4, accuracy: 0.000_001)
        XCTAssertEqual(reset.latchedFloatElapsed(wordStart: 0.5, duration: 1.4, completed: false), 0, accuracy: 0.000_001)

        var phoneConfig = LyricsRenderConfiguration()
        phoneConfig.gradientWidth = 0.75
        XCTAssertEqual(phoneConfig.resolvedWordGradientWidthInEms, 0.75, accuracy: 0.000_001)
        XCTAssertEqual(phoneConfig.wordFloatLiftUnit(fontPointSize: 32, isBackground: false), 32, accuracy: 0.000_001)

        phoneConfig.selectAnimationStyle(.appleMusic164)
        XCTAssertEqual(phoneConfig.resolvedWordGradientWidthInEms, 0.6, accuracy: 0.000_001)
        XCTAssertEqual(phoneConfig.wordFloatLiftUnit(fontPointSize: 32, isBackground: false) * 0.05, 2.8, accuracy: 0.000_001)
        XCTAssertEqual(phoneConfig.wordFloatLiftUnit(fontPointSize: 32, isBackground: true) * 0.1, 2.8, accuracy: 0.000_001)

        var nonCalibrated = phoneConfig
        var customOptions = LyricsBlossomAnimationOptions()
        customOptions.apply(.appleMusic264)
        nonCalibrated.appleMusicAnimation = customOptions
        XCTAssertEqual(nonCalibrated.resolvedWordGradientWidthInEms, 0.6, accuracy: 0.000_001)
        XCTAssertEqual(nonCalibrated.wordFloatLiftUnit(fontPointSize: 32, isBackground: false), 32 * 1.4, accuracy: 0.000_001)

        let tabletLayout = TabletLyricsLayout(size: CGSize(width: 1194, height: 834), showsLyrics: true)
        let padConfig = tabletLayout.typography.configuration(phoneConfig, in: CGSize(width: 1194, height: 834))
        XCTAssertEqual(padConfig.resolvedWordGradientWidthInEms, 0.5, accuracy: 0.000_001)
    }

    func testProductionCanvasApple164LatchesLiftAndUsesPhone06EmFeather() throws {
        let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 402, height: 700))
        let window = UIWindow(frame: canvas.bounds)
        window.addSubview(canvas)
        defer { canvas.stop(); canvas.removeFromSuperview(); window.isHidden = true }

        let lines = [
            LyricLine(id: "l0", text: "One two", start: 1.0, end: 2.5,
                      words: [.init(text: "One ", start: 1.0, end: 1.7),
                              .init(text: "two", start: 1.7, end: 2.5)], precision: .word),
            LyricLine(id: "l1", text: "Three four", start: 2.6, end: 4.0,
                      words: [.init(text: "Three ", start: 2.6, end: 3.3),
                              .init(text: "four", start: 3.3, end: 4.0)], precision: .word),
        ]
        let document = LyricsDocument(candidate: .init(source: .apple, sourceID: "apple164-float", title: "Float", artists: []),
                                      lines: lines, language: "en", selectionReason: "16.4 word float & feather test")

        func findRow(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == "lyricRow." + id { return view }
            for subview in view.subviews {
                if let match = findRow(id, in: subview) { return match }
            }
            return nil
        }

        func visiblePieceLayers(in rowView: UIView) -> [CALayer] {
            var result: [CALayer] = []
            func visit(_ layer: CALayer) {
                if layer.mask is CAGradientLayer, !layer.isHidden, layer.opacity > 0, layer.bounds.width > 0 {
                    result.append(layer)
                }
                for child in layer.sublayers ?? [] { visit(child) }
            }
            visit(rowView.layer)
            return result
        }

        var configuration = LyricsRenderConfiguration()
        configuration.selectAnimationStyle(.appleMusic164)
        configuration.blurInactive = false
        configuration.emphasizeWords = true
        configuration.hdr = .init(enabled: false)

        var currentTime = 0.0
        canvas.position = { currentTime }
        canvas.configure(document: document, configuration: configuration,
                         input: .init(position: currentTime, playing: true), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)

        let row0Initial = try XCTUnwrap(findRow("l0", in: canvas))
        let initialPieces = visiblePieceLayers(in: row0Initial)
        XCTAssertGreaterThanOrEqual(initialPieces.count, 6)
        for piece in initialPieces {
            let mask = try XCTUnwrap(piece.mask as? CAGradientLayer)
            XCTAssertEqual(piece.affineTransform().ty, 0, accuracy: 0.001)
            XCTAssertLessThanOrEqual(mask.endPoint.x * piece.bounds.width, 0.01)
        }

        for step in 1 ... 22 {
            currentTime = Double(step) * 0.1
            canvas.configure(document: document, configuration: configuration,
                             input: .init(position: currentTime, playing: true), active: false, reduceMotion: false)
            canvas.advanceFrame(delta: 0.1)
        }

        let pointSize = UIFontMetrics(forTextStyle: .title1).scaledValue(
            for: configuration.resolvedFontSize(width: 402, height: 700),
            compatibleWith: canvas.traitCollection
        )
        let expectedFont = AMLLLyricsFont.make(pointSize: pointSize, weight: .bold)
        let expectedFeather = Double(expectedFont.lineHeight) * 0.6

        let row0Singing = try XCTUnwrap(findRow("l0", in: canvas))
        let singingPieces = visiblePieceLayers(in: row0Singing).sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertGreaterThanOrEqual(singingPieces.count, 6)
        // First word finished > 1s after start, so its letters are at full -2.8 pt lift.
        XCTAssertEqual(singingPieces[0].affineTransform().ty, -2.8, accuracy: 0.05)
        // Last word ("two") is mid-fill at t=2.2, exposing its 0.6 em gradient feather.
        let activeMask = try XCTUnwrap(singingPieces.last?.mask as? CAGradientLayer)
        let measuredFeather = abs(activeMask.endPoint.x - activeMask.startPoint.x) * singingPieces.last!.bounds.width
        XCTAssertEqual(measuredFeather, expectedFeather, accuracy: 0.05)

        for step in 23 ... 38 {
            currentTime = Double(step) * 0.1
            canvas.configure(document: document, configuration: configuration,
                             input: .init(position: currentTime, playing: true), active: false, reduceMotion: false)
            canvas.advanceFrame(delta: 0.1)
        }

        let row0Passed = try XCTUnwrap(findRow("l0", in: canvas))
        for piece in visiblePieceLayers(in: row0Passed) {
            XCTAssertEqual(piece.affineTransform().ty, -2.8, accuracy: 0.05)
        }

        currentTime = 0.0
        canvas.configure(document: document, configuration: configuration,
                         input: .init(position: currentTime, playing: false, seekRevision: 1), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)
        let row0Reset = try XCTUnwrap(findRow("l0", in: canvas))
        for piece in visiblePieceLayers(in: row0Reset) {
            XCTAssertEqual(piece.affineTransform().ty, 0, accuracy: 0.001)
        }

        // Switching back to AMLL preserves its drop-back reverse behavior.
        configuration.selectAnimationStyle(.amll)
        currentTime = 0.0
        canvas.configure(document: document, configuration: configuration,
                         input: .init(position: currentTime, playing: true, seekRevision: 2), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)
        for step in 1 ... 50 {
            currentTime = Double(step) * 0.1
            canvas.configure(document: document, configuration: configuration,
                             input: .init(position: currentTime, playing: true, seekRevision: 2), active: false, reduceMotion: false)
            canvas.advanceFrame(delta: 0.1)
        }
        let amllPassed = try XCTUnwrap(findRow("l0", in: canvas))
        for piece in visiblePieceLayers(in: amllPassed) {
            XCTAssertEqual(piece.affineTransform().ty, 0, accuracy: 0.05)
        }
    }
}

@testable import AMLLPlayer
import MetalKit
import UIKit
import XCTest

@MainActor
final class LyricsAnimationStyleTests: XCTestCase {
    func testBlossomMaskBranchesUseSourceThresholdAndStraightRGBA() {
        typealias Paint = LyricsBlossomRunFill.Paint
        let white = Paint(front: 0.85, back: 0.30, brightness: Double(Float(1.001)))
        XCTAssertTrue(white.gradient)
        XCTAssertEqual(white.front, .init(gray: 1, alpha: 0.85))
        XCTAssertEqual(white.back, .init(gray: 1, alpha: 0.30))
        let luminance = Paint(front: 0.85, back: 0.30, brightness: 1.2)
        XCTAssertEqual(luminance.front, .init(gray: Float(1.2) * Float(0.85), alpha: 1))
        XCTAssertEqual(luminance.back, .init(gray: 0.30, alpha: 1))
        let overlay = Paint(front: 0.85, back: 0.30, brightness: 1.2, forced: true)
        XCTAssertEqual(overlay.front, .init(gray: 1.2, alpha: 0.85))
        XCTAssertEqual(overlay.back, .init(gray: 1.2, alpha: 0))
        let flat = Paint(front: 0.401, back: 0.4, brightness: 1.2)
        XCTAssertFalse(flat.gradient)
        XCTAssertEqual(flat.front, .init(gray: Float(1.2) * Float(0.4), alpha: 1))
        XCTAssertEqual(flat.front, flat.back)
        XCTAssertFalse(Paint(front: 0, back: Double(Float(0.007843138).nextDown), brightness: 1).gradient)
        XCTAssertTrue(Paint(front: 0, back: Double(Float(0.007843138)), brightness: 1).gradient)
        XCTAssertTrue(Paint(front: 0, back: 0, brightness: 1, forced: true).gradient)
    }

    func testBlossomViewportFeathersFollowWindowCoordinates() {
        let normal = LyricsBlossomViewportFeather.wide(height: 800, scale: 1, alternate: false)
        XCTAssertEqual(normal.top, 60...110)
        XCTAssertEqual(normal.bottom, 630...730)
        XCTAssertEqual(LyricsBlossomViewportFeather.wide(height: 800, scale: 1, alternate: true).bottom, 530...730)
        let narrow = LyricsBlossomViewportFeather.narrow(height: 800, coverBottom: 60, reserve: 80)
        XCTAssertEqual(narrow.top, 60...160)
        XCTAssertEqual(narrow.bottom, 570...720)
        let mini = LyricsBlossomViewportFeather.wide(height: 400, scale: 0.5, alternate: false, miniTop: 55, miniScale: 1)
        XCTAssertEqual(mini.top, 55...115)
        XCTAssertEqual(mini.bottom, 315...365)
    }

    func testBlossomLongNotesDistinguishShapedGlyphsAndUnicodeCodePoints() {
        XCTAssertFalse(LyricsBlossomWordEmphasis(text: "Hold", span: 0.999, glyphCount: 4).eligible)
        XCTAssertTrue(LyricsBlossomWordEmphasis(text: "Hold", span: 1, glyphCount: 4).eligible)
        XCTAssertFalse(LyricsBlossomWordEmphasis(text: "Hold", span: 1, glyphCount: 4, sourceSpecial: true).eligible)
        XCTAssertFalse(LyricsBlossomWordEmphasis(text: "啊", span: 2, glyphCount: 1).eligible)
        XCTAssertTrue(LyricsBlossomWordEmphasis(text: "啊呀", span: 0.5, glyphCount: 2).eligible)
        XCTAssertTrue(LyricsBlossomWordEmphasis(text: "한글", span: 1, glyphCount: 2).eligible)
        let ascii = LyricsBlossomWordEmphasis(text: "Espresso", span: 2.2, glyphCount: 8)
        XCTAssertTrue(ascii.longASCII)
        let layered = ascii.sample(index: 0, elapsed: 1.8, releasedFor: nil, modern: true, emphasis: true)
        XCTAssertNotEqual(layered.lift, layered.secondaryLift)
        let ghost = LyricsBlossomWordEmphasis(text: "🎵🎵🎵", span: 2, glyphCount: 3, sourceSpan: 2.2)
        XCTAssertTrue(ghost.canDrawHistory)
        XCTAssertFalse(LyricsBlossomWordEmphasis(text: "🎵🎵🎵", span: 2, glyphCount: 3, sourceSpan: 3).canDrawHistory)
        XCTAssertEqual(LyricsBlossomWordEmphasis(text: "Ah", span: 2, glyphCount: 2, liftSetting: 9).liftAmplitude, 6)
        let tail = LyricsBlossomWordEmphasis.settlingTail(.init(mass: 1, damping: 20, stiffness: 100))
        XCTAssertEqual(tail, -log(0.01) / 10, accuracy: 0.000_001)
        let held = LyricsBlossomWordEmphasis(text: "Hold", span: 2, glyphCount: 4)
        let afterWordEnd = held.sample(index: 0, elapsed: 2.3, releasedFor: nil, modern: true, emphasis: true)
        XCTAssertTrue(afterWordEnd.emphasisVisible)
        XCTAssertGreaterThan(afterWordEnd.scale, 1)
        XCTAssertFalse(held.sample(index: 0, elapsed: 2.3, releasedFor: 0.25, modern: true, emphasis: true).emphasisVisible)
        XCTAssertFalse(held.sample(index: 0, elapsed: 4, releasedFor: nil, modern: true, emphasis: true).emphasisVisible)

        var history = LyricsBlossomGlyphHistory()
        XCTAssertNil(history.push(.init(lift: 1), step: 0.1, delta: 0.05))
        XCTAssertEqual(history.push(.init(lift: 2), step: 0.1, delta: 0.05)?.lift, 1)
        for lift in 3...90 { _ = history.push(.init(lift: Double(lift)), step: 0.1, delta: 0.05) }
        XCTAssertEqual(history.push(.init(lift: 91), step: 0.25, delta: 0.125)?.lift, 88)
    }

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

    func testBlossomBlurUsesEligibleDistancesAndPreservesFocusedRow() {
        XCTAssertEqual(LyricsAnimationBlur.displayRadius(0.1, style: .appleMusic164), 0)
        XCTAssertEqual(LyricsAnimationBlur.displayRadius(0.101, style: .appleMusic164), 0.101)
        XCTAssertEqual(LyricsAnimationBlur.displayRadius(0.1, style: .amll), 0.1)
        let lines = (0 ..< 9).map { i in
            let start = Double(i) * 4
            return LyricLine(id: String(i), text: "Line", start: start, end: start + 3,
                words: [.init(text: "Line", start: start, end: start + 3)], precision: .word)
        }
        for preset in [LyricsBlossomAnimationOptions.Preset.appleMusic164, .advance, .appleMusic264, .appleMusic27] {
            var environment = AMLLRenderEnvironment(width: 400, height: 700, screenWidth: 400, fontSize: 32)
            environment.animationStyle = .appleMusic164
            var options = LyricsBlossomAnimationOptions()
            options.apply(preset)
            environment.appleMusicAnimation = options
            environment.lyricBlurMaximum = 6
            var engine = AMLLFrameEngine(document: .init(lines: lines), environment: environment,
                                         heights: Array(repeating: 60, count: lines.count))
            let input = AMLLPlayerInput(position: 5, playing: true)
            let frame = engine.render(input, delta: 0)
            XCTAssertEqual(frame.rows[0].blur, 3.4375, accuracy: 0.001)
            XCTAssertEqual(frame.rows[1].blur, 0)
            XCTAssertEqual(frame.rows[2].blur, 2.1875, accuracy: 0.001)
            XCTAssertEqual(frame.rows[3].blur, 3.4375, accuracy: 0.001)
            XCTAssertEqual(frame.rows[4].blur, 4.6875, accuracy: 0.001)
            XCTAssertEqual(frame.rows[7].blur, 6, accuracy: 0.001)
            engine.handle(.beginBrowsing)
            let browsed = engine.render(input, delta: 0)
            XCTAssertTrue(browsed.rows.allSatisfy { $0.blur == 0 })
        }
    }

    func testBlossomBackgroundSourcePositionsAndAlphaDoNotShareForegroundScale() {
        for (mode, expectedBefore, expectedAfter) in [(0, -26.775, 83.3), (1, -15.75, 49.0)] {
            XCTAssertEqual(LyricsBlossomRowAppearance.backgroundOffset(version: mode, selected: false, beforeParent: true,
                parentAdvance: 100, parentScale: 0.98, childAdvance: 50, childScale: 0.63), expectedBefore, accuracy: 0.000_001)
            XCTAssertEqual(LyricsBlossomRowAppearance.backgroundOffset(version: mode, selected: false, beforeParent: false,
                parentAdvance: 100, parentScale: 0.98, childAdvance: 50, childScale: 0.63), expectedAfter, accuracy: 0.000_001)
        }
        XCTAssertEqual(LyricsBlossomRowAppearance.backgroundOffset(version: 0, selected: true, beforeParent: true,
            parentAdvance: 100, parentScale: 1, childAdvance: 50, childScale: 0.70), -35)
        XCTAssertTrue(LyricsBlossomRowAppearance.anchorsHiddenBackground(version: 1, selected: true, snap: false,
            dragging: false, target: 0.0002, alpha: 0))
        XCTAssertFalse(LyricsBlossomRowAppearance.anchorsHiddenBackground(version: 0, selected: true, snap: false,
            dragging: false, target: 0, alpha: 0))
        XCTAssertFalse(LyricsBlossomRowAppearance.anchorsHiddenBackground(version: 1, selected: true, snap: false,
            dragging: false, target: 0, alpha: 2 / 255))
        var alpha = LyricsBlossomBackgroundAlpha()
        alpha.update(visible: true, delta: 0.1, immediately: false)
        XCTAssertGreaterThan(alpha.value, 2 / 255)
        XCTAssertLessThan(alpha.value, 0.30)
        alpha.update(visible: true, delta: 10, immediately: false)
        XCTAssertEqual(alpha.value, 0.30)
        alpha.update(visible: false, delta: 0.1, immediately: false)
        XCTAssertEqual(alpha.value, 0.30 * (1 + Double.pi) * exp(-Double.pi), accuracy: 0.000_001)
        alpha.update(visible: false, delta: 1, immediately: false)
        XCTAssertEqual(alpha.value, 0)
    }

    func testBlossomSelectionSpringAndSecondaryOpacityAreIndependent() {
        let normal = LyricsAnimationMotion.selectionSpring(gap: nil, kind: .replace, inViewAppend: false, exitOnly: false)
        XCTAssertEqual(normal, AMLLSpringParameters(mass: 1, damping: 18, stiffness: 100))
        XCTAssertEqual(LyricsAnimationMotion.selectionSpring(gap: 0.9, kind: .append, inViewAppend: true, exitOnly: false), normal)
        XCTAssertEqual(LyricsAnimationMotion.selectionSpring(gap: 0.9, kind: .replace, inViewAppend: false, exitOnly: true), normal)
        XCTAssertEqual(LyricsAnimationMotion.selectionSpring(gap: 0.2, kind: .initial, inViewAppend: false, exitOnly: false), normal)
        XCTAssertEqual(LyricsAnimationMotion.selectionSpring(gap: 0.2, kind: .initial, inViewAppend: false, exitOnly: false, heavy: true),
                       AMLLSpringParameters(mass: 2, damping: 50, stiffness: 260))
        let adaptive = LyricsAnimationMotion.selectionSpring(gap: 0.475, kind: .replace, inViewAppend: false, exitOnly: false)
        XCTAssertEqual(adaptive.stiffness, 104.37812837426777, accuracy: 0.000_001)
        for variant in [1, 2] {
            var alpha = LyricsBlossomFocusAlpha()
            alpha.update(focused: true, delta: 0, force: true, variant: variant)
            alpha.update(focused: false, delta: 0.03, force: false, variant: variant)
            XCTAssertGreaterThan(alpha.value.bright, 0.175)
            if variant == 1 { XCTAssertGreaterThan(alpha.value.dark, 0.175) }
            else { XCTAssertEqual(alpha.value.dark, 0.175) }
        }
        var drag = AMLLSourceTransition()
        drag.setTarget(100, duration: 0.25, linear: true)
        drag.update(0.0625)
        XCTAssertEqual(drag.value, 25)
        drag.update(0.125)
        XCTAssertEqual(drag.value, 75)
        drag.update(0.0625)
        XCTAssertEqual(drag.value, 100)
    }

    func testAllBlossomSelectorsReadSongTimingForTheAdaptiveLead() {
        for preset in [LyricsBlossomAnimationOptions.Preset.appleMusic164, .advance, .appleMusic264, .appleMusic27] {
            for timed in [false, true] {
                let lines = (0..<3).map { index -> LyricLine in
                    let start = Double(index) * 2
                    return LyricLine(id: String(index), text: "Line", start: start, end: start + 1.5,
                        words: [.init(text: "Line", start: start, end: start + 1.5)], precision: timed ? .word : .line)
                }
                var options = LyricsBlossomAnimationOptions()
                options.apply(preset)
                var environment = AMLLRenderEnvironment(width: 400, height: 700, screenWidth: 400, fontSize: 32)
                environment.animationStyle = .appleMusic164
                environment.appleMusicAnimation = options
                var engine = AMLLFrameEngine(document: .init(lines: lines), environment: environment,
                                             heights: Array(repeating: 60, count: lines.count))
                _ = engine.render(.init(position: 0.1, playing: true), delta: 0)
                _ = engine.render(.init(position: 0.15, playing: true), delta: 0.05)
                XCTAssertTrue(engine.blossomSchedule?.diagnostic.contains("family=\(options.selectionFamily) adaptive=\(timed)") == true)
            }
        }
    }

    func testBlossomEmphasisUsesGlyphTimingAndDifferentReleasePaths() {
        let model = LyricsBlossomWordEmphasis(text: "Stay", span: 2, glyphCount: 4)
        let first = model.sample(index: 0, elapsed: 0.3, releasedFor: nil, modern: false, emphasis: true)
        let second = model.sample(index: 1, elapsed: 0.3, releasedFor: nil, modern: false, emphasis: true)
        XCTAssertGreaterThan(first.scale, 1)
        XCTAssertLessThan(first.fanOffset, 0)
        XCTAssertEqual(second.scale, 1)
        let legacy = model.sample(index: 0, elapsed: 1, releasedFor: nil, modern: false, emphasis: true)
        let modern = model.sample(index: 0, elapsed: 1, releasedFor: 0, modern: true, emphasis: true)
        let half = model.sample(index: 0, elapsed: 1, releasedFor: 0.125, modern: true, emphasis: true)
        XCTAssertGreaterThan(modern.lift, legacy.lift)
        XCTAssertEqual(half.scale, 1 + (modern.scale - 1) / 2, accuracy: 0.000_001)
        let halfBase = model.sample(index: 0, elapsed: 1, releasedFor: 0.125, modern: true, emphasis: false).lift
        let exitBase = model.sample(index: 0, elapsed: 1, releasedFor: 0, modern: true, emphasis: false).lift
        XCTAssertEqual(half.lift - halfBase, (modern.lift - exitBase) / 2, accuracy: 0.000_001)
        let released = model.sample(index: 0, elapsed: 1, releasedFor: 0.25, modern: true, emphasis: true)
        XCTAssertEqual(released.scale, 1)
        XCTAssertEqual(released.lift, model.sample(index: 0, elapsed: 1, releasedFor: 0.25, modern: true, emphasis: false).lift)
        XCTAssertGreaterThan(model.sample(index: 0, elapsed: 1, releasedFor: 0.25, modern: false, emphasis: true).lift, 0)
        // Latched word float keeps elevated words lifted without dropping back after 3s.
        let ordinary = LyricsBlossomWordEmphasis(text: "hi", span: 0.6, glyphCount: 2)
        for releaseDelay in [0.25, 1.0, 5.0] {
            XCTAssertGreaterThan(ordinary.sample(index: 0, elapsed: 0.6, releasedFor: releaseDelay, modern: true, emphasis: true).lift, 2.5)
        }
        XCTAssertEqual(ordinary.sample(index: 0, elapsed: 0.6, releasedFor: 5.0, modern: true, emphasis: true).lift,
                       LyricsBlossomWordEmphasis.ordinaryLiftAmplitude, accuracy: 0.01)
        let cjk = LyricsBlossomWordEmphasis(text: "歌词", span: 1.2, glyphCount: 2)
        XCTAssertTrue(cjk.eligible)
        XCTAssertEqual(cjk.sample(index: 0, elapsed: 0.9, releasedFor: nil, modern: true, emphasis: true).scale, 1)
        XCTAssertFalse(LyricsBlossomWordEmphasis(text: "espresso", span: 2, glyphCount: 8).eligible)
        XCTAssertEqual(LyricsBlossomRowAppearance.scale(special: false, selected: false, wordVersion: 2), 1)
        XCTAssertEqual(LyricsBlossomRowAppearance.scale(special: true, selected: false, wordVersion: 2), 0.63)
    }

    func testBlossomFourPresetEmphasisMatchesFixedSourceInputs() throws {
        let model = LyricsBlossomWordEmphasis(text: "Hold", span: 2, glyphCount: 4)
        let cjk = LyricsBlossomWordEmphasis(text: "歌词", span: 2, glyphCount: 2)
        var clock = LyricsBlossomEmphasisClock()
        clock.update(time: 9.95, delta: 0, playing: true, refresh: true, reset: true)
        let cases: [(LyricsBlossomAnimationOptions.Preset, Double, Double, Bool)] = [
            (.appleMusic164, 1.5, 0.05, false), (.advance, 1.5, -0.05, false),
            (.appleMusic264, 4.2, -0.05, true), (.appleMusic27, 4.2, -0.05, false),
        ]
        for (preset, lift, local, clearsScaleDelay) in cases {
            var options = LyricsBlossomAnimationOptions()
            options.apply(preset)
            let modern = options.emphasis != 0
            let glyph = model.glyph(index: 1, s0: 0.75, s1: 0.5, s2: 0.2, modern: modern)
            XCTAssertEqual(glyph.lift, lift, accuracy: 0.000_001, preset.title)
            XCTAssertEqual(glyph.scale, 1.084, accuracy: 0.000_001, preset.title)
            XCTAssertEqual(glyph.fanOffset, -0.021, accuracy: 0.000_001, preset.title)
            XCTAssertEqual(cjk.glyph(index: 1, s0: 0.75, s1: 0.5, s2: 0.2, modern: modern).lift, 1.5)
            XCTAssertEqual(try XCTUnwrap(clock.localTime(start: 10, family: options.selectionFamily)), local,
                           accuracy: 0.000_001, preset.title)
            XCTAssertEqual(LyricsBlossomLineSchedule.clearsDelay(wordVersion: options.word, paused: false,
                hidden: false, advanceSatisfied: false), clearsScaleDelay, preset.title)
            let entry = model.sample(index: 1, elapsed: 2, releasedFor: nil, modern: modern,
                                     emphasis: true, elapsedOnEntry: true)
            let tail = model.sample(index: 1, elapsed: model.windowEnd + 0.01, releasedFor: nil,
                                    modern: modern, emphasis: true)
            for settled in [entry, tail] {
                XCTAssertEqual(settled.lift, 3, preset.title)
                XCTAssertEqual(settled.scale, 1, preset.title)
                XCTAssertEqual(settled.fanOffset, 0, preset.title)
            }
            XCTAssertGreaterThan(entry.glow, 0, preset.title)
            XCTAssertEqual(tail.glow, 0, preset.title)
        }
    }

    func testBlossomLayoutsTimedDisplayWordsBeforeClassifyingScalars() throws {
        let xml = """
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div>
        <p begin="0s" end="1.5s"><span begin="0s" end="0.6s">sing</span><span begin="0.6s" end="1.5s">ing</span></p>
        <p begin="3s" end="4.5s"><span begin="3s" end="3.6s">sing</span><span begin="3.6s" end="4.5s">ing!</span></p>
        <p begin="6s" end="7.5s"><span begin="6s" end="6.6s">sing</span><span begin="6.6s" end="7.5s">ing </span></p>
        <p begin="9s" end="9.4s"><span begin="9s" end="9.4s">啊呀</span></p>
        <p begin="11s" end="13.4s"><span begin="11s" end="13s">aaaaaaaaa</span><span begin="13s" end="13.4s">b</span></p>
        <p begin="14s" end="16s"><span begin="14s" end="16s">aaaaaaaaa</span></p>
        <p begin="17s" end="19s"><span begin="17s" end="19s">aaaaaaaaa-b</span></p>
        <p begin="20s" end="22s"><span begin="20s" end="22s">e&#x301;marexy</span></p>
        </div></body></tt>
        """
        let lines = try TTMLLyricsParser.parse(xml, duration: 24)
        XCTAssertEqual(lines.count, 8)
        let configuration = LyricsRenderConfiguration()
        func units(_ index: Int) -> [LyricsBlossomEmphasisLayout.Unit] {
            let line = lines[index]
            return LyricsBlossomEmphasisLayout.units(in: AMLLCoreTextLayout(line: line, width: 400,
                font: .systemFont(ofSize: 32), configuration: configuration), line: line)
        }
        let ordinary = try XCTUnwrap(units(0).first)
        XCTAssertEqual(ordinary.text, "singing")
        XCTAssertEqual(ordinary.glyphs.count, 7)
        XCTAssertEqual(ordinary.model.span, 1.5)
        XCTAssertEqual(ordinary.model.sourceSpan, 0.9, accuracy: 0.000_001)
        XCTAssertEqual(ordinary.model.scaleCap, 1.07, accuracy: 0.000_001)
        XCTAssertFalse(ordinary.model.canDrawHistory)
        XCTAssertTrue(units(1).isEmpty)
        XCTAssertTrue(units(2).isEmpty)
        let cjk = try XCTUnwrap(units(3).first)
        XCTAssertEqual(cjk.text, "啊呀")
        XCTAssertEqual(cjk.model.scaleCap, 1)
        XCTAssertEqual(cjk.model.glowMaximum, 0)
        let dual = try XCTUnwrap(units(4).first)
        XCTAssertEqual(dual.kind, .dualASCII)
        XCTAssertEqual(dual.glyphs.count, 1)
        XCTAssertEqual(dual.text, "aaaaaaaaa")
        XCTAssertTrue(units(5).isEmpty)
        XCTAssertEqual(units(6).first?.text, "aaaaaaaaa-")
        XCTAssertTrue(units(7).isEmpty)
    }

    func testBlossomCompleteWordMotionMatchesReferenceTrajectoryCheckpoint() {
        let model = LyricsBlossomWordEmphasis(text: "Hold", span: 2, glyphCount: 4)
        let cases: [(LyricsBlossomAnimationOptions.Preset, Double, Double, Double)] = [
            (.appleMusic164, 2.371459, 1.110668, 0.304628), (.advance, 2.208212, 1.103050, 0.292161),
            (.appleMusic264, 5.520531, 1.103050, 0.292161), (.appleMusic27, 5.520531, 1.103050, 0.292161),
        ]
        for (preset, lift, scale, glow) in cases {
            var options = LyricsBlossomAnimationOptions(); options.apply(preset)
            let modern = options.emphasis != 0
            var motion = LyricsBlossomEmphasisMotion(model, ascii: false)
            for frame in 0...80 {
                let clock = Float(Double(frame) / 60) + (options.selectionFamily == 3 ? 0.1 : 0)
                motion.tick(time: Double(clock - Float(0.3)), delta: 1.0 / 60, modern: modern)
            }
            XCTAssertEqual(motion.pose(0).lift, lift, accuracy: 0.000_025, preset.title)
            XCTAssertEqual(motion.pose(0).scale, scale, accuracy: 0.000_025, preset.title)
            XCTAssertEqual(motion.glowOpacity, glow, accuracy: 0.000_025, preset.title)
            motion.leave(modern: modern)
            motion.tick(time: 1.08, delta: 0.125, modern: modern)
            if modern {
                XCTAssertEqual(motion.glowOpacity, glow / 2, accuracy: 0.000_025)
                XCTAssertEqual(motion.pose(0).scale, 1 + (scale - 1) / 2, accuracy: 0.000_025)
                motion.leave(modern: modern)
                motion.tick(time: 1.2, delta: 0.125, modern: modern)
                XCTAssertFalse(motion.window)
                XCTAssertEqual(motion.glowOpacity, 0)
            } else {
                XCTAssertTrue(motion.window)
                XCTAssertGreaterThan(motion.glowOpacity, glow)
            }
        }
    }

    func testBlossomCanvasPaintsOneStationaryHaloForTheMergedWord() throws {
        let canvas = AMLLNativeCanvas(frame: .init(x: 0, y: 0, width: 402, height: 700))
        let window = UIWindow(frame: canvas.bounds)
        window.addSubview(canvas)
        defer { canvas.stop(); canvas.removeFromSuperview() }
        let timed = LyricLine(id: "merged", text: "singing", start: 0, end: 1.5,
            words: [.init(text: "sing", start: 0, end: 0.6), .init(text: "ing", start: 0.6, end: 1.5)], precision: .word)
        let document = LyricsDocument(candidate: .init(source: .apple, sourceID: "merged-halo", title: "Halo", artists: []),
            lines: [timed], language: "en", selectionReason: "Merged emphasis regression")
        var configuration = LyricsRenderConfiguration()
        configuration.selectAnimationStyle(.appleMusic164)
        configuration.emphasizeWords = true; configuration.blurInactive = false
        configuration.hdr = .init(enabled: false)
        var time = 0.0
        canvas.position = { time }
        canvas.configure(document: document, configuration: configuration,
                         input: .init(position: time, playing: true), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)
        for frame in 1...54 {
            time = Double(frame) / 60
            canvas.advanceFrame(delta: 1.0 / 60)
        }
        func halos(_ layer: CALayer) -> [CALayer] {
            (layer.name == "blossomEmphasis" && layer.opacity > 0 ? [layer] : [])
                + (layer.sublayers ?? []).flatMap(halos)
        }
        let visible = halos(canvas.layer)
        XCTAssertEqual(visible.count, 1)
        let halo = try XCTUnwrap(visible.first)
        XCTAssertGreaterThan(halo.shadowOpacity, 0.01)
        XCTAssertEqual(halo.shadowOffset, .zero)
        XCTAssertEqual(halo.shadowRadius, 5, accuracy: 0.01)
        let ink = try XCTUnwrap(halo.sublayers?.first)
        let mask = try XCTUnwrap(ink.mask as? CAGradientLayer)
        XCTAssertEqual(mask.frame, ink.bounds)
        let pieces = try XCTUnwrap(ink.sublayers)
        XCTAssertEqual(pieces.count, 7)
        XCTAssertTrue(pieces.allSatisfy { $0.shadowOpacity == 0 && $0.mask == nil })
        XCTAssertGreaterThan(Set(pieces.map { $0.affineTransform().ty }).count, 1)
        XCTAssertLessThan(pieces.map { $0.affineTransform().ty }.min() ?? 0, -1.0)
        XCTAssertEqual(LyricsBlossomEmphasisPaint.glowOpacity(0.25, paintAlpha: 0.01), 0)
        XCTAssertEqual(LyricsBlossomEmphasisPaint.glowOpacity(0.35, paintAlpha: 0.5), 89.0 / 255)
    }

    func testBlossomHDRBlursTheMaskedUnionOnceAndPreservesExtendedInk() throws {
        let renderer = try XCTUnwrap(LyricsHDRRenderer())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
            width: 4, height: 4, mipmapped: false)
        descriptor.storageMode = .shared; descriptor.usage = .shaderRead
        let atlas = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        [UInt8](repeating: 255, count: 64).withUnsafeBytes { bytes in
            atlas.replace(region: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0,
                          withBytes: bytes.baseAddress!, bytesPerRow: 16)
        }
        let width = 32, height = 16
        let targetDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
            width: width, height: height, mipmapped: false)
        targetDescriptor.storageMode = .shared; targetDescriptor.usage = .renderTarget
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: targetDescriptor))
        let scratch = try XCTUnwrap(renderer.emphasisScratch(size: .init(width: width, height: height)))
        let quad: [(Float, Float)] = [(-1, 1), (-1, -1), (1, 1), (1, 1), (-1, -1), (1, -1)]
        let geometry = quad.map { x, y in
            LyricsHDRRenderer.Vertex(position: .init(x * 0.5, y * 0.5), uv: .init((x + 1) / 2, (1 - y) / 2),
                mask: .zero, appearance: .init(0.001, 1, 1, 1))
        }
        let paint = quad.map { x, y in
            LyricsHDRRenderer.Vertex(position: .init(x, y), uv: .init((x + 1) / 2, (1 - y) / 2),
                mask: .init(x, 0), appearance: .init(0.001, 0, 0.8, 1.2),
                sourceInk: .init(1.2, 1.2), composition: .init(1, 0))
        }
        func output(_ mode: Float, value: Float) -> [LyricsHDRRenderer.Vertex] {
            quad.map { x, y in
                .init(position: .init(x, y), uv: .init((x + 1) / 2, (1 - y) / 2), mask: .zero,
                      appearance: .zero, composition: .init(mode, value))
            }
        }
        let vertices = geometry + geometry + paint + output(3, value: 0.35) + output(2, value: 0)
        let word = LyricsHDRRenderer.EmphasisPass(silhouette: 0..<12, paint: 12..<18, shadow: 18..<24,
                                                 output: 24..<30, sigma: 1.5)
        let command = try XCTUnwrap(renderer.render(vertices: vertices, glyphs: atlas, target: target,
                                                   base: 0..<0, emphasis: [word], scratch: scratch))
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var pixels = [UInt16](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { bytes in
            target.getBytes(bytes.baseAddress!, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        func pixel(_ x: Int, _ channel: Int) -> Float { Float(Float16(bitPattern: pixels[(8 * width + x) * 4 + channel])) }
        XCTAssertGreaterThan(pixel(12, 0), 0.95)
        XCTAssertGreaterThan(pixel(16, 3), 0.03, "The halo can bleed beyond the stationary paint boundary")
        XCTAssertLessThan(pixel(16, 3), 0.35, "Two identical stamps must produce just one halo")
        XCTAssertEqual(pixel(25, 3), 0, accuracy: 0.002, "The unpainted half cannot seed its own halo")
    }

    func testBlossomSpringAgesAdvanceBetweenSelectionPulsesAndFreezeWhenPaused() throws {
        let store = LyricsBlossomRunStore()
        let model = LyricsBlossomWordEmphasis(text: "Hold", span: 2, glyphCount: 4)
        var timing = LyricsBlossomWordEmphasis.Timing()
        func sample() throws -> LyricsBlossomWordEmphasis.Sample {
            let clock = store.emphasisClock
            let time = try XCTUnwrap(clock.localTime(start: 10, family: 3))
            let ages = timing.update(time: time, clock: clock, glyph: model.step, hold: model.hold,
                                     glowEnd: model.glowEnd, second: model.secondaryStart)
            return model.sample(index: 0, elapsed: time, releasedFor: nil, modern: false, emphasis: true, ages: ages)
        }
        store.beginFrame(.init(time: 10.08, delta: 0, playing: true, revision: 0, family: 3))
        XCTAssertEqual(try sample().scale, 1)
        store.beginFrame(.init(time: 10.11, delta: 0.03, playing: true, revision: 0, family: 3))
        let first = try sample()
        XCTAssertGreaterThan(first.scale, 1)
        store.beginFrame(.init(time: 10.13, delta: 0.017, playing: true, revision: 0, family: 3, refreshClock: false))
        XCTAssertEqual(store.emphasisClock.mediaTime, Float(10.11))
        let continued = try sample()
        XCTAssertGreaterThan(continued.scale, first.scale)
        store.beginFrame(.init(time: 10.13, delta: 0.04, playing: false, revision: 0, family: 3, refreshClock: false))
        XCTAssertEqual(try sample().scale, continued.scale)

        let epoch = store.emphasisEpoch
        store.beginFrame(.init(time: 7, delta: 0.01, playing: true, revision: 1, family: 3, refreshClock: false))
        XCTAssertNotEqual(store.emphasisEpoch, epoch)
        XCTAssertEqual(store.emphasisClock.mediaTime, Float(7))
        XCTAssertEqual(store.emphasisClock.springTime, 0)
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
            while time < 2.5 {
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
        XCTAssertEqual(options.matchedPreset, .appleMusic273Native)
        options.apply(.appleMusic164)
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
        XCTAssertEqual(LyricsBlossomAnimationOptions.Control.word.choices.map(\.value), [0, 1, 3, 4, 2])
        XCTAssertEqual(LyricsBlossomAnimationOptions.Control.word.choices.map(\.title), ["16.4", "26.4", "27", "27.0 Native", "关闭"])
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
        options.apply(.appleMusic164)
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
        XCTAssertEqual(restored.configuration.appleMusicAnimation?.matchedPreset, .appleMusic273Native)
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
        var apple164 = LyricsBlossomAnimationOptions()
        apple164.apply(.appleMusic164)
        phoneConfig.appleMusicAnimation = apple164
        XCTAssertEqual(phoneConfig.resolvedWordGradientWidthInEms, 0.7, accuracy: 0.000_001)
        XCTAssertEqual(phoneConfig.wordFloatLiftUnit(fontPointSize: 32, isBackground: false) * 0.05, 2.3, accuracy: 0.000_001)
        XCTAssertEqual(phoneConfig.wordFloatLiftUnit(fontPointSize: 32, isBackground: true) * 0.1, 2.3, accuracy: 0.000_001)

        var nonCalibrated = phoneConfig
        var customOptions = LyricsBlossomAnimationOptions()
        customOptions.apply(.appleMusic264)
        nonCalibrated.appleMusicAnimation = customOptions
        XCTAssertEqual(nonCalibrated.resolvedWordGradientWidthInEms, 0.7, accuracy: 0.000_001)
        XCTAssertEqual(nonCalibrated.wordFloatLiftUnit(fontPointSize: 32, isBackground: false), 32 * 1.15, accuracy: 0.000_001)

        let tabletLayout = TabletLyricsLayout(size: CGSize(width: 1194, height: 834), showsLyrics: true)
        let padConfig = tabletLayout.typography.configuration(phoneConfig, in: CGSize(width: 1194, height: 834))
        XCTAssertEqual(padConfig.resolvedWordGradientWidthInEms, 0.5, accuracy: 0.000_001)
    }

    func testProductionCanvasApple164LatchesLiftAndUsesPhone07EmFeather() throws {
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
        var apple164 = LyricsBlossomAnimationOptions()
        apple164.apply(.appleMusic164)
        configuration.appleMusicAnimation = apple164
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
        let expectedFeather = Double(expectedFont.lineHeight) * 0.7
        XCTAssertNil(canvas.layer.mask?.mask)

        let row0Singing = try XCTUnwrap(findRow("l0", in: canvas))
        let singingPieces = visiblePieceLayers(in: row0Singing).sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertGreaterThanOrEqual(singingPieces.count, 6)
        // First word finished > 1s after start, so its letters are lifted past -2.0 pt toward -2.3 pt.
        XCTAssertLessThan(singingPieces[0].affineTransform().ty, -2.0)
        XCTAssertGreaterThanOrEqual(singingPieces[0].affineTransform().ty, -2.35)
        // Last word ("two") is mid-fill at t=2.2, exposing the local raster feather.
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
            XCTAssertEqual(piece.affineTransform().ty, -2.3, accuracy: 0.05)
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

    func testBlossomEmphasisSoftRewindMidWordEntryAndModernFlatDepartureHalo() throws {
        XCTAssertEqual(LyricsAnimationStyle.appleMusic164.title, "Apple Music")
        let decodedStyle = try JSONDecoder().decode(LyricsAnimationStyle.self, from: Data(#""appleMusic164""#.utf8))
        XCTAssertEqual(decodedStyle, .appleMusic164)

        // 1. Progress scrubbing before a started word smoothly glides springs back down via softRewind.
        let model = LyricsBlossomWordEmphasis(text: "Hold", span: 2, glyphCount: 4)
        var motion = LyricsBlossomEmphasisMotion(model, ascii: false)
        for frame in 1 ... 45 {
            motion.tick(time: Double(frame) / 60, delta: 1.0 / 60, modern: true, softRewind: true)
        }
        XCTAssertGreaterThan(motion.pose(0).scale, 1.02)
        XCTAssertGreaterThan(motion.pose(0).lift, 1.0)
        motion.tick(time: -0.1, delta: 1.0 / 60, modern: true, softRewind: true)
        XCTAssertTrue(motion.isSoftRewinding)
        let afterFirstRewindLift = motion.pose(0).lift
        XCTAssertGreaterThan(afterFirstRewindLift, 0.2)
        for _ in 0 ..< 180 where motion.isSoftRewinding {
            motion.tick(time: -0.1, delta: 1.0 / 60, modern: true, softRewind: true)
        }
        XCTAssertFalse(motion.isSoftRewinding)
        XCTAssertFalse(motion.window)

        // 2. Modern 250ms cancellation contracts history samples in-place alongside live glyph poses.
        var cancelling = LyricsBlossomEmphasisMotion(model, ascii: false)
        for frame in 1 ... 54 {
            cancelling.tick(time: Double(frame) / 60, delta: 1.0 / 60, modern: true)
        }
        cancelling.leave(modern: true)
        cancelling.tick(time: 1.025, delta: 0.125, modern: true)
        XCTAssertTrue(cancelling.isCancelling)
        let contractedHistory = try XCTUnwrap(cancelling.historicalPose(0))
        XCTAssertLessThan(contractedHistory.scale, 1.14)
        XCTAssertGreaterThan(cancelling.pose(0).scale, 1)
        cancelling.tick(time: 1.15, delta: 0.125, modern: true)
        XCTAssertFalse(cancelling.isCancelling)
        XCTAssertNil(cancelling.historicalPose(0))

        // 3. Preset 26.4 flatDeparture cuts the gradient overlay while letting the base pass contract the halo.
        let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 402, height: 700))
        let window = UIWindow(frame: canvas.bounds)
        window.addSubview(canvas)
        defer { canvas.stop(); canvas.removeFromSuperview(); window.isHidden = true }

        let lines = [
            LyricLine(id: "first", text: "singing", start: 0.0, end: 1.5,
                      words: [.init(text: "sing", start: 0.0, end: 0.6), .init(text: "ing", start: 0.6, end: 1.5)],
                      precision: .word),
            LyricLine(id: "second", text: "next", start: 1.6, end: 3.0,
                      words: [.init(text: "next", start: 1.6, end: 3.0)], precision: .word),
        ]
        let document = LyricsDocument(candidate: .init(source: .apple, sourceID: "modern-halo", title: "Modern Halo", artists: []),
                                      lines: lines, language: "en", selectionReason: "26.4 flatDeparture halo")
        var configuration = LyricsRenderConfiguration()
        configuration.selectAnimationStyle(.appleMusic164)
        var options = LyricsBlossomAnimationOptions()
        options.apply(.appleMusic264)
        configuration.appleMusicAnimation = options
        configuration.emphasizeWords = true
        configuration.blurInactive = false
        configuration.hdr = .init(enabled: false)

        func findRow(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == "lyricRow." + id { return view }
            for subview in view.subviews {
                if let match = findRow(id, in: subview) { return match }
            }
            return nil
        }
        func firstHalo(in root: CALayer) -> CALayer? {
            if root.name == "blossomEmphasis" { return root }
            for child in root.sublayers ?? [] {
                if let match = firstHalo(in: child) { return match }
            }
            return nil
        }

        var currentTime = 0.0
        canvas.position = { currentTime }
        canvas.configure(document: document, configuration: configuration,
                         input: .init(position: currentTime, playing: true), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)

        var sawFlatDepartureHalo = false
        for frame in 1 ... 120 {
            currentTime = Double(frame) / 60
            canvas.configure(document: document, configuration: configuration,
                             input: .init(position: currentTime, playing: true), active: false, reduceMotion: false)
            canvas.advanceFrame(delta: 1.0 / 60)
            if let row0 = findRow("first", in: canvas),
               row0.layer.sublayers?.contains(where: { $0.name == "blossomRunFill" }) == true,
               let halo = firstHalo(in: row0.layer), !halo.isHidden, halo.shadowOpacity > 0.01 {
                sawFlatDepartureHalo = true
                break
            }
        }
        XCTAssertTrue(sawFlatDepartureHalo, "Base pass must keep contracting halo visible after 26.4 cuts overlay")
    }
}

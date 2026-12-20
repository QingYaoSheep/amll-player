@testable import AMLLPlayer
import UIKit
import XCTest

@MainActor
final class LyricsXNativeEngineTests: XCTestCase {
    // MARK: - 1. Emphasis Eligibility, UTF-16 Length, Language Restriction & CJK Toggle

    func testAccentEligibilityUTF16LengthAndLanguageToggle() throws {
        let cases: [(text: String, duration: Double, enabled: Bool, factor: Double)] = [
            ("abcdefg", 1.0, false, 0),
            ("abcdefg", 1.5, true, 0.5),
            ("abcdefgh", 2.0, false, 0),
            ("abcdef😀", 2.0, false, 0), // 6 + 2 = 8 UTF-16 code units -> excluded
            ("abcde😀", 3.5, true, 1.0),  // 5 + 2 = 7 UTF-16 code units -> eligible, saturated at 1.0
            ("x", 2.0, true, 1.0),
        ]
        for entry in cases {
            let accent = LyricsXNativeAccent(
                start: 0, end: entry.duration, utf16Length: entry.text.utf16.count,
                language: "en", isBackground: false
            )
            if entry.enabled {
                let unwrapped = try XCTUnwrap(accent, "Expected \(entry.text) (\(entry.duration)s) to be eligible")
                XCTAssertEqual(unwrapped.factor, entry.factor, accuracy: 1e-9)
            } else {
                XCTAssertNil(accent, "Expected \(entry.text) (\(entry.duration)s) to be excluded")
            }
        }

        // Strict iOS 27 default excludes ar, he, zh, ja.
        for lang in ["ar", "he-IL", "zh-Hans", "zh-Hant", "ja"] {
            XCTAssertNil(LyricsXNativeAccent(start: 0, end: 2.0, utf16Length: 1, language: lang, isBackground: false, allowCJK: false))
        }
        // CJK toggle unlocks zh and ja while keeping ar and he excluded.
        for lang in ["zh-Hans", "ja"] {
            let unlocked = try XCTUnwrap(LyricsXNativeAccent(start: 0, end: 2.0, utf16Length: 2, language: lang, isBackground: false, allowCJK: true))
            XCTAssertEqual(unlocked.scale, 1.14, accuracy: 1e-9)
            XCTAssertEqual(unlocked.glowOpacity, 0.4, accuracy: 1e-6)
        }
        for lang in ["ar", "he-IL"] {
            XCTAssertNil(LyricsXNativeAccent(start: 0, end: 2.0, utf16Length: 2, language: lang, isBackground: false, allowCJK: true))
        }
        // Background vocals never emphasize.
        XCTAssertNil(LyricsXNativeAccent(start: 0, end: 2.0, utf16Length: 2, language: "en", isBackground: true))
    }

    func testAccentGlyphPlanAndAnchorCompensationMatchReconstructedFormulas() throws {
        // Mirrors test.mjs word "ros": duration 1.5, N = 3, width = 30, height = 20, glyphs at x = 0, 10, 20, y = 10.
        let accent = try XCTUnwrap(LyricsXNativeAccent(start: 0, end: 1.5, utf16Length: 3, language: "en", isBackground: false))
        XCTAssertEqual(accent.scale, 1.07, accuracy: 1e-9)
        XCTAssertEqual(Double(accent.glowOpacity), 0.20, accuracy: 1e-6)
        XCTAssertEqual(accent.glowRadius, 5.0, accuracy: 1e-9)

        let wordSize = CGSize(width: 30, height: 20)
        for i in 0 ..< 3 {
            let plan = accent.glyphPlan(index: i, count: 3, origin: CGPoint(x: Double(i * 10), y: 10), wordSize: wordSize)
            XCTAssertEqual(plan.startDelay, 0.2 * Double(i + 1), accuracy: 1e-9)
            XCTAssertEqual(plan.returnDelay, 1.2 + Double(i) * 0.2, accuracy: 1e-9)
            XCTAssertEqual(plan.restore.y, 8.0, accuracy: 1e-9)
            XCTAssertEqual(plan.riseAnchor, CGPoint(x: 0.5, y: 1.0))
            XCTAssertEqual(plan.restoreAnchor, CGPoint(x: 0.5, y: 0.5))
            if i == 0 {
                XCTAssertEqual(Double(plan.target.x), -0.525, accuracy: 1e-9)
                XCTAssertEqual(Double(plan.target.y), 2.825, accuracy: 1e-9)
            }
        }
        // Response saturates at 3.0s for long 5s notes.
        let longAccent = try XCTUnwrap(LyricsXNativeAccent(start: 0, end: 5.0, utf16Length: 1, language: "en", isBackground: false))
        XCTAssertEqual(longAccent.riseSpring.stiffness, pow(2 * Double.pi / 3.0, 2), accuracy: 1e-9)

        // Frame-driven accent motion rises with glow, scales > 1, then settles back to -2pt lift & 0 glow.
        let wordBounds = CGRect(x: 0, y: 0, width: 30, height: 20)
        let inputs = (0 ..< 3).map { i in
            LyricsXNativeAccentMotion.GlyphInput(
                rect: CGRect(x: CGFloat(i * 10), y: 10, width: 10, height: 10),
                wordLocalOrigin: CGPoint(x: CGFloat(i * 10), y: 10)
            )
        }
        var motion = LyricsXNativeAccentMotion(accent: accent, wordBounds: wordBounds, glyphs: inputs)
        var peakScale = 1.0
        var peakGlow = 0.0
        for frame in 1 ... 360 {
            let t = Double(frame) / 60.0
            motion.step(localElapsed: t, delta: 1.0 / 60.0)
            peakGlow = max(peakGlow, motion.glowOpacity)
            for stamp in motion.stamps() {
                peakScale = max(peakScale, Double(stamp.transform.a))
            }
        }
        XCTAssertGreaterThan(peakScale, 1.03)
        XCTAssertGreaterThan(peakGlow, 0.10)
        XCTAssertLessThan(motion.glowOpacity, 0.01)
        for stamp in motion.stamps() {
            XCTAssertEqual(Double(stamp.transform.a), 1.0, accuracy: 0.01)
            XCTAssertEqual(Double(stamp.transform.ty), -2.0, accuracy: 0.05)
        }
    }

    // MARK: - 2. Line Springs, Position Plan, Blur, Colors & Interlude Dot Timing

    func testSpringsPositionPlanBlurColorsAndInterludeDots() throws {
        let gapCases: [(gap: Double, response: Double, ratio: Double)] = [
            (-2.0, 0.48, 0.90),
            (0.20, 0.48, 0.90),
            (0.475, 0.615, 0.84),
            (0.75, 0.75, 0.78),
            (4.0, 0.75, 0.78),
        ]
        for c in gapCases {
            let spring = LyricsXNativeSpring.lineSpring(gap: c.gap, timedWords: true)
            XCTAssertEqual(spring.stiffness, pow(2 * Double.pi / c.response, 2), accuracy: 1e-9)
            XCTAssertEqual(spring.damping, 4 * Double.pi * c.ratio / c.response, accuracy: 1e-9)
        }
        XCTAssertEqual(LyricsXNativeSpring.lineSpring(gap: nil, timedWords: true), LyricsXNativeSpring(1, 100, 18))
        XCTAssertEqual(LyricsXNativeSpring.lineSpring(gap: 0.4, timedWords: false), LyricsXNativeSpring(1, 100, 18))
        XCTAssertEqual(LyricsXNativeSpring.lift, LyricsXNativeSpring(1, 14, 7))
        XCTAssertEqual(LyricsXNativeSpring.tap, LyricsXNativeSpring(2, 260, 50))
        XCTAssertEqual(LyricsXNativeSpring.translationIn, LyricsXNativeSpring(1, 150, 30))
        XCTAssertEqual(LyricsXNativeSpring.translationOut, LyricsXNativeSpring(1, 130, 30))

        let plan = LyricsXNativeSpring.positionPlan(gap: 0.1, timedWords: true, rank: 3, now: 3.25, end: 4.0, settlingDuration: 0.5)
        XCTAssertEqual(plan.delay, 0.10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(plan.durationOverride), 0.25, accuracy: 1e-9)
        let tapPlan = LyricsXNativeSpring.positionPlan(gap: nil, timedWords: false, special: true, rank: 1, now: 0, end: 4, settlingDuration: 0.5)
        XCTAssertEqual(tapPlan.spring, LyricsXNativeSpring(2, 260, 50))
        XCTAssertNil(tapPlan.durationOverride)

        // Native blur cap = 4pt, exit remove = 3pt, high contrast skips positive writes.
        XCTAssertEqual(LyricsAnimationBlur.native273(distance: 7), 4.0, accuracy: 1e-9)
        XCTAssertEqual(LyricsAnimationBlur.native273(distance: 3), 3.0, accuracy: 1e-9)
        XCTAssertEqual(LyricsAnimationBlur.native273(distance: 7, removing: true), 3.0, accuracy: 1e-9)
        XCTAssertEqual(LyricsAnimationBlur.native273(distance: 2, increasedContrast: true), 0.0, accuracy: 1e-9)
        XCTAssertEqual(LyricsAnimationBlur.native273(distance: 0, enabled: false), 0.0, accuracy: 1e-9)

        // Default iPhone blur level 5 maps 27.0 Native to exact 4pt and scales proportionally with slider.
        var config = LyricsRenderConfiguration()
        config.selectAnimationStyle(.appleMusic164)
        XCTAssertEqual(config.resolvedLyricBlurMaximum(isPad: false), 4.0, accuracy: 1e-9)
        config.lyricBlurLevel = 10
        XCTAssertEqual(config.resolvedLyricBlurMaximum(isPad: false), 6.0, accuracy: 1e-9)

        // Colors: normal vs increasedContrast.
        let normal = LyricsXNativeColors.palette(increasedContrast: false)
        XCTAssertEqual(normal.deselected, .init(color: .white, alpha: 0.175))
        XCTAssertEqual(normal.upcoming, .init(color: .white, alpha: 0.35))
        XCTAssertEqual(normal.scroll, .init(color: .white, alpha: 0.40))
        let high = LyricsXNativeColors.palette(increasedContrast: true)
        XCTAssertEqual(high.secondaryUpcoming, .init(color: .label, alpha: 0.65))
        XCTAssertEqual(high.primaryGradient, .init(color: .tint, alpha: 1.0))

        // Interlude dotTiming matches test.mjs (0, 10.8) -> first: 1, interval: 8/3, halfCycle: 2.25, width: 52.
        let dots = LyricsXNativeInterlude.dotTiming(start: 0, end: 10.8)
        XCTAssertEqual(dots.first, 1.0, accuracy: 1e-9)
        XCTAssertEqual(dots.interval, 8.0 / 3.0, accuracy: 1e-9)
        XCTAssertEqual(dots.halfCycle ?? 0, 2.25, accuracy: 1e-9)
        XCTAssertEqual(dots.width, 52.0, accuracy: 1e-9)
    }

    // MARK: - 3. Three-Exit Selection & 542-Frame Dual-Scenario Replay (handoff & overlap)

    func testSelectionThreeExitsAnd542FrameReplayMatchTestMjs() {
        typealias Row = LyricsXNativeSelection.Row
        let a = Row(index: 0, start: 0, end: 4)
        let b = Row(index: 1, start: 4, end: 6)
        let c = Row(index: 2, start: 10, end: 13)
        let long = Row(index: 0, start: 0, end: 7)
        let over = Row(index: 1, start: 3, end: 7)

        func run(_ now: Double, active: [Row] = [a], next: Row = b, spatialOffset: Double = 0) -> LyricsXNativeSelection.StepResult {
            var sel = LyricsXNativeSelection(lines: [a, next], timedWords: true)
            sel.active = active
            sel.next = 1
            return sel.update(at: now, spatialOffset: spatialOffset, settlingOverride: 0.5)
        }

        XCTAssertEqual(run(3.25).events, [])
        XCTAssertEqual(run(3.30).events, [.finish(0)])
        XCTAssertEqual(run(3.50).events, [.finish(0)])
        XCTAssertEqual(run(3.55).events, [.finish(0), .replace(1)])
        XCTAssertEqual(run(3.0, active: [long], next: over).events, [])
        XCTAssertEqual(run(3.001, active: [long], next: over).events, [.append(1)])
        XCTAssertEqual(run(3.001, active: [long], next: Row(index: 1, start: 3, end: 7, kind: .instrumental)).events, [])
        XCTAssertEqual(run(3.6, active: [a, over], next: c).events, [.remove(0)])
        XCTAssertEqual(run(3.5, active: [a, over], next: c).events, [])
        XCTAssertEqual(run(3.6, active: [Row(index: 0, start: 0, end: 7, primaryEnd: 3.6)], next: b).events, [.finish(0), .replace(1)])
        XCTAssertEqual(run(3.6, active: [a], next: b, spatialOffset: 0.3).events, [.finish(0)])

        var bindSel = LyricsXNativeSelection(lines: [a, b])
        bindSel.bind(at: 3.95)
        XCTAssertEqual(bindSel.active, [b])
        bindSel.bind(at: -0.2)
        XCTAssertEqual(bindSel.active, [])

        // 542-frame replay (271 frames handoff + 271 frames overlap) matching test.mjs lines 98-115.
        var finishLoadFrames: [Int] = []
        var appendFrames: [Int] = []
        var replaceFrames: [Int] = []
        var removeFrames: [Int] = []

        for rows in [[a, b, c], [a, over, c]] {
            var sel = LyricsXNativeSelection(lines: rows, timedWords: true)
            sel.bind(at: 0)
            var row0Mask = LyricsXNativeMask(
                start: 0, end: 4,
                segments: [.init(start: 0, end: 4, wordX: 0, syllable: CGRect(x: 0, y: 0, width: 60, height: 20),
                                 wordLength: 3, text: "ros", nextWordX: nil, range: NSRange(location: 0, length: 3))],
                width: 60, padding: 6.4
            )
            for frame in 0 ... 270 {
                let now = Double(frame) / 60.0
                if sel.active.contains(where: { $0.index == 0 }) {
                    _ = row0Mask.step(time: now, wall: now, delta: frame == 0 ? 0 : 1.0 / 60.0)
                }
                let result = sel.update(at: now, settlingOverride: 0.5)
                if result.events.contains(.finish(0)), row0Mask.finish(wall: now) != nil {
                    finishLoadFrames.append(frame)
                }
                if result.events.contains(where: { if case .append = $0 { return true }; return false }) {
                    appendFrames.append(frame)
                }
                if result.events.contains(where: { if case .replace = $0 { return true }; return false }) {
                    replaceFrames.append(frame)
                }
                if result.events.contains(where: { if case .remove = $0 { return true }; return false }) {
                    removeFrames.append(frame)
                }
            }
        }
        XCTAssertEqual(finishLoadFrames, [196, 211])
        XCTAssertEqual(appendFrames, [181])
        XCTAssertEqual(replaceFrames, [211])
        XCTAssertEqual(removeFrames, [211])

        // Scroll gate matches test.mjs lines 77-78.
        XCTAssertFalse(LyricsXNativeSelection.canScroll(tracking: true, dragging: false, needsTap: false, snap: false, blocked: false, allowAfterScroll: true))
        XCTAssertTrue(LyricsXNativeSelection.canScroll(tracking: false, dragging: true, needsTap: true, snap: true, blocked: false, allowAfterScroll: true))
    }

    // MARK: - 4. 30pt Feather Mask, Overshoot Fractions, Finish Lock & Backward Suppression

    func testMaskFeatherFractionsBackwardThresholdAndRTL() throws {
        let padding = LyricsXNativeMask.inset(ascent: 16, descent: 4, height: 20)
        XCTAssertEqual(Double(padding), 6.4, accuracy: 1e-9)

        XCTAssertEqual(LyricsXNativeMask.progress(previous: 4.0, time: 3.51), 4.0)
        XCTAssertEqual(LyricsXNativeMask.progress(previous: 4.0, time: 3.50), 3.50)
        XCTAssertEqual(LyricsXNativeMask.progress(previous: 4.0, time: 4.01), 4.01)

        XCTAssertEqual(LyricsXNativeMask.featherFraction(terminal: true, wordLength: 5, text: "hello", hasNext: false), 1.0)
        XCTAssertEqual(LyricsXNativeMask.featherFraction(terminal: false, wordLength: 2, text: "ab", hasNext: true), 0.5)
        XCTAssertEqual(LyricsXNativeMask.featherFraction(terminal: false, wordLength: 4, text: "ro", hasNext: true), 0.25)
        XCTAssertEqual(LyricsXNativeMask.featherFraction(terminal: false, wordLength: 4, text: "abc", hasNext: true), 0.12)

        let segments: [LyricsXNativeMask.Segment] = [
            .init(start: 0, end: 0.7, wordX: 0, syllable: CGRect(x: 0, y: 0, width: 18, height: 20),
                  wordLength: 3, text: "ro", nextWordX: nil, range: NSRange(location: 0, length: 2)),
            .init(start: 0.7, end: 1.5, wordX: 0, syllable: CGRect(x: 18, y: 0, width: 12, height: 20),
                  wordLength: 3, text: "s", nextWordX: 40, range: NSRange(location: 2, length: 1)),
            .init(start: 2.0, end: 4.0, wordX: 40, syllable: CGRect(x: 0, y: 0, width: 20, height: 20),
                  wordLength: 2, text: "ab", nextWordX: nil, range: NSRange(location: 4, length: 2)),
        ]
        var mask = LyricsXNativeMask(start: 0, end: 4.0, segments: segments, width: 60, padding: padding)
        // step adds +0.1s headstart internally, so pass -1.1 to test t < start.
        let resetChange = try XCTUnwrap(mask.step(time: -1.1, wall: 0))
        XCTAssertEqual(resetChange.width, padding)
        let first = try XCTUnwrap(mask.step(time: -0.1, wall: 0.1)) // clock = 0.0
        XCTAssertEqual(Double(first.width), 18 + 7.5 + 6.4, accuracy: 1e-6)
        XCTAssertNil(mask.step(time: 0.4, wall: 0.5)) // same segment
        let second = try XCTUnwrap(mask.step(time: 0.6, wall: 0.7)) // clock = 0.7, advances to nextWordX = 40
        XCTAssertEqual(Double(second.width), 40 + 7.5 + 6.4, accuracy: 1e-6)
        XCTAssertNil(mask.step(time: 1.4, wall: 1.5)) // hold in gap [1.5, 2.0)
        let third = try XCTUnwrap(mask.step(time: 1.9, wall: 2.0)) // clock = 2.0, terminal fraction = 1.0
        XCTAssertEqual(third.fraction, 1.0)
        let finishLock = try XCTUnwrap(mask.finish(wall: 2.0))
        XCTAssertEqual(finishLock.duration, 0.25, accuracy: 1e-9)
        XCTAssertNil(mask.finish(wall: 2.1)) // locked
        XCTAssertNil(mask.step(time: 2.1, wall: 2.2)) // bypassed while locked

        // RTL reset preserves widthInLayer.
        var rtlMask = LyricsXNativeMask(start: 0, end: 4.0, segments: segments, width: 60, padding: padding, rtl: true)
        let rtlFirst = try XCTUnwrap(rtlMask.step(time: -0.1, wall: 0.1)) // i == 0 is terminal in RTL
        XCTAssertEqual(Double(rtlFirst.x), -30 - 6.4, accuracy: 1e-6)
        let rtlReset = try XCTUnwrap(rtlMask.step(time: -1.1, wall: 0.2))
        XCTAssertEqual(rtlReset.width, rtlFirst.width)
    }

    // MARK: - 5. 3-Second Manual Scroll Auto-Resume, 5-Axis Mix-and-Match & Production Canvas

    func testNative273ScrollAutoResumesAfterThreeSecondsAndSupportsMixAndMatch() {
        let lines = (0 ..< 5).map { i in
            let start = Double(i) * 10
            return LyricLine(id: "r\(i)", text: "Hold on", start: start, end: start + 8,
                             words: [.init(text: "Hold ", start: start, end: start + 2),
                                     .init(text: "on", start: start + 2, end: start + 8)], precision: .word)
        }
        var env = AMLLRenderEnvironment(width: 400, height: 700, screenWidth: 400, fontSize: 32)
        env.animationStyle = .appleMusic164
        env.appleMusicAnimation = LyricsBlossomAnimationOptions() // defaults to 27.0 Native
        XCTAssertEqual(env.appleMusicAnimation?.matchedPreset, .appleMusic273Native)

        var engine = AMLLFrameEngine(document: .init(lines: lines), environment: env, heights: Array(repeating: 60, count: 5))
        _ = engine.render(.init(position: 1.0, playing: true), delta: 0)
        engine.handle(.beginBrowsing)
        _ = engine.render(.init(position: 1.1, playing: true), delta: 0.1)
        engine.handle(.endBrowsing(velocity: 0))

        // At 2.9s after endBrowsing, still browsing (even though next line isn't until 10s).
        let stillBrowsing = engine.render(.init(position: 4.0, playing: true), delta: 2.9)
        XCTAssertTrue(stillBrowsing.browsing)
        // At 3.05s after endBrowsing, auto-resumes following.
        let resumed = engine.render(.init(position: 4.15, playing: true), delta: 0.15)
        XCTAssertFalse(resumed.browsing)

        // Mix-and-match: 27.0 Native selection + 16.4 word + 26.4 scale + 27.0 Native emphasis -> .custom.
        var mixed = LyricsBlossomAnimationOptions()
        mixed.word = 0
        mixed.scale = 2
        XCTAssertEqual(mixed.matchedPreset, .custom)
        XCTAssertTrue(mixed.usesNative273Selection)
        XCTAssertTrue(mixed.usesNative273Emphasis)
        XCTAssertFalse(mixed.usesNative273Word)
        XCTAssertFalse(mixed.usesNative273Scale)

        // CJK toggle does NOT break 27.0 Native preset match.
        var nativeWithCJK = LyricsBlossomAnimationOptions()
        nativeWithCJK.allowNative273CJKEmphasis = true
        XCTAssertEqual(nativeWithCJK.matchedPreset, .appleMusic273Native)
    }

    func testProductionCanvasNative273Applies30ptFeather2ptLiftAndCJKEmphasisToggle() throws {
        let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 402, height: 700))
        let window = UIWindow(frame: canvas.bounds)
        window.addSubview(canvas)
        defer { canvas.stop(); canvas.removeFromSuperview(); window.isHidden = true }

        let zhLine = LyricLine(
            id: "zh0", text: "你好世界", start: 0.0, end: 2.5,
            words: [.init(text: "你好", start: 0.0, end: 2.0), .init(text: "世界", start: 2.0, end: 2.5)],
            precision: .word
        )
        let zhDoc = LyricsDocument(candidate: .init(source: .apple, sourceID: "zh-273", title: "ZH", artists: []),
                                   lines: [zhLine], language: "zh-Hans", selectionReason: "27.3 CJK test")

        func halos(in root: CALayer) -> [CALayer] {
            (root.name == "blossomEmphasis" && !root.isHidden && root.opacity > 0 ? [root] : [])
                + (root.sublayers ?? []).flatMap { halos(in: $0) }
        }

        // Default 27.0 Native: zh-Hans disables long-note halo, keeps 30pt feather & -2pt lift.
        var config = LyricsRenderConfiguration()
        config.selectAnimationStyle(.appleMusic164)
        config.emphasizeWords = true
        config.blurInactive = false
        config.hdr = .init(enabled: false)

        var time = 0.0
        canvas.position = { time }
        canvas.configure(document: zhDoc, configuration: config,
                         input: .init(position: time, playing: true), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)
        for step in 1 ... 60 {
            time = Double(step) / 60.0
            canvas.configure(document: zhDoc, configuration: config,
                             input: .init(position: time, playing: true), active: false, reduceMotion: false)
            canvas.advanceFrame(delta: 1.0 / 60.0)
        }
        XCTAssertTrue(halos(in: canvas.layer).isEmpty, "Default 27.0 Native must disable long-note halo on zh-Hans")

        func pieceLayers(in root: CALayer) -> [CALayer] {
            (root.mask is CAGradientLayer && !root.isHidden && root.opacity > 0 && root.bounds.width > 0 ? [root] : [])
                + (root.sublayers ?? []).flatMap { pieceLayers(in: $0) }
        }
        let zhPieces = pieceLayers(in: canvas.layer)
        XCTAssertFalse(zhPieces.isEmpty)
        let firstPiece = try XCTUnwrap(zhPieces.first)
        XCTAssertLessThan(firstPiece.affineTransform().ty, -1.0, "Ordinary -2pt syllable lift must remain active on zh-Hans")
        let activeMask = try XCTUnwrap(firstPiece.mask as? CAGradientLayer)
        let measuredFeather = abs(activeMask.endPoint.x - activeMask.startPoint.x) * firstPiece.bounds.width
        XCTAssertEqual(Double(measuredFeather), 30.0, accuracy: 0.1, "27.0 Native must preserve exact 30pt gradient feather")

        // Enabling CJK toggle unlocks long-note halo on zh-Hans.
        var cjkOptions = LyricsBlossomAnimationOptions()
        cjkOptions.allowNative273CJKEmphasis = true
        config.appleMusicAnimation = cjkOptions
        time = 0.0
        canvas.configure(document: zhDoc, configuration: config,
                         input: .init(position: time, playing: true, seekRevision: 1), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)
        for step in 1 ... 60 {
            time = Double(step) / 60.0
            canvas.configure(document: zhDoc, configuration: config,
                             input: .init(position: time, playing: true, seekRevision: 1), active: false, reduceMotion: false)
            canvas.advanceFrame(delta: 1.0 / 60.0)
        }
        let unlockedHalos = halos(in: canvas.layer)
        XCTAssertEqual(unlockedHalos.count, 1)
        XCTAssertEqual(unlockedHalos[0].shadowRadius, 5.0, accuracy: 0.01)
        XCTAssertGreaterThan(unlockedHalos[0].shadowOpacity, 0.05)
    }

    // MARK: - 5. iOS 27.0 Native LineBlur Reference Parity & Songwriters Credits End-to-End

    func testNativeLineBlurMatchesReferenceModelAndExamplesJson() {
        typealias Row = LyricsXNativeLineBlur.Row
        let rows = (0 ..< 9).map { Row(index: $0, frame: CGRect(x: 0, y: CGFloat($0 * 60), width: 300, height: 60)) }
        let viewport = CGRect(x: 0, y: 0, width: 320, height: 540)
        func radii(_ selected: [Int]) -> [Double] {
            rows.enumerated().map { k, r in LyricsXNativeLineBlur.target(r, ordinal: k, selected: selected) }
        }
        XCTAssertEqual(radii([3]), [3, 3, 3, 0, 2, 3, 4, 4, 4])
        XCTAssertEqual(radii([2, 5]), [3, 3, 0, 0, 0, 0, 2, 3, 4])
        XCTAssertEqual(LyricsXNativeLineBlur.target(Row(index: 4, frame: .zero, songwriters: true), ordinal: 0, selected: [3]), 0)
        XCTAssertEqual(LyricsXNativeLineBlur.target(Row(index: 5, frame: .zero, songwriters: true), ordinal: 0, selected: [3]), 3)

        var state = LyricsXNativeLineBlur.State()
        let writes = state.update(rows: rows, viewport: viewport, selected: [3])
        XCTAssertEqual(writes.count, 8)
        XCTAssertEqual(state.update(rows: rows, viewport: viewport, selected: [3]), [])
        XCTAssertEqual(state.update(rows: rows, viewport: viewport, selected: [4], mode: 1), [])
        XCTAssertEqual(state.update(rows: rows, viewport: viewport, selected: [3], hasDelegate: false, enabled: false), [])
        XCTAssertEqual(state.blurred.count, 8)
        XCTAssertNil(state.selectionEvent(index: 3, removed: true, canBlur: false))
        XCTAssertEqual(state.selectionEvent(index: 3, removed: true, canBlur: true),
                       .init(index: 3, radius: 3, animated: true))
        XCTAssertEqual(state.selectionEvent(index: 3, removed: false, canBlur: false),
                       .init(index: 3, radius: 0, animated: true))

        let cleared = state.update(rows: rows, viewport: viewport, selected: [3], increasedContrast: true, mode: 1)
        XCTAssertEqual(cleared.count, 8)
        XCTAssertTrue(cleared.allSatisfy { $0.radius == 0 && !$0.animated })
        XCTAssertTrue(state.blurred.isEmpty)

        let idle = state.update(rows: rows, viewport: viewport, selected: [])
        XCTAssertEqual(idle.map { [$0.index, Int($0.radius)] },
                       [[1, 3], [2, 4], [3, 4], [4, 4], [5, 4], [6, 4], [7, 4], [8, 4]])

        let small = CGRect(x: 0, y: 120, width: 320, height: 180)
        XCTAssertEqual(LyricsXNativeLineBlur.candidates(rows, viewport: small, selected: [3]).map(\.index), [2, 3, 4])
        let cleanup = state.update(rows: rows, viewport: small, selected: [3])
        XCTAssertEqual(state.blurred[2], 3)
        XCTAssertEqual(state.blurred[4], 2)
        XCTAssertEqual(state.blurred.count, 2)
        XCTAssertEqual(cleanup.filter { !$0.animated }.count, 5)

        XCTAssertEqual(state.update(rows: rows, viewport: viewport, selected: [3], enabled: false).count, 2)
        XCTAssertEqual(state.update(rows: rows, viewport: viewport, selected: [], supplied: [rows[3]]),
                       [.init(index: 3, radius: 3, animated: true)])
        XCTAssertEqual(state.update(rows: rows, viewport: viewport, selected: [], supplied: []),
                       [.init(index: 3, radius: 0, animated: false)])

        var gap = rows
        gap[2] = Row(index: 2, frame: CGRect(x: 350, y: 120, width: 300, height: 60))
        XCTAssertEqual(LyricsXNativeLineBlur.candidates(gap, viewport: viewport, selected: [3]).map(\.index), [3, 4, 5, 6, 7, 8])
        XCTAssertEqual(LyricsXNativeLineBlur.controlPoints, [0.33, 0, 0.2, 0.1])
    }

    func testNative270BlurParityAcrossPhoneAndPadAndSongwritersEndToEnd() throws {
        var config = LyricsRenderConfiguration()
        config.selectAnimationStyle(.appleMusic164)
        XCTAssertEqual(LyricsBlossomAnimationOptions.Preset.appleMusic273Native.title, "27.0 Native")
        XCTAssertEqual(config.resolvedLyricBlurMaximum(isPad: false), 4.0, accuracy: 1e-9)
        XCTAssertEqual(config.resolvedLyricBlurMaximum(isPad: true), 4.0, accuracy: 1e-9)
        config.lyricBlurLevel = 10
        XCTAssertEqual(config.resolvedLyricBlurMaximum(isPad: true), 6.0, accuracy: 1e-9)
        XCTAssertEqual(LyricsAnimationBlur.native273Scaled(2, maximum: 6.0), 3.0, accuracy: 1e-9)

        let lines = (0 ..< 4).map { idx in
            let s = Double(idx * 2)
            return LyricLine(id: "l\(idx)", text: "Line \(idx)", start: s, end: s + 2,
                             words: [.init(text: "Line \(idx)", start: s, end: s + 2)], precision: .word)
        }
        let credits = LyricsCreditContent(kind: .songwriters, names: ["Alice", "Bob"])
        let display = AMLLDisplayDocument(lines: lines, blossom: true, credits: credits)
        XCTAssertEqual(display.creditsGroupIndex, 4)
        XCTAssertEqual(display.groups.count, 5)
        XCTAssertTrue(display.lines[4].isCredits)

        var env = AMLLRenderEnvironment(width: 402, height: 900, screenWidth: 402, fontSize: 32)
        env.animationStyle = .appleMusic164
        env.appleMusicAnimation = LyricsBlossomAnimationOptions()
        env.enableBlur = true
        env.lyricBlurMaximum = 4.0
        var engine = AMLLFrameEngine(document: display, environment: env, heights: Array(repeating: 60, count: 5))

        // Mid-song (line 1 active): credits row at index 4 is blurred (min(4, 4 - 1 + 1) = 4).
        _ = engine.render(.init(position: 2.5, playing: true), delta: 0)
        let midState = engine.render(.init(position: 2.7, playing: true), delta: 0.2)
        XCTAssertEqual(midState.rows[0].blur, 3.0, accuracy: 0.01)
        XCTAssertEqual(midState.rows[1].blur, 0.0, accuracy: 0.01)
        XCTAssertEqual(midState.rows[2].blur, 2.0, accuracy: 0.01)
        XCTAssertEqual(midState.rows[3].blur, 3.0, accuracy: 0.01)
        XCTAssertEqual(midState.rows[4].blur, 4.0, accuracy: 0.01)

        // Final line (index 3) active: adjacent songwriters row (index 4 == last + 1) stays crisp (blur = 0).
        _ = engine.render(.init(position: 6.5, playing: true, seekRevision: 1), delta: 0)
        let finalState = engine.render(.init(position: 6.7, playing: true, seekRevision: 1), delta: 0.2)
        let creditRow = try XCTUnwrap(finalState.rows.first(where: { $0.lineIndex == 4 }))
        XCTAssertEqual(creditRow.blur, 0.0, accuracy: 0.01)
        XCTAssertFalse(creditRow.active)
        XCTAssertEqual(creditRow.scale, 1.0, accuracy: 0.001)
        XCTAssertEqual(creditRow.visualFocus, .waiting)
        XCTAssertNil(finalState.interlude)

        // Far past final line: never inserts an interlude before the credits row or selects it.
        let postState = engine.render(.init(position: 100.0, playing: true, seekRevision: 2), delta: 0)
        XCTAssertNil(postState.interlude)
        XCTAssertFalse(postState.rows.first(where: { $0.lineIndex == 4 })?.active ?? true)

        // Increased contrast immediately clears all blur.
        env.increasedContrast = true
        engine.resize(environment: env, heights: Array(repeating: 60, count: 5))
        let contrastState = engine.render(.init(position: 2.5, playing: true, seekRevision: 3), delta: 0)
        XCTAssertTrue(contrastState.rows.allSatisfy { $0.blur == 0 })
    }
}

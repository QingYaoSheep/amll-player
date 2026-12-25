@testable import AMLLPlayer
import UIKit
import XCTest

final class FullScreenLyricsTests: XCTestCase {
    func testEntryUsesRemainingWindowAndAbsoluteSeekTime() {
        func visibility(_ time: Double, _ allowed: Double, _ i: Int = 0, _ count: Int = 1) -> Double {
            FullScreenWord.reveal(time: time, allowed: allowed, start: 12, ordinal: i, count: count)
        }
        XCTAssertEqual(visibility(11.5, 0), 0)
        XCTAssertEqual(visibility(11.8, 11.8), 0)
        XCTAssertEqual(visibility(11.9, 11.8), 0.875, accuracy: 0.00001)
        XCTAssertEqual(visibility(12, 12.1), 1)
        XCTAssertEqual(visibility(12.4, 11.8), 1)
        XCTAssertGreaterThan(visibility(11.72, 0, 0, 4), visibility(11.72, 0, 3, 4))
        XCTAssertEqual(visibility(12, 11.95, 3, 4), 1)
    }

    func testLexicalGroupingPreservesSourceNodesAndUnicode() {
        let words = [LyricWord(text: "星", start: 12, end: 12.3),
                     LyricWord(text: "光", start: 12.3, end: 12.8),
                     LyricWord(text: " ともに", start: 13, end: 14)]
        let line = LyricLine(id: "a", text: "星光 ともに", start: 12, end: 14, words: words, precision: .word)
        let token = RomanizationToken(sourceText: "星光", romanized: "xing guang", utf16Start: 0,
                                     utf16End: 2, sourceNodeIndexes: [0, 1], language: "zh")
        let units = FullScreenWord.segment(line, tokens: [token])
        XCTAssertEqual(units.flatMap(\.nodes), [0, 1, 2])
        XCTAssertEqual(units.first?.nodes, [0, 1])
        XCTAssertEqual(units.first?.start, 12)
        XCTAssertEqual(line.words, words)
        let text = "夏の夜 🌗 cafe\u{301} مرحبا"
        let plain = LyricLine(id: "b", text: text, start: 2, end: 4)
        let groups = FullScreenWord.segment(plain)
        XCTAssertEqual(groups.map { (text as NSString).substring(with: $0.range) }.joined(), text)
        XCTAssertTrue(groups.allSatisfy { $0.nodes.isEmpty })
    }

    func testPackingIsStableBoundedAndNonOverlapping() {
        let sizes: [CGSize] = (0..<16).map { index in
            let width = CGFloat(38 + index * 14)
            let height = CGFloat(55 + (index % 3) * 18)
            return CGSize(width: width, height: height)
        }
        for area in [CGSize(width: 292, height: 160), CGSize(width: 640, height: 810)] {
            for rtl in [true, false] {
                let result = FullScreenPacking.best(sizes, in: area, trailing: rtl, rtl: rtl)
                XCTAssertEqual(result.boxes.count, sizes.count)
                XCTAssertEqual(result.boxes, FullScreenPacking.best(sizes, in: area, trailing: rtl, rtl: rtl).boxes)
                for (i, box) in result.boxes.enumerated() {
                    XCTAssertTrue(CGRect(origin: .zero, size: area).insetBy(dx: -0.01, dy: -0.01).contains(box))
                    XCTAssertFalse(result.boxes.prefix(i).contains { $0.intersects(box) })
                }
            }
        }
    }

    func testMissingSettingAndRoundTrip() throws {
        var configuration = LyricsRenderConfiguration()
        let data = try JSONEncoder().encode(configuration)
        XCTAssertNil(try JSONDecoder().decode(LyricsRenderConfiguration.self, from: data).fullScreenLyrics)
        configuration.fullScreenLyrics = true
        configuration.selectAnimationStyle(.appleMusic164)
        configuration.selectAnimationStyle(.amll)
        let saved = try JSONEncoder().encode(configuration.validated())
        XCTAssertEqual(try JSONDecoder().decode(LyricsRenderConfiguration.self, from: saved).fullScreenLyrics, true)
    }

    #if DEBUG
    @MainActor
    func testSelectionAndClockParityAcrossPresetChanges() throws {
        var document = LyricsRenderFixture.document
        document.lines = [
            .init(id: "a", text: "Moonlight", start: 0.5, end: 2, words: [
                .init(text: "Moon", start: 0.5, end: 1), .init(text: "light", start: 1, end: 2)
            ], precision: .word),
            .init(id: "b", text: "星光", start: 1.6, end: 3, words: [
                .init(text: "星", start: 1.6, end: 2), .init(text: "光", start: 2, end: 3)
            ], precision: .word),
            .init(id: "bg", text: "oh", start: 1.8, end: 2.6, isBackground: true),
            .init(id: "c", text: "夜の海", start: 3, end: 4)
        ]
        let rect = CGRect(x: 0, y: 0, width: 390, height: 560)
        let window = UIWindow(frame: rect)
        let rolling = AMLLNativeCanvas(frame: rect)
        let full = AMLLNativeCanvas(frame: rect)
        full.fullScreenLyrics = true
        var time = 0.0
        for canvas in [rolling, full] {
            window.addSubview(canvas)
            // Layout can synchronously draw a zero-delta frame when a row
            // is added. Only the replay clock should sample this timestamp.
            canvas.drivesFramesExternally = true
            canvas.exportRasterScale = window.screen.scale
            canvas.performanceRecordingEnabled = true
            canvas.position = { time }
        }
        let presets: [LyricsBlossomAnimationOptions.Preset?] = [nil, .appleMusic164, .advance, .appleMusic264, .appleMusic27, .appleMusic273Native]
        for (revision, preset) in presets.enumerated() {
            var configuration = LyricsRenderConfiguration()
            if let preset {
                configuration.selectAnimationStyle(.appleMusic164)
                var options = LyricsBlossomAnimationOptions()
                options.apply(preset)
                configuration.appleMusicAnimation = options
            }
            time = 0
            for canvas in [rolling, full] {
                let input = AMLLPlayerInput(position: 0, playing: true, seekRevision: revision, seekPosition: 0)
                canvas.configure(document: document, configuration: configuration, input: input, active: false, reduceMotion: false)
            }
            var rollingFrames = 0
            var fullFrames = 0
            rolling.frameObserver = { _ in rollingFrames += 1 }
            full.frameObserver = { _ in fullFrames += 1 }
            var frame = 0
            while time < 4.4 {
                let dt = [1.0 / 120, 1.0 / 60, 0.011, 0.031][frame % 4]
                time += dt
                frame += 1
                rolling.advanceFrame(delta: dt)
                full.advanceFrame(delta: dt)
                XCTAssertEqual(rollingFrames, frame)
                XCTAssertEqual(fullFrames, frame)
                let a = try XCTUnwrap(rolling.frameState)
                let b = try XCTUnwrap(full.frameState)
                XCTAssertEqual(a.focusGroup, b.focusGroup)
                XCTAssertEqual(a.rows.map(\.visualFocus), b.rows.map(\.visualFocus))
                XCTAssertEqual(a.rows.map(\.wordClock), b.rows.map(\.wordClock))
            }
        }
        for canvas in [rolling, full] {
            let stats = canvas.performanceSummary
            XCTAssertGreaterThan(stats.frames, 0)
            print("Fullscreen=\(canvas.fullScreenLyrics) CPU(ms) \(stats.cpu) cache(bytes) \(stats.peakCacheBytes)")
            canvas.stop()
        }
    }

    @MainActor
    func testProductionCanvasFollowsBothStylesAndReturnsFromBrowsing() throws {
        var document = LyricsRenderFixture.document
        document.lines = [
            .init(id: "one", text: "Morning light", start: 1, end: 4,
                  words: [.init(text: "Morning ", start: 1, end: 2), .init(text: "light", start: 2, end: 4)],
                  translation: "晨光", precision: .word),
            .init(id: "two", text: "夜明け", start: 3, end: 6, isDuet: true)
        ]
        for style in LyricsAnimationStyle.allCases {
            let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 390, height: 560))
            let window = UIWindow(frame: canvas.bounds)
            window.addSubview(canvas)
            canvas.fullScreenLyrics = true
            var settings = LyricsRenderConfiguration()
            settings.selectAnimationStyle(style)
            var position = 1.2
            canvas.position = { position }
            canvas.configure(document: document, configuration: settings,
                             input: .init(position: position, playing: true), active: false, reduceMotion: false)
            canvas.advanceFrame(delta: 1 / 60)
            let stage = try XCTUnwrap(canvas.subviews.compactMap { $0 as? FullScreenLyricsStage }.first)
            XCTAssertTrue(stage.hasLyrics)
            let solo = stage.subviews.count
            XCTAssertGreaterThan(solo, 0)
            for i in 1...135 {
                position = 1.2 + Double(i) / 60
                canvas.advanceFrame(delta: 1 / 60)
            }
            XCTAssertGreaterThan(stage.subviews.count, solo)
            canvas.handleInteraction(.beginBrowsing)
            for _ in 0..<30 { canvas.advanceFrame(delta: 1 / 120) }
            XCTAssertEqual(stage.alpha, 0)
            canvas.handleInteraction(.resumeFollowing)
            for _ in 0..<30 { canvas.advanceFrame(delta: 1 / 120) }
            XCTAssertEqual(stage.alpha, 1)
            XCTAssertTrue(stage.hasLyrics)
            position = 7
            for dt in [0.01, 0.02, 0.1, 0.16, 0.09] { canvas.advanceFrame(delta: dt) }
            XCTAssertFalse(stage.hasLyrics)
            XCTAssertTrue(stage.subviews.isEmpty)
            canvas.stop()
        }
    }
    #endif
}

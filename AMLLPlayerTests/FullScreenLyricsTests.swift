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
        XCTAssertTrue(units.first?.nodes.contains(1) == true)
        XCTAssertEqual(units.first?.start, 12)
        XCTAssertEqual(line.words, words)
        let text = "夏の夜 🌗 cafe\u{301} مرحبا"
        let plain = LyricLine(id: "b", text: text, start: 2, end: 4)
        let groups = FullScreenWord.segment(plain)
        XCTAssertEqual(groups.map { (text as NSString).substring(with: $0.range) }.joined(), text)
        XCTAssertTrue(groups.allSatisfy { $0.nodes.isEmpty })
    }

    func testPackingIsStableBoundedAndNonOverlapping() {
        let sizes = (0..<16).map { CGSize(width: 38 + $0 * 14, height: 55 + $0 % 3 * 18) }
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

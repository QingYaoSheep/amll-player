@testable import AMLLPlayer
import UIKit
import XCTest

final class FullScreenLyricsTests: XCTestCase {
    func testWordWaitsForItsClockAndUntimedGroupsStaggerAfterStart() {
        func visibility(_ time: Double, _ i: Int = 0, _ count: Int = 1, duration: Double = 1) -> Double {
            FullScreenWord.reveal(time: time, start: 12, duration: duration, ordinal: i, count: count)
        }
        XCTAssertEqual(visibility(11.5), 0)
        XCTAssertEqual(visibility(11.9999), 0)
        XCTAssertEqual(visibility(12), 0)
        XCTAssertEqual(visibility(12.09), 0.875, accuracy: 0.00001)
        XCTAssertEqual(visibility(12.2), 1)
        XCTAssertEqual(visibility(11.999, duration: 0), 0)
        XCTAssertEqual(visibility(12, duration: 0), 1)
        XCTAssertEqual(visibility(12.05, duration: 0.08), 1)
        XCTAssertGreaterThan(visibility(12.12, 0, 4), visibility(12.12, 3, 4))
        XCTAssertEqual(visibility(12.51, 3, 4), 1)
        XCTAssertEqual(visibility(12.099, 3, 4, duration: 0.1), 1)
    }

    func testOverlapMotionIsGradualAndFrameRateIndependent() {
        for hz in [60, 120] {
            var curve = FullScreenReflow()
            curve.begin(travel: 280, height: 560)
            var previous: CGFloat = 0
            for frame in 1...hz {
                let progress = curve.advance(delta: 1 / Double(hz), immediate: false)
                XCTAssertGreaterThanOrEqual(progress, previous)
                XCTAssertLessThanOrEqual(progress - previous, 2.3 / CGFloat(hz))
                if frame == hz / 10 { XCTAssertLessThan(progress, 0.1) }
                if frame == hz / 2 { XCTAssertEqual(progress, 0.8522, accuracy: 0.002) }
                previous = progress
            }
            XCTAssertEqual(previous, 1)
            curve.begin(travel: 30, height: 560)
            XCTAssertLessThan(curve.advance(delta: 0.3, immediate: false), 0.02)
            XCTAssertEqual(curve.advance(delta: 0, immediate: true), 1)
        }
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
                let result = FullScreenPacking.best(sizes, in: area, duet: rtl, rtl: rtl)
                XCTAssertEqual(result.boxes.count, sizes.count)
                XCTAssertEqual(result.boxes, FullScreenPacking.best(sizes, in: area, duet: rtl, rtl: rtl).boxes)
                for (i, box) in result.boxes.enumerated() {
                    XCTAssertTrue(CGRect(origin: .zero, size: area).insetBy(dx: -0.01, dy: -0.01).contains(box))
                    XCTAssertFalse(result.boxes.prefix(i).contains { $0.intersects(box) })
                }
            }
        }
    }

    func testSoloRowsStayCenteredRegardlessOfReadingDirection() {
        let area = CGSize(width: 350, height: 660)
        let sizes = [185, 54, 253, 78].map { CGSize(width: CGFloat($0), height: 78) }
        for rtl in [true, false] {
            let layout = FullScreenPacking.best(sizes, in: area, duet: false, rtl: rtl)
            let rows = Dictionary(grouping: layout.boxes, by: { $0.midY.rounded() })
            XCTAssertGreaterThan(rows.count, 1)
            for row in rows.values {
                let span = row.reduce(CGRect.null) { $0.union($1) }
                XCTAssertEqual(span.midX, area.width / 2, accuracy: 0.01)
            }
        }
    }

    func testHandoffOnlyReservesRealOverlaps() {
        let document = AMLLDisplayDocument(lines: [
            .init(id: "one", text: "A", start: 1, end: 2),
            .init(id: "two", text: "B", start: 2, end: 4),
            .init(id: "three", text: "C", start: 3, end: 5, isDuet: true),
            .init(id: "four", text: "D", start: 8, end: 9)
        ])
        let timeline = FullScreenVoices(document)
        XCTAssertEqual(timeline.layout(at: 1.49) { $0 == 1 }, [0])
        XCTAssertEqual(timeline.layout(at: 1.8) { $0 == 0 }, [0])
        XCTAssertEqual(timeline.layout(at: 1.8) { $0 == 1 }, [0])
        XCTAssertEqual(timeline.layout(at: 2.6) { _ in false }, [1])
        XCTAssertEqual(timeline.layout(at: 2.6) { $0 == 2 }, [1, 2])
        XCTAssertEqual(timeline.layout(at: 2.7) { $0 == 2 }, [1, 2])
        XCTAssertEqual(timeline.layout(at: 3.5) { _ in false }, [1, 2])
        XCTAssertEqual(timeline.layout(at: 4) { _ in false }, [2])
        XCTAssertTrue(timeline.layout(at: 6) { _ in true }.isEmpty)
        XCTAssertTrue(timeline.layout(at: 9) { _ in true }.isEmpty)
    }

    func testHarmoniesKeepParentAndSourceOrderInBothStyles() {
        let lines: [LyricLine] = [
            .init(id: "pre", text: "A", start: 1, end: 2, isBackground: true, ttmlParagraph: 8, ttmlVoice: 1),
            .init(id: "lead", text: "B", start: 2, end: 4, ttmlParagraph: 8),
            .init(id: "other", text: "C", start: 2.4, end: 3.4, ttmlParagraph: 9),
            .init(id: "post2", text: "D", start: 2.6, end: 4.3, isBackground: true, ttmlParagraph: 8, ttmlVoice: 3),
            .init(id: "post1", text: "E", start: 2.7, end: 4.1, isBackground: true, ttmlParagraph: 8, ttmlVoice: 2)
        ]
        for blossom in [true, false] {
            let timeline = FullScreenVoices(AMLLDisplayDocument(lines: lines, blossom: blossom))
            XCTAssertEqual(timeline.layout(at: 2.9) { _ in false }, [0, 1, 4, 3, 2])
            XCTAssertEqual(timeline.layout(at: 4.2) { _ in false }, [0, 1, 4, 3])
            XCTAssertTrue(timeline.layout(at: 4.4) { _ in false }.isEmpty)
        }
        let weights = FullScreenVoices.shares([(1, false), (100, false), (10, true)])
        XCTAssertEqual(weights.reduce(0, +), 1, accuracy: 0.00001)
        XCTAssertGreaterThan(weights[1], weights[0])
        XCTAssertLessThan(weights[1] / weights[0], 1.7)
        XCTAssertLessThan(weights[2], weights[0])
    }

    func testWhitespaceAndAnnotationsKeepTheirSourceRanges() {
        let words: [LyricWord] = [
            .init(text: "  ", start: 0, end: 0.1),
            .init(text: "東京", start: 0.1, end: 1.1, ruby: "とうきょう"),
            .init(text: "\t", start: 1.1, end: 1.1),
            .init(text: "cafe\u{301} 🌗", start: 1.1, end: 2.1, romanWord: "cafe"),
            .init(text: "  ", start: 2.1, end: 2.1)
        ]
        let text = words.map(\.text).joined()
        let line = LyricLine(id: "ruby", text: text, start: 0, end: 2.1, words: words, precision: .word)
        let pieces = FullScreenWord.segment(line)
        XCTAssertEqual(pieces.flatMap(\.nodes), [1, 3])
        XCTAssertEqual(pieces.map(\.start), [0.1, 1.1])
        XCTAssertEqual(pieces.map { (text as NSString).substring(with: $0.range) }.joined(), text)
    }

    func testEnglishLexicalUnitsKeepSyllableClocksAndContractions() {
        let parts = ["I", "’ll ", "meet ", "you ", "after ", "mid", "night"]
        let starts = [0, 0.15, 0.35, 0.8, 1.2, 1.65, 1.95, 2.8]
        let words = parts.indices.map { LyricWord(text: parts[$0], start: starts[$0], end: starts[$0 + 1]) }
        let line = LyricLine(id: "en", text: parts.joined(), start: 0, end: 2.8, words: words, precision: .word)
        let units = FullScreenWord.segment(line)
        XCTAssertEqual(units.map(\.text), ["I’ll", "meet", "you", "after", "midnight"])
        XCTAssertEqual(units.last?.nodes, [5, 6])
        XCTAssertEqual(units.last?.start, 1.65)
        XCTAssertEqual(units.flatMap(\.nodes).map { words[$0] }, words)
        let style = FullScreenTypography(units, line: line, repeated: true)
        XCTAssertGreaterThan(style.breakCosts[3], 0)
        let text = "Don't lose U.S.A. late-night radio"
        let plain = LyricLine(id: "plain", text: text, start: 0, end: 3)
        XCTAssertEqual(FullScreenWord.segment(plain).map(\.text), ["Don't", "lose", "U.S.A.", "late-night", "radio"])
    }

    func testRepeatedPairsExcludeHarmoniesCreditsAndFillers() {
        let lines = ["Moonlight", "echo", "Silver sky", "Oh", "moonlight!", "silver sky", "Moonlight", "Silver sky"]
        let source = lines.enumerated().map { i, text in
            LyricLine(id: "\(i)", text: text, start: Double(i), end: Double(i + 1),
                      isBackground: i == 1, isCredits: i == 6)
        }
        XCTAssertEqual(FullScreenTypography.repeated(in: source), Set([0, 2, 4, 5]))
        XCTAssertTrue(FullScreenTypography.repeated(in: Array(source.prefix(4))).isEmpty)
    }

    func testSemanticFocusDoesNotFollowElongatedFiller() {
        let parts: [LyricWord] = [
            .init(text: "Oh ", start: 0, end: 2),
            .init(text: "the ", start: 2, end: 2.2),
            .init(text: "moonlight", start: 2.2, end: 2.6)
        ]
        let line = LyricLine(id: "lead", text: "Oh the moonlight", start: 0, end: 2.6, words: parts, precision: .word)
        let units = FullScreenWord.segment(line)
        let style = FullScreenTypography(units, line: line, repeated: true)
        XCTAssertEqual(style.focus ?? style.secondary, 2)
        XCTAssertEqual(units.first?.duration, 2)
        let plain = LyricLine(id: "plain", text: "the moonlight", start: 0, end: 2.6)
        let poster = FullScreenTypography(FullScreenWord.segment(plain), line: plain, repeated: true)
        XCTAssertEqual(poster.focus, 1)
        XCTAssertEqual(poster.targetWidth, 0.76)
        XCTAssertLessThanOrEqual(poster.ratio(voices: 2), 1.618)
        XCTAssertLessThan(poster.ratio(voices: 3), poster.ratio(voices: 2))
        for (text, width) in [("oh", 0.46), ("I", 0.618)] {
            let short = LyricLine(id: text, text: text, start: 0, end: 1)
            let hints = FullScreenTypography(FullScreenWord.segment(short), line: short, repeated: false)
            XCTAssertEqual(hints.targetWidth, CGFloat(width))
            XCTAssertEqual(hints.preferredRatio, 1)
        }
    }

    func testCommonBaselineAndReusableBreaksAcrossOverlaps() {
        let sizes = [CGSize(width: 80, height: 70), CGSize(width: 115, height: 101)]
        let ascents: [CGFloat] = [42, 77]
        let solo = FullScreenPacking.best(sizes, in: CGSize(width: 340, height: 190), duet: false, rtl: false,
                                          baselines: ascents, reserve: 34, overlap: true)
        XCTAssertEqual(solo.ends, [2])
        XCTAssertEqual(solo.boxes[0].minY + 42 * solo.scale, solo.boxes[1].minY + 77 * solo.scale, accuracy: 0.001)
        let shared = FullScreenPacking.best(sizes, in: CGSize(width: 340, height: 95), duet: false, rtl: false,
                                            baselines: ascents, reserve: 34, preferred: solo.ends, visible: 2)
        XCTAssertEqual(shared.ends, solo.ends)
        XCTAssertLessThanOrEqual(shared.height + 34 * shared.scale, 95.001)
        XCTAssertLessThan(shared.scale, solo.scale)
    }

    @MainActor
    func testLongWordBreaksOnlyBetweenClustersWithOriginalTiming() {
        let text = String(repeating: "cafe\u{301}", count: 14)
        let word = LyricWord(text: text, start: 1, end: 6)
        let line = LyricLine(id: "long", text: text, start: 1, end: 6, words: [word], precision: .word)
        let layout = AMLLCoreTextLayout(line: line, width: 142, font: .systemFont(ofSize: 42),
                                        configuration: .amllDefault, preservesWordTiming: true,
                                        centered: true, wrapOversizedWords: true)
        XCTAssertFalse(layout.breakOffsets.isEmpty)
        for offset in layout.breakOffsets {
            XCTAssertEqual((text as NSString).rangeOfComposedCharacterSequence(at: offset).location, offset)
        }
        XCTAssertTrue(layout.fragments.allSatisfy { $0.word.start == 1 && $0.word.end == 6 })
        XCTAssertGreaterThan(layout.fragments.count, 1)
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
    func testSyllableVisibilityAndOverlapThroughProductionStage() throws {
        var document = LyricsRenderFixture.document
        document.lines = [
            .init(id: "main", text: "after midnight", start: 1.2, end: 4.0, words: [
                .init(text: "after ", start: 1.2, end: 1.65),
                .init(text: "mid", start: 1.65, end: 1.95),
                .init(text: "night", start: 1.95, end: 4.0)
            ], translation: "午夜之后", precision: .word),
            .init(id: "second", text: "星光", start: 2.6, end: 4.7, translation: "Starlight"),
            .init(id: "third", text: "Echo", start: 3.3, end: 4.9, isDuet: true)
        ]
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        let canvas = AMLLNativeCanvas(frame: bounds)
        let window = UIWindow(frame: bounds)
        window.addSubview(canvas)
        defer { canvas.stop() }
        canvas.drivesFramesExternally = true
        canvas.fullScreenLyrics = true
        var time = 1.4
        canvas.position = { time }
        var configuration = LyricsRenderConfiguration()
        configuration.translation = true
        canvas.configure(document: document, configuration: configuration,
                         input: .init(position: time, playing: true), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)
        let stage = try XCTUnwrap(canvas.subviews.compactMap { $0 as? FullScreenLyricsStage }.first)
        let word = try XCTUnwrap(stage.snapshot.first { $0.text == "midnight" })
        XCTAssertEqual(word.words.map(\.start), [1.65, 1.95])
        XCTAssertEqual(word.alpha, 0)
        var frame = 0
        while time < 4.55 {
            let dt = [1.0 / 60, 1.0 / 120, 0.017, 0.011][frame % 4]
            frame += 1
            time += dt
            canvas.advanceFrame(delta: dt)
            let snap = stage.snapshot
            if time > 1.82 && time < 2.0 {
                XCTAssertGreaterThan(try XCTUnwrap(snap.first { $0.text == "midnight" }).alpha, 0)
            }
            for item in snap where item.alpha > 0.05 {
                XCTAssertTrue(bounds.insetBy(dx: -0.1, dy: -0.1).contains(item.frame))
                if item.index == 1 { XCTAssertGreaterThanOrEqual(time, 2.6) }
                if item.index == 2 { XCTAssertGreaterThanOrEqual(time, 3.3) }
            }
            if time > 3.65 && time < 3.95 {
                XCTAssertEqual(Set(snap.filter { $0.alpha > 0 }.map(\.index)), Set([0, 1, 2]))
                for index in 0...1 {
                    let items = snap.filter { $0.index == index }
                    let body = items.filter { $0.kind == nil }.reduce(CGRect.null) { $0.union($1.frame) }
                    let translation = try XCTUnwrap(items.first { $0.kind == .translation })
                    XCTAssertLessThanOrEqual(body.maxY, translation.frame.minY + 0.01)
                }
            }
        }
    }

    @MainActor
    func testRealCanvasStacksPronunciationHarmonyAndTranslationWithoutRemeasuring() throws {
        var document = LyricsRenderFixture.document
        document.lines = [
            .init(id: "one", text: "夜", start: 1, end: 5, words: [
                .init(text: "夜", start: 1, end: 5, romanWord: "ye", romanStart: 1.25, romanEnd: 4.8)
            ], translation: "Night", precision: .word, ttmlParagraph: 1),
            .init(id: "echo", text: "echo", start: 2, end: 4, isBackground: true, ttmlParagraph: 1)
        ]
        var settings = LyricsRenderConfiguration()
        settings.translation = true
        settings.romanization = true
        let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 390, height: 580))
        canvas.drivesFramesExternally = true
        canvas.fullScreenLyrics = true
        canvas.position = { 2.5 }
        canvas.configure(document: document, configuration: settings,
                         input: .init(position: 2.5, playing: false), active: false, reduceMotion: true)
        canvas.advanceFrame(delta: 0)
        let stage = try XCTUnwrap(canvas.subviews.compactMap { $0 as? FullScreenLyricsStage }.first)
        let snap = stage.snapshot
        let body = try XCTUnwrap(snap.first { $0.index == 0 && $0.kind == nil })
        let roman = try XCTUnwrap(snap.first { $0.kind == .romanization })
        let echo = try XCTUnwrap(snap.first { $0.index == 1 })
        let translation = try XCTUnwrap(snap.first { $0.kind == .translation })
        XCTAssertEqual(roman.words.first?.start, 1.25)
        XCTAssertEqual(roman.words.first?.end, 4.8)
        XCTAssertEqual(roman.frame.midX, body.frame.midX, accuracy: 0.1)
        XCTAssertGreaterThanOrEqual(roman.frame.minY + 0.01, body.frame.maxY)
        XCTAssertGreaterThanOrEqual(echo.frame.minY + 0.01, roman.frame.maxY)
        XCTAssertGreaterThanOrEqual(translation.frame.minY + 0.01, echo.frame.maxY)
        XCTAssertEqual(translation.frame.midX, canvas.bounds.midX, accuracy: 0.1)
        XCTAssertLessThan(translation.frame.maxY, canvas.bounds.maxY - 28)
        XCTAssertLessThan(translation.frame.minY - echo.frame.maxY, 21)
        XCTAssertEqual(translation.alpha, 0.68, accuracy: 0.001)
        let label = try XCTUnwrap(stage.subviews.compactMap { $0 as? UILabel }.first { $0.text == "Night" })
        XCTAssertTrue(label.font.fontDescriptor.symbolicTraits.contains(.traitBold))
        let packs = stage.packingCount
        let segments = stage.segmentationCount
        for _ in 0..<30 { canvas.advanceFrame(delta: 1 / 120) }
        XCTAssertEqual(stage.packingCount, packs)
        XCTAssertEqual(stage.segmentationCount, segments)
        XCTAssertEqual(stage.snapshot.map(\.frame), snap.map(\.frame))
        canvas.bounds.size = CGSize(width: 285, height: 180)
        canvas.setNeedsLayout()
        canvas.advanceFrame(delta: 1 / 60)
        XCTAssertEqual(stage.segmentationCount, segments)
        XCTAssertGreaterThan(stage.packingCount, packs)
        XCTAssertTrue(stage.snapshot.allSatisfy { canvas.bounds.contains($0.frame) })
        canvas.stop()
    }

    @MainActor
    func testScrubAndSeekConfirmationUseTheRequestedClock() throws {
        var document = LyricsRenderFixture.document
        document.lines = [
            .init(id: "a", text: "First", start: 1, end: 3),
            .init(id: "b", text: "Next", start: 6, end: 9, translation: "下一句", romanization: "next")
        ]
        let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 350, height: 460))
        canvas.drivesFramesExternally = true
        canvas.fullScreenLyrics = true
        var configuration = LyricsRenderConfiguration()
        configuration.translation = true
        configuration.romanization = true
        func render(_ sample: AMLLPlayerInput) {
            canvas.position = { sample.position }
            canvas.configure(document: document, configuration: configuration, input: sample,
                             active: false, reduceMotion: true)
            canvas.advanceFrame(delta: 1 / 60)
        }
        var input = AMLLPlayerInput(position: 1.5, offset: 0.2, playing: false)
        render(input)
        let stage = try XCTUnwrap(canvas.subviews.compactMap { $0 as? FullScreenLyricsStage }.first)
        XCTAssertEqual(stage.snapshot.map(\.index), [0])
        input.progressDraft = 6.6
        render(input)
        XCTAssertEqual(stage.snapshot.map(\.text), ["Next", "next", "下一句"])
        for item in stage.snapshot {
            XCTAssertEqual(item.alpha, item.kind == .translation ? 0.68 : 1, accuracy: 0.001)
        }
        input.progressDraft = 4
        render(input)
        XCTAssertTrue(stage.subviews.isEmpty)
        input.progressDraft = nil
        render(input)
        XCTAssertEqual(stage.snapshot.map(\.index), [0])
        canvas.handleInteraction(.beginBrowsing)
        canvas.advanceFrame(delta: 1 / 60)
        input.awaitingSeekConfirmation = true
        render(input)
        XCTAssertEqual(stage.alpha, 0)
        input = AMLLPlayerInput(position: 7, offset: 0.2, playing: false, seekRevision: 1, seekPosition: 7)
        input.lyricSeekLineID = "b"
        render(input)
        XCTAssertEqual(stage.alpha, 1)
        XCTAssertEqual(stage.snapshot.map(\.index), [1, 1, 1])
        canvas.stop()
    }

    @MainActor
    func testNoEarlyBodyPronunciationOrOverlappingTranslation() throws {
        var document = LyricsRenderFixture.document
        document.lines = [
            .init(id: "one", text: "One two", start: 1, end: 5, words: [
                .init(text: "One ", start: 1, end: 2, romanWord: "a"),
                .init(text: "two", start: 2, end: 5, romanWord: "b")
            ], precision: .word),
            .init(id: "two", text: "Reply", start: 3, end: 6, translation: "回复", isDuet: true)
        ]
        var settings = LyricsRenderConfiguration()
        settings.translation = true
        settings.romanization = true
        let canvas = AMLLNativeCanvas(frame: CGRect(x: 0, y: 0, width: 390, height: 560))
        defer { canvas.stop() }
        canvas.drivesFramesExternally = true
        canvas.fullScreenLyrics = true
        var time = 1.8
        canvas.position = { time }
        canvas.configure(document: document, configuration: settings,
                         input: .init(position: time, playing: true), active: false, reduceMotion: false)
        canvas.advanceFrame(delta: 0)
        let stage = try XCTUnwrap(canvas.subviews.compactMap { $0 as? FullScreenLyricsStage }.first)
        let second = stage.snapshot.filter { $0.index == 0 && $0.ordinal == 1 }
        XCTAssertEqual(second.count, 2)
        XCTAssertTrue(second.allSatisfy { $0.alpha == 0 })
        for frame in 1...90 {
            time = 1.8 + Double(frame) / 60
            canvas.advanceFrame(delta: 1 / 60)
            if frame == 66 {
                let reserved = stage.snapshot.filter { $0.index == 1 }
                XCTAssertEqual(reserved.count, 2)
                XCTAssertTrue(reserved.allSatisfy { $0.alpha == 0 })
            }
        }
        XCTAssertEqual(stage.snapshot.filter { $0.index == 1 && $0.alpha > 0 }.count, 2)
        XCTAssertTrue(stage.snapshot.filter { $0.index == 0 }.allSatisfy { $0.alpha > 0 })
    }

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
                XCTAssertEqual(a.rows.map(\.retirement), b.rows.map(\.retirement))
                // Dispatch is per line, but the number of armed runs depends on
                // layout, since the stage can have several runs per source line.
                let rollingSelection = a.blossomDiagnostics?.components(separatedBy: "; armed=").first
                let fullSelection = b.blossomDiagnostics?.components(separatedBy: "; armed=").first
                XCTAssertEqual(rollingSelection, fullSelection)
            }
        }
        for canvas in [rolling, full] {
            let stats = canvas.performanceSummary
            XCTAssertGreaterThan(stats.frames, 0)
            let stage = canvas.subviews.compactMap { $0 as? FullScreenLyricsStage }.first
            print("Fullscreen=\(canvas.fullScreenLyrics) frames=\(stats.frames) CPU(ms) \(stats.cpu) GPU(ms) \(stats.gpu) " +
                  "cache(bytes) \(stats.peakCacheBytes) packs=\(stage?.packingCount ?? 0) segments=\(stage?.segmentationCount ?? 0)")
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

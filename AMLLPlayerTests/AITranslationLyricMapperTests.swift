@testable import AMLLPlayer
import XCTest

final class AITranslationLyricMapperTests: XCTestCase {
    private let candidate = LyricCandidate(
        source: .apple,
        sourceID: "song-1",
        title: "Midnight Train",
        artists: ["Hoshino"],
        album: "Night Album"
    )

    private func sampleDocument() -> LyricsDocument {
        let lines = [
            LyricLine(
                id: "l0",
                text: "Take the midnight train",
                start: 1.0,
                end: 4.0,
                words: [
                    LyricWord(text: "Take ", start: 1.0, end: 1.8),
                    LyricWord(text: "the ", start: 1.8, end: 2.3),
                    LyricWord(text: "midnight ", start: 2.3, end: 3.2),
                    LyricWord(text: "train", start: 3.2, end: 4.0),
                ],
                translation: "原有的旧翻译",
                romanization: "orig-rom",
                isBackground: false,
                isDuet: true,
                agent: "v1",
                precision: .word,
                ttmlParagraph: 1,
                ttmlVoice: 0
            ),
            LyricLine(id: "l1", text: "♪ 〜 ♪", start: 4.0, end: 6.0, precision: .line),
            LyricLine(id: "l2", text: "   ", start: 6.0, end: 7.0, precision: .line),
            LyricLine(
                id: "l3",
                text: "Don't look back",
                start: 7.0,
                end: 10.0,
                words: [LyricWord(text: "Don't look back", start: 7.0, end: 10.0)],
                isBackground: true,
                precision: .word,
                ttmlParagraph: 2,
                ttmlVoice: 1
            ),
        ]
        var document = LyricsDocument(candidate: candidate, lines: lines, language: "en", selectionReason: "test")
        document.romanizationTTMLTrack = RomanizationTTMLTrack(ttml: "<tt/>", cues: [])
        return document
    }

    func testExtractSkipsEmptyAndSymbolOnlyLinesAndEmitsZeroTimestamps() {
        let document = sampleDocument()
        let extracted = AITranslationLyricMapper.extract(from: document)
        XCTAssertEqual(extracted.count, 2)
        XCTAssertEqual(extracted[0].index, 0)
        XCTAssertFalse(extracted[0].isBackground)
        XCTAssertEqual(extracted[1].index, 3)
        XCTAssertTrue(extracted[1].isBackground)

        let prompt = AITranslationLyricMapper.buildUserPrompt(
            track: TrackIdentity(spotifyID: "spotify:1", title: "Midnight Train", artists: ["Hoshino"], album: "Night Album", duration: 200),
            candidate: candidate,
            lines: extracted,
            targetLanguage: .simplifiedChinese,
            mode: .deep
        )
        XCTAssertTrue(prompt.contains("0: Take the midnight train"))
        XCTAssertTrue(prompt.contains("3: [BG] Don't look back"))
        XCTAssertTrue(prompt.contains("Night Album"))
        XCTAssertFalse(prompt.contains("1.0"))
        XCTAssertFalse(prompt.contains("4.0"))
        XCTAssertFalse(prompt.contains("00:01"))
    }

    func testParseTranslationsHandlesMultipleFormatsAndRejectsOutOfScopeIndexes() {
        let expected: Set<Int> = [0, 3]

        let cleanJSON = #"{"translations":[{"i":0,"t":"乘上午夜列车"},{"i":3,"t":"[BG] 别回头"},{"i":99,"t":"越界行"}]}"#
        XCTAssertEqual(
            AITranslationLyricMapper.parseTranslations(from: cleanJSON, expectedIndexes: expected),
            [0: "乘上午夜列车", 3: "别回头"]
        )

        let fencedWithProse = """
        我已检索《Midnight Train》的创作背景：这是一首关于深夜启程的歌曲。
        ```json
        {
          "translations": [
            {"index": "0", "translation": "搭乘午夜列车\\n奔向黎明"},
            {"index": "3", "translation": "【BG】切勿回望"}
          ]
        }
        ```
        希望这份译文对你有帮助。
        """
        XCTAssertEqual(
            AITranslationLyricMapper.parseTranslations(from: fencedWithProse, expectedIndexes: expected),
            [0: "搭乘午夜列车 奔向黎明", 3: "切勿回望"]
        )

        let flatDict = #"{"0":"搭上子夜列车","3":"不要回头"}"#
        XCTAssertEqual(
            AITranslationLyricMapper.parseTranslations(from: flatDict, expectedIndexes: expected),
            [0: "搭上子夜列车", 3: "不要回头"]
        )

        let plainLines = """
        [0]: 搭午夜车
        3: 莫回首
        5: 忽略
        """
        XCTAssertEqual(
            AITranslationLyricMapper.parseTranslations(from: plainLines, expectedIndexes: expected),
            [0: "搭午夜车", 3: "莫回首"]
        )
    }

    func testApplyPreservesAllWordTimingsMetadataAndRomanizationTrack() {
        let base = sampleDocument()
        let updated = AITranslationLyricMapper.apply([0: "乘上午夜的列车", 3: "别再回头"], to: base)

        XCTAssertEqual(updated.lines[0].translation, "乘上午夜的列车")
        XCTAssertEqual(updated.lines[3].translation, "别再回头")
        XCTAssertEqual(updated.lines[0].start, base.lines[0].start)
        XCTAssertEqual(updated.lines[0].end, base.lines[0].end)
        XCTAssertEqual(updated.lines[0].words, base.lines[0].words)
        XCTAssertEqual(updated.lines[0].romanization, base.lines[0].romanization)
        XCTAssertEqual(updated.lines[0].isDuet, true)
        XCTAssertEqual(updated.lines[0].agent, "v1")
        XCTAssertEqual(updated.lines[3].isBackground, true)
        XCTAssertEqual(updated.romanizationTTMLTrack, base.romanizationTTMLTrack)
    }

    func testSameLanguageDetection() {
        let chineseLines = [
            IndexedSourceLine(index: 0, text: "窗外的麻雀 在电线杆上多嘴", isBackground: false, isDuet: false),
            IndexedSourceLine(index: 1, text: "你说这一句 很有夏天的感觉", isBackground: false, isDuet: false),
        ]
        XCTAssertTrue(AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: chineseLines, targetLanguage: .simplifiedChinese))
        XCTAssertFalse(AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: chineseLines, targetLanguage: .japanese))
        XCTAssertFalse(AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: chineseLines, targetLanguage: .english))

        let japaneseLines = [
            IndexedSourceLine(index: 0, text: "夢ならばどれほどよかったでしょう", isBackground: false, isDuet: false),
            IndexedSourceLine(index: 1, text: "未だにあなたのことを夢にみる", isBackground: false, isDuet: false),
        ]
        XCTAssertFalse(AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: japaneseLines, targetLanguage: .simplifiedChinese))
        XCTAssertTrue(AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: japaneseLines, targetLanguage: .japanese))

        let englishLines = [
            IndexedSourceLine(index: 0, text: "Yesterday all my troubles seemed so far away", isBackground: false, isDuet: false),
            IndexedSourceLine(index: 1, text: "Now it looks as though they are here to stay", isBackground: false, isDuet: false),
        ]
        XCTAssertFalse(AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: englishLines, targetLanguage: .simplifiedChinese))
        XCTAssertTrue(AITranslationLyricMapper.isPredominantlyTargetLanguage(lines: englishLines, targetLanguage: .english))
    }

    func testChunkingHandlesSingleBatchAndLongTracks() {
        let short = (0 ..< 150).map { IndexedSourceLine(index: $0, text: "Line \($0)", isBackground: false, isDuet: false) }
        XCTAssertEqual(AITranslationLyricMapper.chunks(from: short).count, 1)

        let long = (0 ..< 180).map { IndexedSourceLine(index: $0, text: "Line \($0)", isBackground: false, isDuet: false) }
        let split = AITranslationLyricMapper.chunks(from: long)
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split[0].count, 120)
        XCTAssertEqual(split[1].count, 60)
        XCTAssertEqual(split.flatMap { $0 }.map(\.index), Array(0 ..< 180))
    }

    func testProviderTranslationTargetLanguageDetection() {
        func docWithTranslations(_ values: [String]) -> LyricsDocument {
            let lines = values.enumerated().map { idx, t in
                LyricLine(id: "t-\(idx)", text: "Original line \(idx)", start: Double(idx), end: Double(idx + 1), translation: t, precision: .line)
            }
            return LyricsDocument(candidate: candidate, lines: lines, language: "en", selectionReason: "test")
        }

        XCTAssertFalse(AITranslationLyricMapper.hasProviderTranslation(in: docWithTranslations(["", ""]), matching: .simplifiedChinese))

        let englishDoc = docWithTranslations([
            "This is a story about dreams and freedom",
            "We keep searching for our tomorrow",
        ])
        XCTAssertFalse(AITranslationLyricMapper.hasProviderTranslation(in: englishDoc, matching: .simplifiedChinese))
        XCTAssertTrue(AITranslationLyricMapper.hasProviderTranslation(in: englishDoc, matching: .english))

        let japaneseDoc = docWithTranslations([
            "夢と自由についての物語",
            "僕らは明日を探し続けている",
        ])
        XCTAssertFalse(AITranslationLyricMapper.hasProviderTranslation(in: japaneseDoc, matching: .simplifiedChinese))
        XCTAssertTrue(AITranslationLyricMapper.hasProviderTranslation(in: japaneseDoc, matching: .japanese))

        let traditionalDoc = docWithTranslations([
            "這是一個關於夢想與自由的故事",
            "我們一直在尋找未來的方向",
        ])
        XCTAssertFalse(AITranslationLyricMapper.hasProviderTranslation(in: traditionalDoc, matching: .simplifiedChinese))
        XCTAssertTrue(AITranslationLyricMapper.hasProviderTranslation(in: traditionalDoc, matching: .traditionalChinese))

        let simplifiedDoc = docWithTranslations([
            "这是一个关于梦想与自由的故事",
            "我们一直在寻找未来的方向",
        ])
        XCTAssertTrue(AITranslationLyricMapper.hasProviderTranslation(in: simplifiedDoc, matching: .simplifiedChinese))
        XCTAssertFalse(AITranslationLyricMapper.hasProviderTranslation(in: simplifiedDoc, matching: .traditionalChinese))

        let neutralHanDoc = docWithTranslations([
            "我爱你 你爱我",
            "明天太阳升起",
        ])
        XCTAssertTrue(AITranslationLyricMapper.hasProviderTranslation(in: neutralHanDoc, matching: .simplifiedChinese))
    }

    func testPunctuationSanitizationAndIntentionalBlankLines() {
        XCTAssertEqual(AITranslationLyricMapper.sanitizeTranslatedLine("风吹过，雨落下。"), "风吹过 雨落下")
        XCTAssertEqual(AITranslationLyricMapper.sanitizeTranslatedLine("Hello, world."), "Hello world")
        XCTAssertEqual(AITranslationLyricMapper.sanitizeTranslatedLine("Wait... really?"), "Wait... really?")
        XCTAssertEqual(AITranslationLyricMapper.sanitizeTranslatedLine("超过1,000次！"), "超过1,000次！")

        let jsonWithAdlib = #"{"translations":[{"i":0,"t":"这是真的"},{"i":3,"t":""}]}"#
        let parsed = AITranslationLyricMapper.parseTranslations(from: jsonWithAdlib, expectedIndexes: [0, 3])
        XCTAssertEqual(parsed, [0: "这是真的", 3: ""])

        var base = sampleDocument()
        base.lines[3].translation = "耶耶耶"
        let applied = AITranslationLyricMapper.apply(parsed, to: base)
        XCTAssertEqual(applied.lines[0].translation, "这是真的")
        XCTAssertEqual(applied.lines[3].translation, "")
    }
}

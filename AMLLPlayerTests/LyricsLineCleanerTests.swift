@testable import AMLLPlayer
import XCTest

final class LyricsLineCleanerTests: XCTestCase {
    func testIdenticalAndSlashTranslationsAreSuppressedWhileNormalTranslationsStay() {
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("Yeah Yeah", matching: "Yeah Yeah"), "")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("  yeah   yeah ", matching: "Yeah Yeah"), "")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("Ｈｅｌｌｏ　Ｗｏｒｌｄ", matching: "Hello World"), "")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("//", matching: "Some English lyric"), "")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation(" // ", matching: "Some English lyric"), "")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("///", matching: "Some English lyric"), "")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("／／", matching: "Some English lyric"), "")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("黑/白之间", matching: "Between black and white"), "黑/白之间")
        XCTAssertEqual(LyricsLineCleaner.cleanedTranslation("正常的中文翻译", matching: "Normal English line"), "正常的中文翻译")
    }

    func testParserPipelineCleansRedundantTranslationsAndLowersTranslationCoverage() throws {
        let candidate = LyricCandidate(source: .netease, sourceID: "100", title: "Track", artists: ["Artist"])
        let bundle = LyricsAssetBundle(
            primary: LyricsAsset(
                format: .lrc,
                text: "[00:01]Yeah Yeah\n[00:03]Night sky\n[00:05]Morning light"
            ),
            translationAssets: [
                LyricsAsset(
                    format: .lrc,
                    text: "[00:01]yeah yeah\n[00:03]//\n[00:05] /// "
                ),
            ]
        )

        let document = try LyricsParserPipeline.parse(bundle, candidate: candidate, duration: 10)
        XCTAssertEqual(document.lines.count, 3)
        XCTAssertEqual(document.lines[0].translation, "")
        XCTAssertEqual(document.lines[1].translation, "")
        XCTAssertEqual(document.lines[2].translation, "")
        XCTAssertEqual(document.translationCoverage, 0, accuracy: 0.0001)
        XCTAssertFalse(AITranslationLyricMapper.hasProviderTranslation(in: document, matching: .simplifiedChinese))
    }

    func testAITranslationApplyAlsoSuppressesIdenticalOrSlashOutputs() {
        let candidate = LyricCandidate(source: .apple, sourceID: "a1", title: "Track", artists: ["Artist"])
        let base = LyricsDocument(
            candidate: candidate,
            lines: [
                LyricLine(id: "0", text: "La la la", start: 1, end: 2, translation: "旧翻译"),
                LyricLine(id: "1", text: "City lights", start: 2, end: 4, translation: "旧翻译2"),
                LyricLine(id: "2", text: "Stay with me", start: 4, end: 6, translation: ""),
            ],
            language: "en",
            selectionReason: "test"
        )

        let updated = AITranslationLyricMapper.apply([0: "la la la", 1: "//", 2: "留在我身边"], to: base)
        XCTAssertEqual(updated.lines[0].translation, "")
        XCTAssertEqual(updated.lines[1].translation, "")
        XCTAssertEqual(updated.lines[2].translation, "留在我身边")
    }

    func testQQAndNetEaseStripLeadingAndTrailingCreditsPreserveMiddleLyricsAndExtractSongwriters() throws {
        let qqCandidate = LyricCandidate(source: .qq, sourceID: "qq-1", title: "晴天", artists: ["周杰伦"])
        let lrc = """
        [00:00.00]晴天 - 周杰伦
        [00:01.00]作词：周杰伦
        [00:02.00]作曲：周杰伦 / 林俊杰
        [00:03.00]编曲：钟兴民
        [00:04.00]Lyrics by Alice
        [00:05.00]Produced by Bob
        [00:10.00]故事的小黄花
        [00:14.00]她说：别回头
        [00:18.00]回忆 - 是我们的歌
        [00:25.00]混音：张三
        [00:26.00]母带工程：李四
        [00:27.00]OP/SP：某音乐版权有限公司
        [00:28.00]未经许可，请勿翻唱
        """

        let bundle = LyricsAssetBundle(format: .lrc, original: lrc)
        let document = try LyricsParserPipeline.parse(bundle, candidate: qqCandidate, duration: 40)

        XCTAssertEqual(document.lines.map(\.text), [
            "故事的小黄花",
            "她说：别回头",
            "回忆 - 是我们的歌",
        ])
        XCTAssertEqual(document.songwriters, ["周杰伦", "林俊杰", "Alice"])
    }

    func testAppleSourceDoesNotStripLeadingOrTrailingLines() throws {
        let appleCandidate = LyricCandidate(source: .apple, sourceID: "am-1", title: "Song", artists: ["Artist"])
        let xml = #"""
        <tt><body><div>
          <p begin="1s" end="3s">作词：Someone</p>
          <p begin="3s" end="6s">Main lyric line</p>
        </div></body></tt>
        """#
        let document = try LyricsParserPipeline.parse(
            LyricsAssetBundle(format: .ttml, original: xml),
            candidate: appleCandidate,
            duration: 10
        )
        XCTAssertEqual(document.lines.map(\.text), ["作词：Someone", "Main lyric line"])
        XCTAssertTrue(document.songwriters.isEmpty)
    }

    func testAllCreditLinesSafetyGuardNeverEmptiesLyrics() {
        let neteaseCandidate = LyricCandidate(source: .netease, sourceID: "ne-1", title: "Pure", artists: ["Artist"])
        let lines = [
            LyricLine(id: "0", text: "Pure - Artist", start: 0, end: 2),
            LyricLine(id: "1", text: "此歌曲为没有填词的纯音乐，请您欣赏", start: 2, end: 5),
        ]
        let cleaned = LyricsLineCleaner.stripCredits(from: lines, candidate: neteaseCandidate)
        XCTAssertEqual(cleaned.lines.count, 2)
        XCTAssertTrue(cleaned.songwriters.isEmpty)
    }
}

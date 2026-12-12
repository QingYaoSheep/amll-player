import Foundation

enum LyricsLineCleaner {
    struct CreditsCleanupResult: Equatable, Sendable {
        var lines: [LyricLine]
        var songwriters: [String]
    }

    // MARK: - Translation Redundancy & Placeholder Filtering

    static func cleanedTranslation(_ translation: String, matching original: String) -> String {
        let trimmed = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let compactScalars = trimmed.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        if compactScalars.count >= 2 && compactScalars.allSatisfy({ $0.value == 0x002F || $0.value == 0xFF0F }) {
            return ""
        }

        let canonicalTranslation = canonicalComparisonKey(trimmed)
        let canonicalOriginal = canonicalComparisonKey(original)
        if !canonicalTranslation.isEmpty && canonicalTranslation == canonicalOriginal {
            return ""
        }
        return trimmed
    }

    static func cleanTranslations(in lines: inout [LyricLine]) {
        for index in lines.indices {
            lines[index].translation = cleanedTranslation(lines[index].translation, matching: lines[index].text)
        }
    }

    private static func canonicalComparisonKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - QQ / NetEase Leading & Trailing Credits Stripping

    static func stripCredits(from lines: [LyricLine], candidate: LyricCandidate) -> CreditsCleanupResult {
        guard candidate.source == .qq || candidate.source == .netease, !lines.isEmpty else {
            return CreditsCleanupResult(lines: lines, songwriters: [])
        }

        var extractedSongwriters: [String] = []
        var leadingCount = 0
        while leadingCount < lines.count {
            if let match = classifyCreditLine(lines[leadingCount].text, allowTitleArtistHeader: true, candidate: candidate) {
                extractedSongwriters.append(contentsOf: match.songwriters)
                leadingCount += 1
            } else {
                break
            }
        }

        var trailingStart = lines.count
        var trailingSongwriters: [String] = []
        while trailingStart > leadingCount {
            if let match = classifyCreditLine(lines[trailingStart - 1].text, allowTitleArtistHeader: false, candidate: candidate) {
                trailingSongwriters = match.songwriters + trailingSongwriters
                trailingStart -= 1
            } else {
                break
            }
        }

        guard leadingCount < trailingStart else {
            return CreditsCleanupResult(lines: lines, songwriters: [])
        }

        extractedSongwriters.append(contentsOf: trailingSongwriters)
        let dedupedSongwriters = deduplicateNames(extractedSongwriters)
        return CreditsCleanupResult(
            lines: Array(lines[leadingCount ..< trailingStart]),
            songwriters: dedupedSongwriters
        )
    }

    private struct CreditMatch {
        let songwriters: [String]
    }

    private static func classifyCreditLine(
        _ rawText: String,
        allowTitleArtistHeader: Bool,
        candidate: LyricCandidate
    ) -> CreditMatch? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let roleMatch = matchRoleColonLine(trimmed) {
            return roleMatch
        }
        if let byMatch = matchEnglishByLine(trimmed) {
            return byMatch
        }
        if isPlatformOrCopyrightLine(trimmed) {
            return CreditMatch(songwriters: [])
        }
        if allowTitleArtistHeader && isTitleArtistHeader(trimmed, candidate: candidate) {
            return CreditMatch(songwriters: [])
        }
        return nil
    }

    private static func matchRoleColonLine(_ line: String) -> CreditMatch? {
        guard let colonRange = line.rangeOfCharacter(from: CharacterSet(charactersIn: ":：")) else {
            return nil
        }
        var rawLabel = String(line[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        rawLabel = stripWrappingBrackets(rawLabel)
        guard !rawLabel.isEmpty, rawLabel.count <= 36 else { return nil }

        let segments = splitRoleSegments(rawLabel)
        guard !segments.isEmpty, segments.allSatisfy({ allCreditRoleLabels.contains($0) }) else {
            return nil
        }

        let value = String(line[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSongwriterRole = segments.contains { songwriterRoleLabels.contains($0) }
        let songwriters = hasSongwriterRole ? extractNames(from: value) : []
        return CreditMatch(songwriters: songwriters)
    }

    private static func matchEnglishByLine(_ line: String) -> CreditMatch? {
        guard line.count <= 120,
              let regex = englishByRegex
        else { return nil }
        let nsRange = NSRange(line.startIndex ..< line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, range: nsRange),
              let roleRange = Range(match.range(at: 1), in: line),
              let valueRange = Range(match.range(at: 2), in: line)
        else { return nil }

        let rawRole = String(line[roleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        let segments = splitRoleSegments(rawRole)
        guard !segments.isEmpty, segments.allSatisfy({ englishByRoles.contains($0) }) else {
            return nil
        }

        let value = String(line[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSongwriterRole = segments.contains { songwriterRoleLabels.contains($0) }
        let songwriters = hasSongwriterRole ? extractNames(from: value) : []
        return CreditMatch(songwriters: songwriters)
    }

    private static func isPlatformOrCopyrightLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        if lower.hasPrefix("©") || lower.hasPrefix("℗") || lower.hasPrefix("copyright") {
            return true
        }
        let boilerplateMarkers = [
            "未经许可",
            "未经著作权人",
            "请勿翻唱",
            "本歌词由",
            "版权所有",
            "all rights reserved",
            "此歌曲为没有填词的纯音乐",
            "纯音乐，请欣赏",
            "纯音乐 请欣赏",
        ]
        if boilerplateMarkers.contains(where: { lower.contains($0) }) {
            return true
        }
        if line.count <= 60 && (lower.contains("qq音乐") || lower.contains("网易云音乐")) {
            return true
        }
        return false
    }

    private static func isTitleArtistHeader(_ line: String, candidate: LyricCandidate) -> Bool {
        guard line.count <= 90 else { return false }
        let separators = [" - ", " — ", " – ", "－", "-"]
        var splitPair: (left: String, right: String)?
        for sep in separators {
            if let range = line.range(of: sep) {
                let left = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let right = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !left.isEmpty, !right.isEmpty {
                    splitPair = (left, right)
                    break
                }
            }
        }
        guard let splitPair else { return false }

        let normLeft = LyricsMatcher.normalized(splitPair.left)
        let normRight = LyricsMatcher.normalized(splitPair.right)
        let normTitle = LyricsMatcher.normalized(candidate.title)
        let normArtists = candidate.artists.map { LyricsMatcher.normalized($0) }.filter { !$0.isEmpty }

        let titleMatch = !normTitle.isEmpty
            && min(normLeft.count, normTitle.count) >= 2
            && (normLeft == normTitle || normLeft.hasPrefix(normTitle) || normTitle.hasPrefix(normLeft))
        let artistMatch = !normRight.isEmpty
            && normArtists.contains { normRight == $0 || normRight.contains($0) }

        return titleMatch || artistMatch
    }

    // MARK: - Role Dictionaries & Parsing Helpers

    private static let roleSplitRegex = try? NSRegularExpression(pattern: #"[/／、&+·]|\band\b"#, options: [.caseInsensitive])
    private static let englishByRegex = try? NSRegularExpression(pattern: #"^([A-Za-z][A-Za-z\s/&+]{0,36}?)\s+by\s+(.+)$"#, options: [.caseInsensitive])

    private static func splitRoleSegments(_ rawLabel: String) -> [String] {
        let normalized = replaceRegex(roleSplitRegex, in: rawLabel, with: "|")
        return normalized
            .split(separator: "|")
            .map { part -> String in
                var clean = String(part).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if clean.hasSuffix(" by") {
                    clean = String(clean.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return clean
            }
            .filter { !$0.isEmpty }
    }

    private static func replaceRegex(_ regex: NSRegularExpression?, in text: String, with template: String) -> String {
        guard let regex else { return text }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    private static func stripWrappingBrackets(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(Character, Character)] = [("【", "】"), ("[", "]"), ("（", "）"), ("(", ")")]
        while let first = result.first, let last = result.last,
              pairs.contains(where: { $0.0 == first && $0.1 == last }) {
            result = String(result.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func extractNames(from rawValue: String) -> [String] {
        let separators = CharacterSet(charactersIn: "/／、&,，;；")
        let ignored = Set(["", "无", "未知", "unknown", "none", "-", "—", "/"])
        return rawValue
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !ignored.contains($0.lowercased()) }
    }

    private static func deduplicateNames(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmed.lowercased()
            guard !trimmed.isEmpty, seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    private static let headerRoleLabels: Set<String> = [
        "歌名", "歌曲", "曲名", "title", "song",
    ]

    private static let songwriterRoleLabels: Set<String> = [
        "作词", "作詞", "词", "詞", "填词", "填詞", "中文词", "中文詞", "英文词", "英文詞", "原词", "原詞",
        "作曲", "曲", "词曲", "詞曲",
        "lyrics", "lyricist", "words", "music", "composed", "composer", "written", "songwriter", "songwriters",
    ]

    private static let productionRoleLabels: Set<String> = [
        "编曲", "編曲", "制作人", "製作人", "制作", "製作", "配唱制作人", "配唱制作", "配唱製作人", "配唱製作",
        "执行制作人", "执行制作", "联合制作人", "联合制作", "监制", "監製", "策划", "总策划", "统筹", "项目统筹",
        "艺人统筹", "企划", "出品", "出品人", "发行", "發行", "唱片公司", "版权", "版權", "版权运营", "词曲版权",
        "录音版权", "op", "sp", "混音", "混音师", "混音室", "混音工程", "母带", "母帶", "母带处理", "母带工程",
        "母带工程师", "录音", "錄音", "录音师", "录音室", "录音棚", "人声录音", "人声编辑", "音频编辑", "修音",
        "和声", "和聲", "和声编写", "和声演唱", "合声", "伴唱", "演唱", "原唱", "翻唱", "主唱", "吉他", "木吉他",
        "电吉他", "贝斯", "貝斯", "贝司", "鼓", "架子鼓", "打击乐", "钢琴", "鋼琴", "键盘", "鍵盤", "弦乐", "弦樂",
        "弦乐编写", "弦乐团", "小提琴", "大提琴", "萨克斯", "合成器", "管弦乐", "笛子", "古筝", "二胡", "琵琶",
        "唢呐", "演奏", "乐器", "指挥", "音乐总监", "音乐制作", "声音设计", "封面设计", "视觉设计", "文案",
        "鸣谢", "鳴謝", "特别鸣谢", "宣传", "推广", "营销", "商务", "翻译", "翻譯", "译者", "校对",
        "歌词贡献者", "翻译贡献者", "歌词整理", "lrc制作", "时间轴",
        "arranged", "arranger", "produced", "producer", "mixed", "mixing", "mastered", "master", "mastering",
        "recorded", "recording", "vocal", "vocals", "backing vocals", "chorus", "guitar", "bass", "drums",
        "piano", "keyboard", "strings", "violin", "cello", "saxophone", "percussion", "programming",
        "synthesizer", "executive producer", "director", "publisher", "translator", "translation",
        "performed", "singer", "artist",
    ]

    private static let allCreditRoleLabels: Set<String> = {
        headerRoleLabels.union(songwriterRoleLabels).union(productionRoleLabels)
    }()

    private static let englishByRoles: Set<String> = [
        "lyrics", "words", "music", "composed", "arranged", "produced", "written",
        "mixed", "mastered", "recorded", "performed", "sung", "vocal", "vocals", "translated",
    ]
}

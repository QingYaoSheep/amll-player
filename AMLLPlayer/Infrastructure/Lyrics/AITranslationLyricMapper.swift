import CryptoKit
import Foundation
import NaturalLanguage

struct IndexedSourceLine: Equatable, Sendable {
    let index: Int
    let text: String
    let isBackground: Bool
    let isDuet: Bool
}

enum AITranslationLyricMapper {
    static func extract(from document: LyricsDocument) -> [IndexedSourceLine] {
        document.lines.enumerated().compactMap { index, line in
            let trimmed = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, containsLinguisticContent(trimmed) else { return nil }
            return IndexedSourceLine(
                index: index,
                text: trimmed,
                isBackground: line.isBackground,
                isDuet: line.isDuet
            )
        }
    }

    private static func containsLinguisticContent(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
        }
    }

    static func contentHash(lines: [IndexedSourceLine], track: TrackIdentity?, candidate: LyricCandidate) -> String {
        let title = (track?.title.isEmpty == false ? track?.title : nil) ?? candidate.title
        let artists = ((track?.artists.isEmpty == false ? track?.artists : nil) ?? candidate.artists).joined(separator: ",")
        let album = (track?.album.isEmpty == false ? track?.album : nil) ?? candidate.album
        var canonical = "\(title)|\(artists)|\(album)\n"
        for line in lines {
            canonical += "\(line.index)|\(line.isBackground ? 1 : 0)|\(line.text)\n"
        }
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isPredominantlyTargetLanguage(lines: [IndexedSourceLine], targetLanguage: AITranslationTargetLanguage) -> Bool {
        matchesTargetLanguage(
            texts: lines.map(\.text),
            targetLanguage: targetLanguage,
            minimumScalars: 6,
            minimumHanRatio: 0.45,
            strictChineseVariant: false
        )
    }

    /// Evaluates whether the lyrics source already carries translations in the user's target language.
    /// Strictly distinguishes Simplified vs Traditional Chinese so Traditional translations trigger
    /// Simplified AI translation (and vice-versa).
    static func hasProviderTranslation(in document: LyricsDocument, matching targetLanguage: AITranslationTargetLanguage) -> Bool {
        guard document.translationCoverage >= 0.15 else { return false }
        let usableTranslations = document.lines.compactMap { line -> String? in
            let trimmed = line.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, containsLinguisticContent(trimmed) else { return nil }
            return trimmed
        }
        guard !usableTranslations.isEmpty else { return false }
        return matchesTargetLanguage(
            texts: usableTranslations,
            targetLanguage: targetLanguage,
            minimumScalars: 4,
            minimumHanRatio: 0.35,
            strictChineseVariant: true
        )
    }

    private static func matchesTargetLanguage(
        texts: [String],
        targetLanguage: AITranslationTargetLanguage,
        minimumScalars: Int,
        minimumHanRatio: Double,
        strictChineseVariant: Bool
    ) -> Bool {
        let joined = texts.prefix(60).joined(separator: "\n")
        let nonWhitespace = joined.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0)
                && !CharacterSet.punctuationCharacters.contains($0)
                && !CharacterSet.symbols.contains($0)
        }
        guard nonWhitespace.count >= minimumScalars else { return false }

        var hanScalars: [Unicode.Scalar] = []
        var kanaCount = 0
        var hangulCount = 0
        var latinCount = 0
        for scalar in nonWhitespace {
            let v = scalar.value
            if (0x3040 ... 0x30FF).contains(v) || (0x31F0 ... 0x31FF).contains(v) || (0xFF65 ... 0xFF9F).contains(v) {
                kanaCount += 1
            } else if (0xAC00 ... 0xD7AF).contains(v) || (0x1100 ... 0x11FF).contains(v) || (0x3130 ... 0x318F).contains(v) {
                hangulCount += 1
            } else if (0x4E00 ... 0x9FFF).contains(v) || (0x3400 ... 0x4DBF).contains(v) || (0xF900 ... 0xFAFF).contains(v) {
                hanScalars.append(scalar)
            } else if (0x0041 ... 0x007A).contains(v) || (0x00C0 ... 0x024F).contains(v) {
                latinCount += 1
            }
        }

        let hanCount = hanScalars.count
        let total = Double(nonWhitespace.count)
        let hanRatio = Double(hanCount) / total
        let kanaRatio = Double(kanaCount) / total
        let hangulRatio = Double(hangulCount) / total
        let targetCode = targetLanguage.resolvedBCP47

        switch targetCode {
        case "zh-Hans", "zh-Hant":
            guard hanRatio >= minimumHanRatio, kanaRatio < 0.05, hangulRatio < 0.05 else {
                return false
            }
            guard strictChineseVariant, hanCount > 0 else {
                return true
            }
            let hanSample = String(String.UnicodeScalarView(hanScalars))
            let toHans = hanSample.applyingTransform(StringTransform(rawValue: "Hant-Hans"), reverse: false) ?? hanSample
            let toHant = hanSample.applyingTransform(StringTransform(rawValue: "Hans-Hant"), reverse: false) ?? hanSample
            let toHansDiff = zip(hanSample, toHans).filter { $0 != $1 }.count
            let toHantDiff = zip(hanSample, toHant).filter { $0 != $1 }.count
            if targetCode == "zh-Hans" {
                let clearlyTraditional = toHansDiff > toHantDiff && (Double(toHansDiff) / Double(hanCount) >= 0.03 || toHansDiff >= 2)
                return !clearlyTraditional
            } else {
                let clearlySimplified = toHantDiff > toHansDiff && (Double(toHantDiff) / Double(hanCount) >= 0.03 || toHantDiff >= 2)
                return !clearlySimplified
            }
        case "ja":
            return kanaRatio >= 0.12
        case "ko":
            return hangulRatio >= 0.30
        default:
            let cjkRatio = Double(hanCount + kanaCount + hangulCount) / total
            if cjkRatio > 0.15 { return false }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(joined)
            guard let dominant = recognizer.dominantLanguage else { return false }
            let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0
            let targetBase = targetCode.split(separator: "-").first.map(String.init)?.lowercased() ?? targetCode.lowercased()
            let detectedBase = dominant.rawValue.split(separator: "-").first.map(String.init)?.lowercased() ?? dominant.rawValue.lowercased()
            if detectedBase == targetBase && confidence >= 0.65 {
                return true
            }
            if targetBase == "en" && Double(latinCount) / total >= 0.85 && detectedBase == "en" {
                return true
            }
            return false
        }
    }

    static func chunks(from lines: [IndexedSourceLine], singleBatchLimit: Int = 150, chunkSize: Int = 120) -> [[IndexedSourceLine]] {
        guard !lines.isEmpty else { return [] }
        if lines.count <= singleBatchLimit {
            return [lines]
        }
        let step = max(1, chunkSize)
        var result: [[IndexedSourceLine]] = []
        var offset = 0
        while offset < lines.count {
            let end = min(lines.count, offset + step)
            result.append(Array(lines[offset ..< end]))
            offset = end
        }
        return result
    }

    static func buildUserPrompt(
        track: TrackIdentity?,
        candidate: LyricCandidate,
        lines: [IndexedSourceLine],
        targetLanguage: AITranslationTargetLanguage,
        mode: AITranslationMode,
        priorContext: [(source: String, translated: String)] = [],
        chunkInfo: (current: Int, total: Int)? = nil
    ) -> String {
        let title = (track?.title.isEmpty == false ? track?.title : nil) ?? candidate.title
        let artists = ((track?.artists.isEmpty == false ? track?.artists : nil) ?? candidate.artists).joined(separator: ", ")
        let album = (track?.album.isEmpty == false ? track?.album : nil) ?? candidate.album

        var sections: [String] = []
        var metaLines = [
            "歌曲名：\(title.isEmpty ? "未知" : title)",
            "歌手：\(artists.isEmpty ? "未知" : artists)",
        ]
        if !album.isEmpty {
            metaLines.append("专辑：\(album)")
        }
        metaLines.append("目标语言：\(targetLanguage.promptDisplayName)")
        if mode == .deep {
            metaLines.append("模式要求：请先联网检索歌曲名、歌手名与专辑名，结合该歌曲/专辑概念进行信达雅翻译（单行保持简短凝练）。")
        }
        if let chunkInfo, chunkInfo.total > 1 {
            metaLines.append("分段：第 \(chunkInfo.current) / \(chunkInfo.total) 段（仅翻译本段给出的行号）")
        }
        sections.append(metaLines.joined(separator: "\n"))

        if !priorContext.isEmpty {
            let refLines = priorContext.suffix(8).map { "- \($0.source) => \($0.translated)" }.joined(separator: "\n")
            sections.append("前文已译参考（仅用于保持用词与副歌统一，无需重复输出）：\n\(refLines)")
        }

        let numbered = lines.map { line in
            let prefix = line.isBackground ? "[BG] " : ""
            return "\(line.index): \(prefix)\(line.text)"
        }.joined(separator: "\n")
        sections.append("待翻译歌词（仅输出 JSON，严禁改写或遗漏行号）：\n\(numbered)")

        return sections.joined(separator: "\n\n")
    }

    static func parseTranslations(from rawText: String, expectedIndexes: Set<Int>) -> [Int: String] {
        guard !expectedIndexes.isEmpty else { return [:] }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }

        var candidates: [String] = [trimmed]
        candidates.append(contentsOf: extractCodeFences(from: trimmed))
        candidates.append(contentsOf: extractBalancedJSONSubstrings(from: trimmed))

        for candidate in candidates {
            if let parsed = decodeJSONTranslations(candidate, expectedIndexes: expectedIndexes), !parsed.isEmpty {
                return parsed
            }
        }
        return parseLineFallback(from: trimmed, expectedIndexes: expectedIndexes)
    }

    private static func extractCodeFences(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"```(?:json)?\s*([\s\S]*?)\s*```"#, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let innerRange = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[innerRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func extractBalancedJSONSubstrings(from text: String) -> [String] {
        var results: [String] = []
        for (openChar, closeChar) in [("{", "}"), ("[", "]")] as [(Character, Character)] {
            var depth = 0
            var startIndex: String.Index?
            var inString = false
            var escaping = false

            for idx in text.indices {
                let ch = text[idx]
                if escaping {
                    escaping = false
                    continue
                }
                if ch == "\\" && inString {
                    escaping = true
                    continue
                }
                if ch == "\"" {
                    inString.toggle()
                    continue
                }
                guard !inString else { continue }
                if ch == openChar {
                    if depth == 0 {
                        startIndex = idx
                    }
                    depth += 1
                } else if ch == closeChar, depth > 0 {
                    depth -= 1
                    if depth == 0, let start = startIndex {
                        results.append(String(text[start ... idx]))
                        startIndex = nil
                    }
                }
            }
        }
        return results
    }

    private static func decodeJSONTranslations(_ jsonString: String, expectedIndexes: Set<Int>) -> [Int: String]? {
        guard let data = jsonString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }

        if let dict = object as? [String: Any] {
            for arrayKey in ["translations", "lines", "items", "lyrics", "data"] {
                if let array = dict[arrayKey] as? [[String: Any]] {
                    let mapped = mapObjectArray(array, expectedIndexes: expectedIndexes)
                    if !mapped.isEmpty { return mapped }
                }
            }
            var flatMapped: [Int: String] = [:]
            for (key, value) in dict {
                guard let idx = Int(key.trimmingCharacters(in: .whitespacesAndNewlines)),
                      expectedIndexes.contains(idx),
                      let text = value as? String
                else { continue }
                flatMapped[idx] = sanitizeTranslatedLine(text)
            }
            if !flatMapped.isEmpty { return flatMapped }
        } else if let array = object as? [[String: Any]] {
            let mapped = mapObjectArray(array, expectedIndexes: expectedIndexes)
            if !mapped.isEmpty { return mapped }
        }
        return nil
    }

    private static func mapObjectArray(_ items: [[String: Any]], expectedIndexes: Set<Int>) -> [Int: String] {
        var result: [Int: String] = [:]
        for item in items {
            guard let index = parseIndex(from: item),
                  expectedIndexes.contains(index),
                  let text = parseText(from: item)
            else { continue }
            result[index] = sanitizeTranslatedLine(text)
        }
        return result
    }

    private static func parseIndex(from dict: [String: Any]) -> Int? {
        for key in ["i", "index", "id", "line"] {
            if let value = dict[key] as? Int { return value }
            if let value = dict[key] as? Double { return Int(value) }
            if let value = dict[key] as? String, let parsed = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return parsed
            }
        }
        return nil
    }

    private static func parseText(from dict: [String: Any]) -> String? {
        for key in ["t", "translation", "text", "tr", "translated"] {
            if let value = dict[key] as? String { return value }
        }
        return nil
    }

    private static func parseLineFallback(from text: String, expectedIndexes: Set<Int>) -> [Int: String] {
        var result: [Int: String] = [:]
        guard let regex = try? NSRegularExpression(pattern: #"^\s*(?:\[(\d+)\]|(\d+))\s*[:：\-]\s*(.+)$"#) else {
            return result
        }
        for rawLine in text.components(separatedBy: .newlines) {
            let nsRange = NSRange(rawLine.startIndex ..< rawLine.endIndex, in: rawLine)
            guard let match = regex.firstMatch(in: rawLine, range: nsRange) else { continue }
            let idxRange = Range(match.range(at: 1), in: rawLine) ?? Range(match.range(at: 2), in: rawLine)
            guard let idxRange,
                  let idx = Int(rawLine[idxRange]),
                  expectedIndexes.contains(idx),
                  let textRange = Range(match.range(at: 3), in: rawLine)
            else { continue }
            let clean = sanitizeTranslatedLine(String(rawLine[textRange]))
            guard !clean.isEmpty else { continue }
            result[idx] = clean
        }
        return result
    }

    static func sanitizeTranslatedLine(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["[BG]", "[bg]", "【BG】", "【bg】"] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !text.isEmpty else { return "" }

        // Replace full-width commas and non-numeric ASCII commas with spaces.
        text = text.replacingOccurrences(of: "，", with: " ")
            .replacingOccurrences(of: #"(?<!\d),|,(?!\d)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "。", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing single ASCII period while keeping ellipsis ("...").
        while text.hasSuffix(".") && !text.hasSuffix("..") {
            text.removeLast()
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    static func apply(_ translations: [Int: String], to base: LyricsDocument) -> LyricsDocument {
        var updated = base
        for (index, translated) in translations {
            guard updated.lines.indices.contains(index) else { continue }
            updated.lines[index].translation = LyricsLineCleaner.cleanedTranslation(
                translated,
                matching: updated.lines[index].text
            )
        }
        return updated
    }
}

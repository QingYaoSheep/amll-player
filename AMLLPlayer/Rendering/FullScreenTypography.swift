import Foundation
import NaturalLanguage

/// Hints for typography only. No timing changes are passed to the run store.
struct FullScreenTypography {
    let focus: Int?
    let secondary: Int?
    let targetWidth: CGFloat?
    let preferredRatio: CGFloat
    let breakCosts: [CGFloat] // penalty for ending a row after each word
    let fast: Bool

    private static let weak = Set("a an the and or but to at of in for with on by from as after before into through my your our his her its their this that these those i you he she we they it is are was were am be been do does did have has had will can could would should i'll i'm you're it's 的 了 着 和 在 与 へ の を に が は で と".split(separator: " ").map(String.init))
    private static let fillers = Set("ah aah oh ooh uh um la na yeah woo 啊 哦 嗯 呀 啦 あ ああ".split(separator: " ").map(String.init))
    private static let particles: Set<String> = ["了", "的", "着", "は", "に", "を", "へ", "が", "の", "で"]
    private static let stops = CharacterSet(charactersIn: ",.!?;:，。！？、；：…")
    private static let trim = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)

    private static func normalize(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: trim)
    }

    /// A pair has to recur in two non-overlapping passages. Adjacent pairs
    /// naturally cover longer refrains without rescanning the document.
    static func repeated(in source: [LyricLine]) -> Set<Int> {
        struct Pair: Hashable { let first: String; let second: String }
        var seen: [Pair: (Int, Int)] = [:]
        var previous: (Int, String)?
        var matches = Set<Int>()
        for (i, line) in source.enumerated() where !line.isBackground {
            let words = line.text.components(separatedBy: trim).map(normalize).filter { !$0.isEmpty }
            guard !line.isCredits, words.contains(where: { !fillers.contains($0) && !weak.contains($0) }) else {
                previous = nil
                continue
            }
            let key = words.joined(separator: " ")
            if let (j, prior) = previous, prior != key {
                let pair = Pair(first: prior, second: key)
                if let (a, b) = seen[pair] {
                    if b < j { matches.formUnion([a, b, j, i]) }
                } else {
                    seen[pair] = (j, i)
                }
            }
            previous = (i, key)
        }
        return matches
    }

    init(_ words: [FullScreenWord], line: LyricLine, repeated: Bool) {
        let keys = words.map { Self.normalize($0.text) }
        let timed = line.precision == .word && !line.words.isEmpty
        let intervals = zip(words, words.dropFirst()).map { $1.start - $0.start }
        func median(_ samples: [Double]) -> Double {
            let sorted = samples.filter { $0 > 0 && $0.isFinite }.sorted()
            return sorted.isEmpty ? 0 : sorted[(sorted.count - 1) / 2]
        }
        let beat = median(intervals)
        fast = timed && beat > 0 && beat < 0.26
        let durations = words.enumerated().map { i, word -> Double in
            // Exclude gaps and clamp inherited phrase ends at the next onset.
            let limit = i < intervals.count ? words[i + 1].start : Double.infinity
            var last = word.start
            var duration = 0.0
            for node in word.nodes {
                let part = line.words[node]
                let sharedEnd = line.words.count > 1 && part.end == line.words.first?.end &&
                    part.end == line.words.last?.end
                if !sharedEnd { duration += max(0, min(limit, part.end) - max(last, part.start)) }
                last = max(last, part.end)
            }
            return duration
        }
        let typical = max(0.18, median(durations))
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        let source = timed ? line.words.map(\.text).joined() : line.text
        tagger.string = source
        var costs = Array(repeating: CGFloat.zero, count: words.count)
        var winner: Int?
        var bestMeaning = 0.0
        var bestScore = 0.0
        for i in words.indices {
            let key = keys[i]
            let next = i + 1
            let stop = words[i].text.unicodeScalars.last.map { Self.stops.contains($0) } ?? false
            let pause = timed && i < intervals.count && intervals[i] - durations[i] > 0.16
            if stop || pause {
                costs[i] = -0.16
            } else if next < keys.count && (Self.weak.contains(key) || Self.particles.contains(keys[next])) {
                costs[i] = 0.85
            }
            guard key.rangeOfCharacter(from: .letters) != nil, !Self.fillers.contains(key),
                  !Self.weak.contains(key), !line.isBackground, !line.isCredits else { continue }
            var meaning = key.count >= 5 ? 0.76 : 0.58
            if let range = Range(words[i].range, in: source),
               let start = source[range].firstIndex(where: { $0.isLetter }) {
                let tag = tagger.tag(at: start, unit: .word, scheme: .lexicalClass).0
                switch tag {
                case .noun: meaning = 0.96
                case .verb, .adjective: meaning = 0.87
                case .determiner, .preposition, .conjunction: meaning = 0.25
                default: break
                }
                if tag == .adjective && !stop && !pause { costs[i] = max(costs[i], 0.52) }
            }
            let sustained = min(1, max(0, durations[i] / typical - 1))
            let gap = i > 0 ? intervals[i - 1] : 0
            let stress = beat > 0 ? min(1, max(0, gap / beat - 1)) : 0
            var score = 0.50 * meaning + (repeated ? 0.15 : 0)
            var weight = 0.65
            if timed && durations[i] > 0 && words.count > 1 {
                score += 0.20 * sustained
                weight += 0.20
            }
            if beat > 0 && i > 0 {
                score += 0.15 * stress
                weight += 0.15
            }
            score /= weight
            if meaning > bestMeaning || (meaning == bestMeaning && score > bestScore) {
                winner = i
                bestMeaning = meaning
                bestScore = score
            }
        }
        breakCosts = costs
        let strong = bestMeaning >= 0.72 && bestScore >= 0.70
        focus = strong ? winner : nil
        secondary = !strong && words.count > 2 && bestMeaning > 0.55 ? winner : nil
        if words.count <= 2 {
            let quiet = keys.allSatisfy { Self.fillers.contains($0) }
            targetWidth = quiet ? 0.46 : (strong ? 0.76 : 0.618)
        } else {
            targetWidth = nil
        }
        if words.count <= 1 || line.isBackground {
            preferredRatio = 1
        } else if strong {
            preferredRatio = fast || words.count > 11 ? 1.35 : (words.count <= 4 && bestScore > 0.85 ? 2.2 : 1.618)
        } else {
            preferredRatio = 1
        }
    }

    func ratio(voices: Int) -> CGFloat {
        if voices >= 3 { return min(preferredRatio, 1.16) }
        if voices == 2 { return min(preferredRatio, preferredRatio > 1.618 ? 1.618 : 1.35) }
        return preferredRatio
    }
}

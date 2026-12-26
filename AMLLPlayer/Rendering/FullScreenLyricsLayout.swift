import Foundation
import NaturalLanguage
import CoreGraphics

/// A lexical unit may span several timed syllables. The original clock, indices
/// and pronunciation mapping remain on the source document.
struct FullScreenWord {
    let text: String
    let range: NSRange
    let nodes: [Int]
    let start: Double
    let duration: Double

    static func segment(_ line: LyricLine, tokens: [RomanizationToken] = []) -> [Self] {
        let timed = line.precision == .word && !line.words.isEmpty
        let text = timed ? line.words.map(\.text).joined() : line.text
        let ns = text as NSString
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var starts = [0]
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let index = NSRange(range, in: text).location
            if index > 0 { starts.append(index) }
            return true
        }
        var boundaries = [0]
        if timed {
            for word in line.words { boundaries.append(boundaries.last! + word.text.utf16.count) }
            // A timed node, annotation or pronunciation must have one owner.
            // Fall back to the native word boundaries when the tokenizer
            // misses a script or a symbol separated by whitespace.
            let chunks = AMLLWordSegmentation.mappedChunks(line.words)
            for chunk in chunks {
                guard let atom = chunk.first else { continue }
                let offset = boundaries[atom.sourceWordIndex] + atom.sourceRange.location
                guard offset > 0, offset < ns.length,
                      ns.character(at: offset - 1) == 32 || ns.character(at: offset - 1) == 9,
                      ns.rangeOfComposedCharacterSequence(at: offset).location == offset else { continue }
                starts.append(offset)
            }
            let legal = Set(boundaries)
            starts = starts.compactMap { offset in
                // A separator may be attached to either provider node.
                // Move only through spaces, never across a spoken syllable.
                var boundary = offset
                while boundary > 0 && !legal.contains(boundary) {
                    let c = ns.character(at: boundary - 1)
                    guard c == 32 || c == 9 else { return nil }
                    boundary -= 1
                }
                if tokens.contains(where: { $0.utf16Start < boundary && boundary < $0.utf16End }) { return nil }
                return boundary
            }
        }
        starts = Array(Set(starts)).sorted()
        starts.append(ns.length)
        var result: [Self] = []
        var node = 0
        var lo = 0
        for hi in starts.dropFirst() where hi > lo {
            let range = NSRange(location: lo, length: hi - lo)
            let value = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            var indices: [Int] = []
            while timed && node < line.words.count && boundaries[node + 1] <= hi {
                if !line.words[node].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    indices.append(node)
                }
                node += 1
            }
            lo = hi
            let begin = indices.first.map { line.words[$0].start } ?? line.start
            let end = indices.last.map { line.words[$0].end } ?? begin
            result.append(.init(text: value, range: range, nodes: indices,
                                start: begin, duration: max(0, end - begin)))
        }
        return result
    }

    /// Start on the source clock. Line-only lyrics stagger within the line,
    /// leaving enough time for even the last group to finish its entrance.
    static func reveal(time: Double, start: Double, duration: Double, ordinal: Int, count: Int) -> Double {
        guard time >= start else { return 0 }
        guard duration > 0 else { return 1 }
        let spread = min(0.32, duration * 0.38)
        let delay = count > 1 ? spread * Double(ordinal) / Double(count - 1) : 0
        let fade = min(0.18, duration * 0.55)
        let t = min(1, max(0, time - start - delay) / fade)
        return 1 - pow(1 - t, 3)
    }
}

/// One curve for the stage, so text, pronunciation and translations stay
/// together. A dropped frame cannot consume the entire handoff.
struct FullScreenReflow {
    private var elapsed: Double = 0
    private var duration: Double = 0

    mutating func begin(travel: CGFloat, height: CGFloat) {
        elapsed = 0
        duration = 0.44 + 0.22 * min(1, Double(travel / max(1, height)) * 2)
    }

    mutating func advance(delta: Double, immediate: Bool) -> CGFloat {
        if immediate { duration = 0 }
        guard duration > 0 else { return 1 }
        elapsed += min(1.0 / 30, max(0, delta))
        let t = min(1, elapsed / duration)
        return CGFloat(t * t * (3 - 2 * t))
    }
}

/// Keep the rolling engine's row IDs, but use paragraph ownership even for
/// AMLL, whose scroll model can promote a second background to a main row.
struct FullScreenVoices {
    struct Group {
        let main: Int
        let above: [Int]
        let below: [Int]
        let first: Double
        let last: Double
    }

    private let groups: [Group]
    private let latestEnd: [Double]

    init(_ document: AMLLDisplayDocument) {
        let all = !document.blossomGrouping && document.sourceBackgroundFlags.contains(true)
            ? AMLLDisplayDocument(lines: document.source, blossom: true) : document
        let starts = document.actualLineStarts
        let ends = document.actualLineEnds
        let ordered = all.groups.indices.compactMap { index -> Group? in
            let main = all.groups[index].main
            guard document.source.indices.contains(main) else { return nil }
            let children = all.voices[index]
            return Group(main: main,
                         above: children.filter { starts[$0] < starts[main] },
                         below: children.filter { starts[$0] >= starts[main] },
                         first: children.reduce(starts[main]) { min($0, starts[$1]) },
                         last: children.reduce(ends[main]) { max($0, ends[$1]) })
        }.sorted { lhs, rhs in
            lhs.first == rhs.first ? lhs.main < rhs.main : lhs.first < rhs.first
        }
        groups = ordered
        var end = -Double.infinity
        latestEnd = ordered.map { group in
            end = max(end, group.last)
            return end
        }
    }

    private func firstAfter(_ time: Double) -> Int {
        var low = 0
        var high = groups.count
        while low < high {
            let mid = low + (high - low) / 2
            if groups[mid].first <= time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func upcoming(at time: Double) -> Int? {
        let index = firstAfter(time)
        guard groups.indices.contains(index), groups[index].first < time + 2 else { return nil }
        return groups[index].main
    }

    /// Reserve space only for actual overlaps. Early selection may give an
    /// existing lead slightly longer to move, but never retires a singing line
    /// or makes a future word visible.
    func layout(at time: Double, selected: (Int) -> Bool) -> [Int] {
        let upper = firstAfter(time + 0.42)
        var lower = upper
        while lower > 0, latestEnd[lower - 1] > time { lower -= 1 }
        let activeEnd = groups[lower..<upper].reduce(time) { end, group in
            group.first <= time ? max(end, group.last) : end
        }
        let active = groups[lower..<upper].filter { group in
            guard group.last > time else { return false }
            if group.first <= time { return true }
            return group.first < activeEnd && (group.first <= time + 0.34 || selected(group.main))
        }
        var result: [Int] = []
        for group in active {
            result.append(contentsOf: group.above)
            result.append(group.main)
            result.append(contentsOf: group.below)
        }
        return result
    }

    /// Allocate more room to denser text without letting a one-word answer
    /// disappear next to a long lead. Areas are measured before fitting.
    static func shares(_ parts: [(area: CGFloat, background: Bool)]) -> [CGFloat] {
        let leads = parts.filter { !$0.background }
        let average = max(1, leads.reduce(CGFloat.zero) { $0 + $1.area } / CGFloat(max(1, leads.count)))
        let weights = parts.map { part -> CGFloat in
            if part.background { return 0.44 }
            return min(1.25, max(0.75, (part.area / average).squareRoot()))
        }
        let total = max(0.01, weights.reduce(0, +))
        return weights.map { $0 / total }
    }
}

/// Pack measured typographic boxes in reading order. A single scale is used
/// for the whole stanza so separate words don't jump when another voice enters.
struct FullScreenPacking {
    let boxes: [CGRect]
    let height: CGFloat
    let score: CGFloat

    static func best(_ sizes: [CGSize], in area: CGSize, duet: Bool, rtl: Bool) -> Self {
        let width = max(1, area.width)
        let height = max(1, area.height)
        let largest = max(1, sizes.map(\.width).max() ?? 1)
        let compact = min(1, min(width / 330, height / 230))
        let gap: CGFloat = 4 + 4 * compact
        var best = Self(boxes: [], height: 0, score: -1)
        for step in 0...10 {
            let limit = largest * (1 + CGFloat(step) * 0.35)
            var frames: [CGRect] = []
            var first = 0
            var y: CGFloat = 0
            var orphan: CGFloat = 1
            var widthSum: CGFloat = 0
            var lineCount = 0
            while first < sizes.count {
                var last = first
                var w: CGFloat = 0
                var h: CGFloat = 0
                while last < sizes.count {
                    let next = sizes[last]
                    let candidate = w + (last == first ? 0 : gap) + next.width
                    if candidate > limit && last > first { break }
                    w = candidate
                    h = max(h, next.height)
                    last += 1
                }
                widthSum += w
                lineCount += 1
                // Center each visual line, including short final lines. Keep
                // the answering voice biased toward its trailing margin.
                let alignment: CGFloat = duet ? (rtl ? 0.14 : 0.86) : 0.5
                let edge = (limit - w) * alignment
                var x: CGFloat = 0
                for i in first..<last {
                    let size = sizes[i]
                    frames.append(CGRect(x: edge + (rtl ? w - x - size.width : x),
                                         y: y + (h - size.height) / 2, width: size.width, height: size.height))
                    x += size.width + gap
                }
                if last == sizes.count && first > 0 && w < limit * 0.25 { orphan = 0.85 }
                y += h + 6
                first = last
            }
            let scale = min(width / limit, height / max(1, y - 6))
            let coverage = widthSum / (limit * CGFloat(max(1, lineCount)))
            let score = scale * orphan * (0.82 + 0.18 * coverage)
            if score > best.score {
                let dx = (width - limit * scale) / 2
                let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: 0)
                best = Self(boxes: frames.map { $0.applying(transform) },
                            height: max(0, y - 6) * scale, score: score)
            }
        }
        return best
    }
}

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

    // Tokenizers may expose syllable boundaries inside contractions and initials.
    private static let latin = try? NSRegularExpression(
        pattern: #"(?:\p{Latin}\.){2,}|[\p{Latin}\p{M}\d]+(?:['’ʼ‐‑-][\p{Latin}\p{M}\d]+)*"#
    )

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
        let spans = latin?.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range) ?? []
        for span in spans where span.location > 0 {
            let preceding = ns.character(at: span.location - 1)
            if preceding == 32 || preceding == 9 { starts.append(span.location) }
        }
        // Resolve punctuation before snapping to legal provider boundaries:
        // a leading quote may share the node with its first syllable.
        starts = Array(Set(starts)).sorted()
        let opening = "“‘「『【（([«\""
        var spanIndex = 0
        starts = starts.compactMap { offset -> Int? in
            guard offset > 0, offset < ns.length else { return nil }
            while spanIndex < spans.count && NSMaxRange(spans[spanIndex]) <= offset { spanIndex += 1 }
            if spanIndex < spans.count, spans[spanIndex].location < offset { return nil }
            guard ns.rangeOfComposedCharacterSequence(at: offset).location == offset else { return nil }
            var split = offset
            while split > 0, opening.contains(ns.substring(with: NSRange(location: split - 1, length: 1))) {
                split -= 1
            }
            return split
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
    let overlapping: Set<Int>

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
        var prefix = [Double]()
        var overlap = Set<Int>()
        for (i, group) in ordered.enumerated() {
            if group.first < end || (i + 1 < ordered.count && ordered[i + 1].first < group.last) {
                overlap.insert(group.main)
            }
            end = max(end, group.last)
            prefix.append(end)
        }
        overlapping = overlap
        latestEnd = prefix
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

/// All dimensions below are measured before the final uniform fit. Row ends
/// are exclusive word indices, so the same breaks can serve several heights.
struct FullScreenPacking {
    let boxes: [CGRect]
    let height: CGFloat
    let score: CGFloat
    let ends: [Int]
    let scale: CGFloat

    static func best(_ sizes: [CGSize], in area: CGSize, duet: Bool, rtl: Bool,
                     baselines: [CGFloat] = [], costs: [CGFloat] = [], focus: Int? = nil,
                     maxScale: CGFloat = .greatestFiniteMagnitude, reserve: CGFloat = 0,
                     overlap: Bool = false, preferred: [Int] = [], visible: Int = 0,
                     compact: Bool = false) -> Self {
        let n = sizes.count
        let width = max(1, area.width)
        let height = max(1, area.height)
        let gap: CGFloat = compact ? 3 : 6
        let leading: CGFloat = compact ? 4 : 7
        let largest = max(1, sizes.map(\.width).max() ?? 1)
        let sum = sizes.reduce(CGFloat.zero) { $0 + $1.width + gap }
        let ink = sizes.reduce(CGFloat.zero) { $0 + $1.width * $1.height }
        let ideal = max(largest, (ink * width / height).squareRoot())
        let ascents = baselines.count == n ? baselines : sizes.map { $0.height / 2 }
        var best = Self(boxes: [], height: 0, score: -1, ends: [], scale: 1)
        guard n > 0 else { return best }

        // Find a least-cost path through legal word boundaries. Limit the
        // search even for a broken provider delivering a verse as one line.
        func breaks(at limit: CGFloat) -> [Int] {
            var path = Array(repeating: 0, count: n + 1)
            var loss = Array(repeating: CGFloat.infinity, count: n + 1)
            loss[0] = 0
            for end in 1...n {
                var w: CGFloat = 0
                for i in stride(from: end - 1, through: max(0, end - 32), by: -1) {
                    w += sizes[i].width + (i == end - 1 ? 0 : gap)
                    if w > limit && i < end - 1 { break }
                    let slack = max(0, 1 - w / limit)
                    let emphasis = focus == i && i == end - 1
                    var penalty = slack * slack * (emphasis ? 0.12 : 1) + 0.26
                    if i > 0 && costs.indices.contains(i - 1) {
                        penalty += costs[i - 1] * (emphasis ? 0.12 : 1)
                    }
                    if !emphasis && end == n && i > 0 && slack > 0.62 { penalty += 0.6 }
                    if loss[i] + penalty < loss[end] {
                        loss[end] = loss[i] + penalty
                        path[end] = i
                    }
                }
            }
            var ends: [Int] = []
            var index = n
            while index > 0 {
                ends.append(index)
                index = path[index]
            }
            return Array(ends.reversed())
        }

        func consider(_ ends: [Int]) {
            var frames: [CGRect] = []
            frames.reserveCapacity(n)
            var y: CGFloat = 0
            var start = 0
            var widest: CGFloat = 0
            var penalty: CGFloat = 0
            var widths: [CGFloat] = []
            for end in ends {
                var up: CGFloat = 0, down: CGFloat = 0, w: CGFloat = 0
                for i in start..<end {
                    up = max(up, ascents[i])
                    down = max(down, sizes[i].height - ascents[i])
                    w += sizes[i].width + (i == start ? 0 : gap)
                }
                widest = max(widest, w)
                widths.append(w)
                if start > 0 && costs.indices.contains(start - 1) {
                    penalty += costs[start - 1] * (focus == start && end == start + 1 ? 0.15 : 1)
                }
                var x: CGFloat = 0
                for i in start..<end {
                    let size = sizes[i]
                    let left = rtl ? w - x - size.width : x
                    frames.append(CGRect(x: left, y: y + up - ascents[i], width: size.width, height: size.height))
                    x += size.width + gap
                }
                y += up + down + leading
                start = end
            }
            y -= leading
            let horizontal = width / max(1, widest)
            let fit = min(maxScale, horizontal, height / max(1, y + reserve))
            var quality = fit
            if overlap {
                let shared = min(maxScale, horizontal, 0.47 * height / max(1, y + reserve))
                quality = fit * 0.64 + shared * 0.36
            }
            for (row, w) in widths.enumerated() {
                let first = row == 0 ? 0 : ends[row - 1]
                if first == focus && ends[row] == first + 1 { continue }
                let slack = 1 - w / max(1, widest)
                penalty += slack * slack * 0.32
                if row == widths.count - 1 && slack > 0.68 { penalty += 0.6 }
            }
            quality /= max(0.92, 1 + 0.38 * penalty / CGFloat(ends.count))
            if !preferred.isEmpty {
                if preferred == ends {
                    quality *= 1.28
                } else if preferred.prefix(while: { $0 < visible }).elementsEqual(ends.prefix(while: { $0 < visible })) {
                    quality *= 1.15
                } else {
                    quality *= 0.62
                }
            }
            guard quality > best.score else { return }
            start = 0
            let align: CGFloat = duet ? (rtl ? 0.14 : 0.86) : 0.5
            for (r, end) in ends.enumerated() {
                let dx = (width - widths[r] * fit) * align
                for i in start..<end {
                    frames[i] = frames[i].applying(CGAffineTransform(a: fit, b: 0, c: 0, d: fit, tx: dx, ty: 0))
                }
                start = end
            }
            best = Self(boxes: frames, height: y * fit, score: quality, ends: ends, scale: fit)
        }

        var tried = Set<[Int]>()
        if preferred.last == n {
            tried.insert(preferred)
            consider(preferred)
        }
        let multipliers: [CGFloat] = [0, 0.72, 0.90, 1.05, 1.25, 1.55, 2.1, 3.0]
        for multiplier in multipliers {
            let limit = max(largest, min(sum, ideal * multiplier))
            let ends = breaks(at: limit)
            if tried.insert(ends).inserted { consider(ends) }
            if ends.count == 1 { break }
        }
        if n <= 4 && tried.insert([n]).inserted { consider([n]) }
        return best
    }
}

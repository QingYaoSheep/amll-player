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
            // A provider node or mapped pronunciation must have exactly one owner.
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
        starts.append(ns.length)
        var result: [Self] = []
        for (lo, hi) in zip(starts, starts.dropFirst()) where hi > lo {
            let range = NSRange(location: lo, length: hi - lo)
            let value = ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            let indices = timed ? line.words.indices.filter {
                boundaries[$0] >= lo && boundaries[$0+1] <= hi &&
                !line.words[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } : []
            let begin = indices.first.map { line.words[$0].start } ?? line.start
            let end = indices.last.map { line.words[$0].end } ?? begin
            result.append(.init(text: value, range: range, nodes: indices,
                                start: begin, duration: max(0, end - begin)))
        }
        return result
    }

    static func reveal(time: Double, allowed: Double, start: Double, ordinal: Int, count: Int) -> Double {
        let first = max(allowed, start - 0.5)
        let delay = count > 1 ? 0.64 * Double(ordinal) / Double(count - 1) : 0
        let begin = first + max(0, start - first) * delay
        if time >= start { return 1 }
        guard time > begin else { return 0 }
        let t = (time - begin) / (start - begin)
        return 1 - pow(1 - t, 3)
    }
}

/// Pack measured typographic boxes in reading order. A single scale is used
/// for the whole stanza so separate words don't jump when another voice enters.
struct FullScreenPacking {
    let boxes: [CGRect]
    let height: CGFloat
    let score: CGFloat

    static func best(_ sizes: [CGSize], in area: CGSize, trailing: Bool, rtl: Bool) -> Self {
        let width = max(1, area.width)
        let height = max(1, area.height)
        let largest = max(1, sizes.map(\.width).max() ?? 1)
        var best = Self(boxes: [], height: 0, score: -1)
        for step in 0...10 {
            let limit = largest * (1 + CGFloat(step) * 0.35)
            var frames: [CGRect] = []
            var first = 0
            var y: CGFloat = 0
            var orphan: CGFloat = 1
            while first < sizes.count {
                var last = first
                var w: CGFloat = 0
                var h: CGFloat = 0
                while last < sizes.count {
                    let next = sizes[last]
                    let candidate = w + (last == first ? 0 : 8) + next.width
                    if candidate > limit && last > first { break }
                    w = candidate
                    h = max(h, next.height)
                    last += 1
                }
                let shift: CGFloat = [0.08, 0.78, 0.32, 0.94][frames.count % 4]
                let edge = (limit - w) * (trailing ? 1 - shift : shift)
                var x: CGFloat = 0
                for i in first..<last {
                    let size = sizes[i]
                    frames.append(CGRect(x: edge + (rtl ? w - x - size.width : x),
                                         y: y + (h - size.height) / 2, width: size.width, height: size.height))
                    x += size.width + 8
                }
                if last == sizes.count && first > 0 && w < limit * 0.25 { orphan = 0.85 }
                y += h + 6
                first = last
            }
            let scale = min(width / limit, height / max(1, y - 6))
            if scale * orphan > best.score {
                let dx = (width - limit * scale) / 2
                let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: 0)
                best = Self(boxes: frames.map { $0.applying(transform) },
                            height: max(0, y - 6) * scale, score: scale * orphan)
            }
        }
        return best
    }
}

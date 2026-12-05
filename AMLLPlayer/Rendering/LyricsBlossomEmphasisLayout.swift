import Foundation

/// Display-word ownership is separate from the timed atoms used by the mask.
/// Core Text can lay out a group on several rows, in which case its original
/// fragments still get their own base lift and timing.
enum LyricsBlossomEmphasisLayout {
    struct Unit {
        enum Kind: Equatable { case glyphs, dualASCII }

        var kind: Kind
        var text: String
        var start: Double
        var model: LyricsBlossomWordEmphasis
        var bounds: CGRect
        var range: NSRange
        var rtl: Bool
        var glyphs: [Glyph]

        struct Glyph {
            var range: NSRange
            var rect: CGRect
            var scalarIndex: Int
        }
    }

    private struct Fragment {
        var text: String
        var atoms: [Int]
        var first: Int
        var end: Int
        var word: LyricWord
        var sourceSpan: Double
    }

    static func units(in layout: AMLLCoreTextLayout, line: LyricLine) -> [Unit] {
        guard line.precision == .word else { return [] }
        let byAtom = Dictionary(grouping: layout.characterFragments, by: \.wordIndex)
        let wordBoxes = Dictionary(grouping: layout.fragments, by: \.wordIndex)
        let atoms = layout.sourceAtoms
        var fragments: [Fragment] = []
        var result: [Unit] = []

        func make(_ parts: [Fragment], kind: Unit.Kind) -> Unit? {
            guard let first = parts.first, let last = parts.last else { return nil }
            let text = parts.map(\.text).joined()
            let span = Double(Float(last.word.end) - Float(first.word.start))
            guard span.isFinite, span > 0 else { return nil }
            let model = LyricsBlossomWordEmphasis(text: text, span: span, glyphCount: text.unicodeScalars.count,
                sourceSpan: last.sourceSpan, sourceSpecial: line.isBackground)
            guard kind == .dualASCII ? model.longASCII : model.eligible else { return nil }
            let range = NSRange(location: first.first, length: last.end - first.first)
            let indexes = Set(parts.flatMap(\.atoms)).sorted()
            let boxes = indexes.flatMap { wordBoxes[$0] ?? [] }.filter {
                $0.rect.width > 0 && NSIntersectionRange(range, $0.range).length > 0
            }
            guard let anchor = boxes.first,
                  indexes.allSatisfy({ wordBoxes[$0]?.contains(where: { $0.rect.width > 0 }) == true }),
                  boxes.allSatisfy({ $0.rect.minY == anchor.rect.minY && $0.rtl == anchor.rtl }) else { return nil }
            let shaped = indexes.flatMap { byAtom[$0] ?? [] }.sorted { $0.range.location < $1.range.location }
            let visible = shaped.filter {
                $0.rect.width > 0 && $0.rect.height > 0 && NSIntersectionRange(range, $0.range) == $0.range
            }
            guard !visible.isEmpty else { return nil }
            let bounds = if boxes.allSatisfy({ NSIntersectionRange(range, $0.range) == $0.range }) {
                boxes.reduce(CGRect.null) { $0.union($1.rect) }
            } else {
                visible.reduce(CGRect.null) { $0.union($1.rect) }
            }
            let glyphs: [Unit.Glyph]
            if kind == .dualASCII {
                // One rectangle per pass preserves shaping and antialiasing across letters.
                glyphs = [.init(range: visible[0].range, rect: bounds, scalarIndex: 0)]
            } else {
                // Core Text supplies grapheme boxes. A combining scalar or
                // joiner can share a box, but still owns a position in the clock.
                var slots: [Int: Int] = [:]
                var offset = first.first
                for (index, scalar) in text.unicodeScalars.enumerated() {
                    slots[offset] = index
                    offset += scalar.value > 0xffff ? 2 : 1
                }
                glyphs = visible.compactMap { fragment in
                    guard let index = slots[fragment.range.location] else { return nil }
                    return .init(range: fragment.range, rect: fragment.rect, scalarIndex: index)
                }
                guard glyphs.count == visible.count, Set(glyphs.map(\.scalarIndex)).count == glyphs.count,
                      glyphs.allSatisfy({ NSMaxRange($0.range) <= last.end }) else { return nil }
            }
            return .init(kind: kind, text: text, start: first.word.start, model: model, bounds: bounds,
                         range: range, rtl: anchor.rtl, glyphs: glyphs)
        }

        func flush() {
            guard !fragments.isEmpty else { return }
            if let group = make(fragments, kind: .glyphs), !group.model.cjk {
                result.append(group)
            } else {
                for fragment in fragments {
                    if let unit = make([fragment], kind: .glyphs), unit.model.cjk {
                        result.append(unit)
                    } else if fragments.count == 2, let unit = make([fragment], kind: .dualASCII) {
                        result.append(unit)
                    }
                }
            }
            fragments.removeAll(keepingCapacity: true)
        }

        var offset = 0
        for (index, atom) in atoms.enumerated() {
            let word = atom.word
            let start = offset
            offset += word.text.utf16.count
            guard !word.text.isEmpty else { continue }
            let collapsed = word.text.replacingOccurrences(of: #"[\x09-\x0D\x20]+"#, with: " ", options: .regularExpression)
            if collapsed == " " {
                if let last = fragments.indices.last { fragments[last].text += " " }
                flush()
                continue
            }
            // Multiword annotation containers cannot be recut without changing their shaping.
            guard !collapsed.dropLast().contains(" "), word.start.isFinite, word.end.isFinite, word.end > word.start else {
                flush(); continue
            }
            let source = line.words.indices.contains(atom.sourceWordIndex) ? line.words[atom.sourceWordIndex] : word
            let sourceSpan = Double(Float(source.end) - Float(source.start))
            if let last = fragments.indices.last, let owner = fragments[last].atoms.last,
               atoms[owner].sourceWordIndex == atom.sourceWordIndex,
               LyricsBlossomWordEmphasis.containsNarrowCJK(source.text) {
                fragments[last].text += collapsed
                fragments[last].end = offset
                fragments[last].word.end = word.end
                fragments[last].atoms.append(index)
            } else if collapsed.contains("-"), collapsed == word.text {
                // The native splitter keeps each hyphen on its left fragment.
                // Sublayout pieces from the same timing record share its endpoints.
                var startOfPart = start
                var part = ""
                for character in collapsed {
                    part.append(character)
                    if character == "-" {
                        let end = startOfPart + part.utf16.count
                        fragments.append(.init(text: part, atoms: [index], first: startOfPart, end: end,
                                               word: word, sourceSpan: sourceSpan))
                        part = ""; startOfPart = end
                    }
                }
                if !part.isEmpty {
                    fragments.append(.init(text: part, atoms: [index], first: startOfPart, end: offset,
                                           word: word, sourceSpan: sourceSpan))
                }
            } else {
                fragments.append(.init(text: collapsed, atoms: [index], first: start, end: offset, word: word, sourceSpan: sourceSpan))
            }
            if collapsed.hasSuffix(" ") { flush() }
        }
        // TTML keeps the paragraph's literal tail. The normal text-aligner
        // trims it from the rendered words, so restore it just for eligibility.
        if let last = fragments.indices.last, let scalar = line.text.unicodeScalars.last,
           (0x09...0x0d).contains(scalar.value) || scalar.value == 0x20 {
            fragments[last].text += " "
        }
        flush()
        return result
    }
}

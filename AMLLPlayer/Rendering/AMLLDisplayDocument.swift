import Foundation

/// Display-only copy. Acquisition documents and real word timing remain unchanged in the cache.
/// Port of core/src/utils/optimize-lyric.ts and dom/index.ts grouping.
struct AMLLDisplayDocument: Sendable {
    struct Group: Sendable {
        var main: Int
        var background: Int?
        var backgroundFirst: Bool
    }

    let source: [LyricLine]
    let blossomGrouping: Bool
    let credits: LyricsCreditContent?
    let creditsGroupIndex: Int?
    let voices: [[Int]]
    let lines: [LyricLine]
    /// Source singing boundaries, before the display optimizer advances lines.
    let actualLineStarts: [Double]
    let actualLineEnds: [Double]
    /// Paragraph boundaries remain distinct from the first and last timed
    /// fragments, even when the display optimizer replaces the line bounds.
    let sourceLineStarts: [Double]
    let sourceLineEnds: [Double]
    let sourceBackgroundFlags: [Bool]
    let groups: [Group]
    let timings: [AMLLGroupTiming]
    let singingTimings: [AMLLGroupTiming]

    init(lines source: [LyricLine], blossom: Bool = false, credits: LyricsCreditContent? = nil) {
        self.source = source
        blossomGrouping = blossom
        self.credits = credits
        let sourceStarts = source.map { line in
            line.precision == .word ? (line.words.first?.start ?? line.start) : line.start
        }
        let sourceEnds = source.map { line in
            line.precision == .word ? (line.words.last?.end ?? line.end) : line.end
        }
        var actualStarts = sourceStarts
        var actualEnds = sourceEnds
        var rawStarts = source.map(\.start)
        var rawEnds = source.map(\.end)
        var backgroundFlags = source.map(\.isBackground)
        var lines = source
        for index in lines.indices {
            // Keep the display copy lossless. TTML's `xml:space="preserve"`
            // and QRC/TTML timed whitespace are part of the glyph and mask
            // cursor geometry; collapsing them here makes the Core Text
            // layout shorter than the timing stream and drops the final word.
            // Pretty-printing whitespace has already been removed by the
            // provider parser, so the renderer must never normalize it again.
            if lines[index].precision == .word, let first = lines[index].words.first, let last = lines[index].words.last {
                lines[index].start = first.start
                lines[index].end = last.end
                lines[index].text = lines[index].words.map(\.text).joined()
            }
        }
        // The source makes threshold decisions in milliseconds. Performing the
        // same subtraction in seconds makes e.g. 2.1 - 2 exceed 0.1 and changes
        // overlap classification, hence also the following visual start time.
        var starts = lines.map { $0.start * 1000 }
        var ends = lines.map { $0.end * 1000 }
        var backgroundCount = 0
        for index in lines.indices {
            if lines[index].isBackground {
                backgroundCount += 1
                if backgroundCount > 1 {
                    lines[index].isBackground = false
                }
            } else {
                backgroundCount = 0
            }
        }
        for index in lines.indices.reversed() where !lines[index].isBackground {
            guard index + 1 < lines.count, lines[index + 1].isBackground else { continue }
            let words = (lines[index].words + lines[index + 1].words).filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !words.isEmpty {
                let start = min(words.map { $0.start * 1000 }.min() ?? .infinity, starts[index], starts[index + 1])
                let end = max(words.map { $0.end * 1000 }.max() ?? 0, ends[index], ends[index + 1])
                starts[index] = start; starts[index + 1] = start
                ends[index] = end; ends[index + 1] = end
            }
        }
        for index in lines.indices where !lines[index].isBackground {
            guard let next = lines.indices.dropFirst(index + 1).first(where: { !lines[$0].isBackground }) else { continue }
            let overlap = ends[index] - starts[next]
            if overlap > 0, !(overlap > 100 && overlap > (ends[next] - starts[next]) * 0.1) {
                ends[index] = starts[next]
                if index + 1 < lines.count, lines[index + 1].isBackground {
                    ends[index + 1] = starts[next]
                }
            }
        }
        var previousStart = 0.0, previousEnd = 0.0, groupStart = 0.0, groupEnd = 0.0
        var hasPrevious = false
        for index in lines.indices where !lines[index].isBackground {
            let start = starts[index], end = ends[index]
            let gap = start >= previousEnd
            let advance = hasPrevious && !gap ? 400.0 : 600.0
            let boundary = hasPrevious ? (gap ? groupEnd : previousStart + (previousEnd - previousStart) * 0.3) : 0
            starts[index] = min(start, max(boundary, start - advance))
            if index + 1 < lines.count, lines[index + 1].isBackground {
                starts[index + 1] = starts[index]
            }
            if hasPrevious, start < groupEnd, end > groupStart {
                groupStart = min(groupStart, start); groupEnd = max(groupEnd, end)
            } else {
                groupStart = start; groupEnd = end
            }
            previousStart = start; previousEnd = end; hasPrevious = true
        }
        for index in lines.indices {
            lines[index].start = starts[index] / 1000
            lines[index].end = ends[index] / 1000
        }
        var groups: [Group] = []
        for index in lines.indices {
            if !lines[index].isBackground || groups.isEmpty {
                groups.append(.init(main: index, backgroundFirst: false))
            } else {
                let last = groups.count - 1
                let main = groups[last].main
                groups[last].background = index
                groups[last].backgroundFirst = (lines[index].words.first?.start ?? lines[index].start)
                    < (lines[main].words.first?.start ?? lines[main].start)
                lines[index].isDuet = lines[main].isDuet
            }
        }
        var children = groups.map { $0.background.map { [$0] } ?? [] }
        if blossom, backgroundFlags.contains(true), backgroundFlags.contains(false) {
            // Keep source indices stable even when the time sort interleaves different paragraphs.
            groups = []
            children = []
            var owners: [Int: Int] = [:]
            for (index, line) in source.enumerated() where !line.isBackground {
                if let paragraph = line.ttmlParagraph { owners[paragraph] = groups.count }
                groups.append(.init(main: index, backgroundFirst: false))
                children.append([])
            }
            var previous: Int?
            var next = 0
            for (index, line) in source.enumerated() {
                guard line.isBackground else {
                    previous = next
                    next += 1
                    continue
                }
                // The child clock starts at the actual first syllable. Keep its
                // glyph offsets on that same origin, even after legacy pairing.
                lines[index].start = sourceStarts[index]
                lines[index].end = sourceEnds[index]
                lines[index].isBackground = true
                let parent = line.ttmlParagraph == nil ? previous : line.ttmlParagraph.flatMap { owners[$0] }
                guard let parent else { continue }
                lines[index].isDuet = lines[groups[parent].main].isDuet
                children[parent].append(index)
            }
            for i in groups.indices {
                children[i].sort { (source[$0].ttmlVoice ?? $0) < (source[$1].ttmlVoice ?? $1) }
                if let first = children[i].first {
                    groups[i].background = first
                    groups[i].backgroundFirst = sourceStarts[first] < sourceStarts[groups[i].main]
                }
            }
        }
        var computedSingingTimings = groups.enumerated().map { index, group -> AMLLGroupTiming in
            if blossom {
                let keys = children[index] + [group.main]
                return AMLLGroupTiming(startTime: (keys.map { sourceStarts[$0] }.min() ?? 0) * 1000,
                                       endTime: (keys.map { sourceEnds[$0] }.max() ?? 0) * 1000)
            }
            let start = group.background.map { min(sourceStarts[group.main], sourceStarts[$0]) } ?? sourceStarts[group.main]
            let end = group.background.map { max(sourceEnds[group.main], sourceEnds[$0]) } ?? sourceEnds[group.main]
            return .init(startTime: start * 1000, endTime: end * 1000)
        }
        // A background from a different paragraph can be adjacent after
        // time sorting. Never let that accidental neighbour create a gap.
        var computedTimings: [AMLLGroupTiming]
        if blossom && backgroundFlags.contains(true) {
            computedTimings = computedSingingTimings
        } else {
            computedTimings = groups.map { .init(startTime: starts[$0.main], endTime: ends[$0.main]) }
        }
        var appendedCreditsIndex: Int?
        if let credits, !credits.names.isEmpty, !source.isEmpty {
            let label = credits.kind == .songwriters
                ? String(localized: "render.creditLabel.songwriters")
                : String(localized: "render.creditLabel.lyricAuthor")
            let isChinese = Locale.current.language.languageCode?.identifier == "zh"
            let separator = isChinese ? "：" : ": "
            let creditText = label + separator + credits.names.joined(separator: ", ")
            let sentinelStart = max(0, sourceEnds.filter(\.isFinite).max() ?? 0) + 86_400
            let sentinelEnd = sentinelStart + 1
            let creditLineIndex = lines.count
            lines.append(LyricLine(id: "__amll_credits__", text: creditText, start: sentinelStart,
                                   end: sentinelEnd, words: [], precision: .line, isCredits: true))
            actualStarts.append(sentinelStart)
            actualEnds.append(sentinelEnd)
            rawStarts.append(sentinelStart)
            rawEnds.append(sentinelEnd)
            backgroundFlags.append(false)
            groups.append(.init(main: creditLineIndex, background: nil, backgroundFirst: false))
            children.append([])
            let sentinelTiming = AMLLGroupTiming(startTime: sentinelStart * 1000, endTime: sentinelEnd * 1000)
            computedTimings.append(sentinelTiming)
            computedSingingTimings.append(sentinelTiming)
            appendedCreditsIndex = groups.count - 1
        }
        actualLineStarts = actualStarts
        actualLineEnds = actualEnds
        sourceLineStarts = rawStarts
        sourceLineEnds = rawEnds
        sourceBackgroundFlags = backgroundFlags
        creditsGroupIndex = appendedCreditsIndex
        voices = children
        self.lines = lines
        self.groups = groups
        singingTimings = computedSingingTimings
        timings = computedTimings
    }
}

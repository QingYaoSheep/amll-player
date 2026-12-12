import Foundation

/// Both selector clocks use the same paragraph order. Interludes never become gap predecessors.
struct BlossomDocumentIndex {
    struct Entry {
        let end: Double
        let ordinaryGap: Double
        let associatedGap: Double
    }
    let ordinary: [LyricsBlossomSelectionSchedule.Record]
    let associated: [LyricsBlossomSelectionSchedule.Record]
    let metadata: [Int: Entry]
    let scaleRows: LyricsBlossomLineSchedule

    init(_ document: AMLLDisplayDocument) {
        var ordinary: [LyricsBlossomSelectionSchedule.Record] = []
        var associated: [LyricsBlossomSelectionSchedule.Record] = []
        var metadata: [Int: Entry] = [:]
        var prior: Double?
        var previousEnd = 0.0
        let ordered = document.groups.indices.sorted {
            let a = document.groups[$0].main
            let b = document.groups[$1].main
            return (document.lines[a].ttmlParagraph ?? a) < (document.lines[b].ttmlParagraph ?? b)
        }
        for index in ordered {
            let main = document.groups[index].main
            guard !document.sourceBackgroundFlags[main] else { continue }
            let start = Double(Float(min(document.sourceLineStarts[main], document.actualLineStarts[main]))), end = Double(Float(document.sourceLineEnds[main]))
            guard start.isFinite, end.isFinite else { continue }
            if Float(start) - Float(previousEnd) > 7 {
                let marker = LyricsBlossomSelectionSchedule.Record(index: document.groups.count + index,
                    start: Double(Float(previousEnd + 0.5)), end: start, lastWordEnd: start, interlude: true)
                ordinary.append(marker)
                associated.append(marker)
            }
            var effectiveStart = start
            do {
                for background in document.voices[index] {
                    let line = document.lines[background]
                    let firstTimed = line.precision == .word ? line.words.lazy.map(\.start).filter(\.isFinite).min() : nil
                    let paragraphStart = document.sourceLineStarts[background]
                    effectiveStart = min(effectiveStart, paragraphStart.isFinite ? paragraphStart : start, firstTimed ?? start)
                }
            }
            var record = LyricsBlossomSelectionSchedule.Record(index: index, start: start,
                end: end, lastWordEnd: Double(Float(document.lines[main].words.last?.end ?? end)), sourceStart: start)
            ordinary.append(record)
            record.start = Double(Float(effectiveStart))
            associated.append(record)
            metadata[index] = Entry(end: end,
                ordinaryGap: prior.map { Double(Float(start - $0)) } ?? 0,
                associatedGap: prior.map { Double(Float(record.start - $0)) } ?? 0)
            prior = end
            if !document.lines[main].words.isEmpty || !document.lines[main].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                previousEnd = end
            }
        }
        self.ordinary = ordinary
        self.associated = associated
        self.metadata = metadata
        scaleRows = LyricsBlossomLineSchedule(rows: document.groups.map {
            .init(time18: document.sourceLineEnds[$0.main], flag1B2: document.sourceBackgroundFlags[$0.main])
        })
    }
}

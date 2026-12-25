import UIKit

/// Presentation only. All timing decisions and word cursor advancement still
/// belong to the native canvas and its single frame engine.
@MainActor
final class FullScreenLyricsStage: UIView {
    private final class Stanza {
        var pieces: [Piece] = []
        var boxes: [CGRect] = []
        var height: CGFloat = 0
        var exit: Double?
        var allowed: Double
        let start: Double
        let end: Double
        let timed: Bool
        let background: Bool

        init(allowed: Double, start: Double, end: Double, timed: Bool, background: Bool) {
            self.allowed = allowed
            self.start = start
            self.end = end
            self.timed = timed
            self.background = background
        }
    }

    @MainActor private final class Piece {
        let surface: UIView
        let native: AMLLNativeRow?
        let key: String
        let kind: LyricsAuxiliaryKind?
        let ordinal: Int
        let line: LyricLine
        let size: CGSize
        var arrival: Double = 0
        var current: CGRect?
        var departureAlpha: CGFloat = 0

        init(line: LyricLine, key: String, ordinal: Int, kind: LyricsAuxiliaryKind?,
             font: UIFont, configuration: LyricsRenderConfiguration, scale: CGFloat, limit: CGFloat) {
            self.key = key
            self.line = line
            self.ordinal = ordinal
            self.kind = kind
            let measured = (line.text as NSString).size(withAttributes: [.font: font]).width
            let width = min(limit, ceil(measured + font.pointSize * 0.35))
            if kind == .translation || (kind == .romanization && line.precision == .line) {
                let label = UILabel()
                label.text = line.text
                label.textColor = .white
                label.font = font
                label.textAlignment = .center
                label.numberOfLines = 0
                let target = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                size = CGSize(width: width, height: ceil(target.height))
                label.bounds.size = size
                surface = label
                native = nil
            } else {
                let layout = AMLLCoreTextLayout(line: line, width: width, font: font, configuration: configuration,
                                                preservesWordTiming: true, centered: true)
                let view = AMLLNativeRow(line: line, layout: layout, scale: scale, isRomanization: kind == .romanization)
                size = layout.size
                // NativeRow updates its own alpha during SDR/HDR compositing.
                // Keep word arrival and whole-stanza departure on a parent layer.
                let container = UIView(frame: CGRect(origin: .zero, size: layout.size))
                container.addSubview(view)
                surface = container
                native = view
            }
            surface.isUserInteractionEnabled = false
            surface.alpha = 0
            surface.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        }
    }

    private var stanzas: [Int: Stanza] = [:]
    private var order: [Int] = []
    private var viewport = CGRect.zero
    private var lastFrame: Double?
    private var wordCache: [Int: [FullScreenWord]] = [:]
    private var content: LyricsRenderConfiguration = .amllDefault
    private var document: AMLLDisplayDocument?
    private var cues: [Int: RomanizationTTMLTrack.Cue] = [:]
    private var rasterScale: CGFloat = 2
    private var pointSize: CGFloat = 48
    private var bodyCount: [Int: Int] = [:]
    private var preparedIndex: Int?
    private(set) var needsRefresh = false
    private(set) var hasLyrics = false
    var resourceBytes: Int {
        stanzas.values.reduce(0) { sum, stanza in
            sum + stanza.pieces.reduce(0) { $0 + ($1.native?.estimatedBytes ?? 0) }
        }
    }

    private func remove(_ index: Int, engine: AMLLFrameEngine) {
        guard let stanza = stanzas.removeValue(forKey: index) else { return }
        for piece in stanza.pieces {
            piece.surface.removeFromSuperview()
            engine.runStore.discardRun(piece.key)
            engine.nativeMaskStore.discardRun(piece.key)
        }
        bodyCount[index] = nil
    }

    func clear(_ engine: AMLLFrameEngine?) {
        if let engine {
            for index in Array(stanzas.keys) { remove(index, engine: engine) }
        } else {
            subviews.forEach { $0.removeFromSuperview() }
            stanzas.removeAll()
        }
        order = []
        bodyCount = [:]
        preparedIndex = nil
        lastFrame = nil
        hasLyrics = false
    }

    func configure(document: AMLLDisplayDocument, cues: [Int: RomanizationTTMLTrack.Cue],
                   configuration: LyricsRenderConfiguration, size: CGFloat, scale: CGFloat,
                   engine: AMLLFrameEngine?, newDocument: Bool) {
        clear(engine)
        if newDocument { wordCache.removeAll() }
        self.document = document
        self.cues = cues
        content = configuration
        content.translation = false
        content.romanization = false
        content.paragraphSpacing = 0
        pointSize = min(96, max(46, size * 1.55))
        rasterScale = scale
    }

    private func words(_ index: Int, line: LyricLine) -> [FullScreenWord] {
        if let cached = wordCache[index] { return cached }
        let result = FullScreenWord.segment(line, tokens: cues[index]?.tokens ?? [])
        wordCache[index] = result
        return result
    }

    /// Consume the parsed TTML segments in source order. Korean tokens may
    /// cover several timed syllables. Keep an unmatched cue intact.
    private func pronunciations(_ units: [FullScreenWord], line: LyricLine, cue: RomanizationTTMLTrack.Cue?) -> [[LyricWord]]? {
        if let cue {
            guard !cue.tokens.isEmpty else { return nil }
            let sounded = cue.line.words.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            var cursor = 0
            var result = Array(repeating: [LyricWord](), count: units.count)
            for token in cue.tokens {
                guard let unit = units.firstIndex(where: { NSLocationInRange(token.utf16Start, $0.range) }) else { return nil }
                let target = token.romanized.filter { !$0.isWhitespace }
                var matched = ""
                while matched.count < target.count && cursor < sounded.count {
                    let word = sounded[cursor]
                    matched += word.text.filter { !$0.isWhitespace }
                    result[unit].append(word)
                    cursor += 1
                }
                if matched != target { return nil }
            }
            return cursor == sounded.count && cursor > 0 ? result : nil
        }
        let result = units.map { unit in
            unit.nodes.compactMap { index -> LyricWord? in
                let word = line.words[index]
                guard let roman = word.romanWord, !roman.isEmpty else { return nil }
                return LyricWord(text: roman, start: word.romanStart ?? word.start, end: word.romanEnd ?? word.end)
            }
        }
        return result.contains { !$0.isEmpty } ? result : nil
    }

    private func makeStanza(index: Int, allowed: Double, document: AMLLDisplayDocument,
                            settings: LyricsRenderConfiguration) -> Stanza {
        let line = document.lines[index]
        let units = words(index, line: line)
        let timed = line.precision == .word && !line.words.isEmpty
        let stanza = Stanza(allowed: allowed, start: document.actualLineStarts[index],
                            end: document.actualLineEnds[index], timed: timed, background: line.isBackground)
        let cue = cues[index]
        let mapped = settings.romanization ? pronunciations(units, line: line, cue: cue) : nil
        let base = pointSize * (line.isBackground ? 0.58 : 1)
        let auxiliary = max(12, base * CGFloat(settings.auxiliaryScale ?? LyricsRenderConfiguration.fixedAuxiliaryScale))
        let limit = max(140, viewport.width * 0.91)
        let weight: UIFont.Weight = settings.bold ? .bold : .regular
        func add(_ fragment: LyricLine, _ position: Int, _ kind: LyricsAuxiliaryKind?, _ size: CGFloat) {
            let key = "full:\(index):\(stanza.pieces.count)"
            let font = AMLLLyricsFont.make(pointSize: size, weight: kind == nil ? weight : .medium)
            let piece = Piece(line: fragment, key: key, ordinal: position, kind: kind, font: font,
                              configuration: content, scale: rasterScale, limit: limit)
            stanza.pieces.append(piece)
        }
        let emphasis = units.indices.max { units[$0].duration < units[$1].duration }
        bodyCount[index] = units.count
        for (ordinal, unit) in units.enumerated() {
            var fragment = line
            fragment.text = unit.text
            fragment.words = unit.nodes.map { line.words[$0] }
            if !fragment.words.isEmpty {
                fragment.words[0].text = String(fragment.words[0].text.drop(while: { $0.isWhitespace }))
                let last = fragment.words.count - 1
                while fragment.words[last].text.last?.isWhitespace == true { fragment.words[last].text.removeLast() }
                fragment.text = fragment.words.map(\.text).joined()
            }
            fragment.translation = ""
            fragment.romanization = ""
            fragment.generatedRomanization = nil
            if !timed { fragment.precision = .line }
            let accent = (ordinal == emphasis && timed && unit.duration >= 0.5) || ordinal == units.count - 1
            add(fragment, ordinal, nil, base * (accent ? 1.19 : (ordinal.isMultiple(of: 2) ? 1 : 0.91)))
            stanza.pieces.last?.arrival = timed ? unit.start : stanza.start
            if let parts = mapped?[ordinal], let first = parts.first, let last = parts.last {
                let text = parts.map(\.text).joined(separator: " ")
                var syllables = parts
                for i in syllables.indices where i > 0 { syllables[i].text = " " + syllables[i].text }
                let roman = LyricLine(id: line.id, text: text, start: first.start, end: last.end,
                                      words: syllables, precision: .word)
                add(roman, ordinal, .romanization, auxiliary)
                stanza.pieces.last?.arrival = unit.start
            }
        }
        if settings.romanization, mapped == nil {
            let roman = cue?.line ?? LyricLine(id: line.id, text: line.romanization, start: line.start, end: line.end)
            if !roman.text.isEmpty { add(roman, -1, .romanization, auxiliary) }
        }
        if settings.translation && !line.translation.isEmpty {
            add(LyricLine(id: line.id, text: line.translation, start: line.start, end: line.end), -1, .translation, auxiliary)
        }
        return stanza
    }


    private func arrange(_ stanza: Stanza, line: LyricLine, height: CGFloat) {
        var sizes: [CGSize] = []
        var reserve: CGFloat = 0
        for piece in stanza.pieces {
            if piece.ordinal < 0 {
                reserve += piece.size.height + 5
            } else if piece.kind == nil {
                sizes.append(piece.size)
            } else {
                let i = piece.ordinal
                sizes[i].width = max(sizes[i].width, piece.size.width)
                sizes[i].height += piece.size.height
            }
        }
        let layout = FullScreenPacking.best(sizes, in: CGSize(width: viewport.width, height: max(32, height - reserve)),
                                            trailing: line.isDuet || line.isRTL, rtl: line.isRTL)
        stanza.height = layout.height
        stanza.boxes = []
        for piece in stanza.pieces {
            if piece.ordinal < 0 {
                let y = stanza.height + 5
                stanza.boxes.append(CGRect(x: (viewport.width - piece.size.width) / 2, y: y,
                                            width: piece.size.width, height: piece.size.height))
                stanza.height = y + piece.size.height
            } else {
                let slot = layout.boxes[piece.ordinal]
                let scale = slot.width / max(1, sizes[piece.ordinal].width)
                let width = piece.size.width * scale
                let h = piece.size.height * scale
                let y = piece.kind == nil ? slot.minY : slot.maxY - h
                stanza.boxes.append(CGRect(x: slot.midX - width / 2, y: y, width: width, height: h))
            }
        }
    }

    private func updateTargets(_ next: [Int], area: CGRect, document: AMLLDisplayDocument) {
        guard next != order || viewport != area else { return }
        order = next
        viewport = area
        let lines = next.compactMap { stanzas[$0] }
        let foreground = max(1, lines.filter { !$0.background }.count)
        let weight = CGFloat(foreground) + CGFloat(lines.filter(\.background).count) * 0.44
        let available = max(1, area.height / weight)
        var total: CGFloat = 0
        for index in next {
            guard let stanza = stanzas[index] else { continue }
            arrange(stanza, line: document.lines[index], height: available * (stanza.background ? 0.44 : 1))
            if stanza.background {
                let factor = min(0.66, available * 0.44 / max(1, stanza.height))
                for i in stanza.boxes.indices {
                    let rect = stanza.boxes[i]
                    let dx = (area.width - rect.width * factor) / 2
                    stanza.boxes[i] = CGRect(x: dx + (rect.midX - area.width / 2) * factor,
                                             y: rect.minY * factor, width: rect.width * factor, height: rect.height * factor)
                }
                stanza.height *= factor
            }
            total += stanza.height + 10
        }
        total = max(1, total - 10)
        let scale = min(1, area.height / total)
        var y = area.midY - total * scale / 2
        for stanza in lines {
            for i in stanza.boxes.indices {
                let rect = stanza.boxes[i]
                let x = area.midX + (rect.minX - area.width / 2) * scale
                let bottomTranslation = lines.count == 1 && stanza.pieces[i].kind == .translation
                let top = bottomTranslation ? area.maxY - rect.height * scale : y + rect.minY * scale
                stanza.boxes[i] = CGRect(x: x, y: top, width: rect.width * scale, height: rect.height * scale)
            }
            y += (stanza.height + 10) * scale
        }
    }

    func render(state: AMLLFrameState, engine: AMLLFrameEngine, area: CGRect,
                configuration: LyricsRenderConfiguration, auxiliary: LyricsAuxiliaryFade,
                hdr: LyricsHDRFrameState, renderer: LyricsHDRRenderer?, language: String,
                time: Double, reset: Bool, reduceMotion: Bool) {
        guard let document, area.width > 0, area.height > 0 else { return }
        if reset { clear(engine) }
        let now = state.animationTime
        let elapsed = now - (lastFrame ?? now)
        let first = lastFrame == nil
        lastFrame = now
        needsRefresh = false
        if viewport.isEmpty { viewport = area }
        let settings = auxiliary.layoutConfiguration(configuration)
        var next: [Int] = []
        var rows: [Int: AMLLFrameState.Row] = [:]
        var candidate: Int?
        for row in state.rows {
            let i = row.lineIndex
            let group = row.groupIndex
            guard document.groups.indices.contains(group), document.source.indices.contains(i) else { continue }
            if document.groups[group].main != i {
                rows[i] = row
                continue
            }
            let start = document.actualLineStarts[i]
            let end = document.actualLineEnds[i]
            let voices = document.voices[group]
            let selected = engine.retainsFocus(group)
            let overlaps = row.active && row.retirement == nil
            let voiceActive = voices.contains { time >= document.actualLineStarts[$0] && time < document.actualLineEnds[$0] }
            if start > time + 0.5 && start < time + 2 && candidate == nil { candidate = i }
            guard selected || overlaps || voiceActive else { continue }
            let preparing = selected && time >= start - 0.5 && time < start
            let singing = time >= start && time < end && (selected || overlaps)
            guard preparing || singing || voiceActive else { continue }
            rows[i] = row
            next += voices.filter { document.actualLineStarts[$0] < start }
            next.append(i)
            next += voices.filter { document.actualLineStarts[$0] >= start }
        }
        // Preserve genuine overlaps. An advanced selection that does not
        // overlap in media time replaces the outgoing phrase in the same slot.
        if next.count > 1, let entering = next.last(where: {
            !document.lines[$0].isBackground && document.actualLineStarts[$0] > time
        }) {
            let threshold = document.actualLineStarts[entering]
            next.removeAll { index in
                guard let group = rows[index]?.groupIndex else { return false }
                let main = document.groups[group].main
                return main != entering && document.actualLineEnds[main] <= threshold
                    && document.voices[group].allSatisfy { document.actualLineEnds[$0] <= threshold }
            }
        }
        if let prepared = preparedIndex, !next.contains(prepared),
           (document.actualLineStarts[prepared] < time || document.actualLineStarts[prepared] > time + 2) {
            remove(prepared, engine: engine)
            preparedIndex = nil
        }
        for index in next {
            guard rows[index] != nil else { continue }
            if stanzas[index] == nil || preparedIndex == index {
                let start = document.actualLineStarts[index]
                let entry = first || time >= start ? start - 0.5 : time
                if preparedIndex == index {
                    stanzas[index]?.allowed = entry
                    preparedIndex = nil
                } else {
                    stanzas[index] = makeStanza(index: index, allowed: entry,
                                                 document: document, settings: settings)
                }
                stanzas[index]?.pieces.forEach { addSubview($0.surface) }
                order.removeAll()
            }
            stanzas[index]?.exit = nil
        }
        if let candidate, preparedIndex == nil, stanzas[candidate] == nil,
           !first, !state.browsing, next == order, resourceBytes < 24 * 1024 * 1024 {
            preparedIndex = candidate
            stanzas[candidate] = makeStanza(index: candidate, allowed: time,
                                             document: document, settings: settings)
        }
        updateTargets(next, area: area, document: document)
        hasLyrics = !next.isEmpty
        let rate: CGFloat = reduceMotion || first ? 1 : CGFloat(1 - exp(-max(0, elapsed) * 21))
        for index in Array(stanzas.keys) where index != preparedIndex {
            guard let stanza = stanzas[index] else { continue }
            if !next.contains(index) {
                let exit = stanza.exit ?? now
                stanza.exit = exit
                let fade = max(0, 1 - (now - exit) / 0.24)
                if fade <= 0 {
                    remove(index, engine: engine)
                } else {
                    needsRefresh = true
                    for piece in stanza.pieces { piece.surface.alpha = piece.departureAlpha * CGFloat(fade * fade) }
                }
                continue
            }
            guard var row = rows[index] else { continue }
            row.blur = 0
            row.opacity = 1
            row.hidden = false
            if !stanza.timed {
                row.brightAlpha = 1
                row.darkAlpha = 1
                row.blossomInk = nil
            }
            let count = stanza.timed ? 1 : (bodyCount[index] ?? 1)
            let firstWord = stanza.pieces.first?.arrival ?? stanza.start
            var previous: Piece?
            for (n, piece) in stanza.pieces.enumerated() {
                let destination = stanza.boxes[n]
                let current = piece.current ?? destination
                let difference = max(abs(current.midX - destination.midX), abs(current.midY - destination.midY),
                                     abs(current.width - destination.width), abs(current.height - destination.height))
                var rect = destination
                if difference > 0.1 && rate < 1 {
                    rect = CGRect(x: current.minX + (destination.minX - current.minX) * rate,
                                  y: current.minY + (destination.minY - current.minY) * rate,
                                  width: current.width + (destination.width - current.width) * rate,
                                  height: current.height + (destination.height - current.height) * rate)
                    needsRefresh = true
                }
                piece.current = rect
                let reveal = FullScreenWord.reveal(time: time, allowed: stanza.allowed,
                    start: piece.ordinal < 0 ? firstWord : piece.arrival, ordinal: max(0, piece.ordinal), count: count)
                let alpha = piece.kind.map { auxiliary.value($0) } ?? 1
                let opacity = CGFloat(reveal * alpha) * (stanza.background ? 0.81 : 1)
                piece.surface.alpha = opacity
                piece.departureAlpha = opacity
                if piece.kind == nil {
                    if let previous, reveal > 0, reveal < 1, !reduceMotion {
                        previous.surface.center.y -= CGFloat(sin(.pi * reveal)) * 1.8
                    }
                    previous = piece
                }
                let dy = reduceMotion ? 0 : min(18, rect.height * 0.24) * CGFloat(1 - reveal)
                let auxiliaryOffset = piece.kind.map { CGFloat(auxiliary.geometry($0).position - 1) * min(16, rect.height) } ?? 0
                piece.surface.center = CGPoint(x: rect.midX, y: rect.midY + dy + (reduceMotion ? 0 : auxiliaryOffset))
                let size = rect.width / max(1, piece.size.width)
                piece.surface.transform = CGAffineTransform(scaleX: size, y: size)
                guard let native = piece.native, opacity > 0 else { continue }
                var visual = row
                var gain = hdr.brightness(for: row)
                let pronunciation = piece.kind == .romanization
                if pronunciation {
                    visual.wordClock.enable(at: time - piece.line.start)
                    visual.blossomWordExit = nil
                    visual.active = time >= piece.line.start && time < piece.line.end
                    visual.fillComplete = time >= piece.line.end
                    gain = visual.active ? hdr.outputBrightness : 1
                }
                native.updateVisuals(renderer: gain > 1 ? renderer : nil, gain: gain,
                    row: visual, configuration: configuration, motionEnabled: !reduceMotion && configuration.emphasizeWords,
                    lyricTime: time, runStore: engine.runStore, nativeMaskStore: engine.nativeMaskStore,
                    documentLanguage: language, runKey: piece.key,
                    runRole: pronunciation ? .pronunciation(bodyEnd: stanza.end) : .body)
                if native.needsHDRRetry { needsRefresh = true }
            }
        }
    }
}

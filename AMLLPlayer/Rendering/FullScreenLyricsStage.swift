import UIKit

/// Presentation only. All timing decisions and word cursor advancement still
/// belong to the native canvas and its single frame engine.
@MainActor
final class FullScreenLyricsStage: UIView {
    private final class Stanza {
        var pieces: [Piece] = []
        var boxes: [CGRect] = []
        var height: CGFloat = 0
        var inkArea: CGFloat = 0
        var fittedSize: CGSize?
        var localBoxes: [CGRect] = []
        var localHeight: CGFloat = 0
        var exit: Double?
        let start: Double
        let end: Double
        let timed: Bool
        let background: Bool

        init(start: Double, end: Double, timed: Bool, background: Bool) {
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
        var revealDuration: Double = 0
        var origin: CGRect?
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
    private var reflow = FullScreenReflow()
    private var wordCache: [Int: [FullScreenWord]] = [:]
    private var content: LyricsRenderConfiguration = .amllDefault
    private var document: AMLLDisplayDocument?
    private var voices: FullScreenVoices?
    private var cues: [Int: RomanizationTTMLTrack.Cue] = [:]
    private var rasterScale: CGFloat = 2
    private var pointSize: CGFloat = 48
    private var bodyCount: [Int: Int] = [:]
    private var preparedIndex: Int?
    private var rowOffsets: [Int: Int] = [:]
    private var skipPrewarm = false
    private(set) var needsRefresh = false
    private(set) var hasLyrics = false
    private var wasScrubbing = false

    #if DEBUG
    struct Snapshot {
        let index: Int
        let ordinal: Int
        let kind: LyricsAuxiliaryKind?
        let frame: CGRect
        let alpha: CGFloat
        let text: String
        let words: [LyricWord]
    }

    var snapshot: [Snapshot] {
        order.flatMap { index -> [Snapshot] in
            guard let stanza = stanzas[index] else { return [] }
            return stanza.pieces.map { piece in
                Snapshot(index: index, ordinal: piece.ordinal, kind: piece.kind,
                         frame: piece.surface.frame, alpha: piece.surface.alpha,
                         text: piece.line.text, words: piece.line.words)
            }
        }
    }
    private(set) var segmentationCount = 0
    private(set) var packingCount = 0
    #endif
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

    func releaseOffscreenResources(_ engine: AMLLFrameEngine?) {
        if let engine, let index = preparedIndex {
            remove(index, engine: engine)
            preparedIndex = nil
        }
        wordCache = wordCache.filter { stanzas[$0.key] != nil }
        skipPrewarm = true
    }

    func invalidateVisuals() {
        for stanza in stanzas.values {
            for piece in stanza.pieces { piece.native?.invalidateVisualCache() }
        }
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
        needsRefresh = false
        wasScrubbing = false
    }

    func configure(document: AMLLDisplayDocument, cues: [Int: RomanizationTTMLTrack.Cue],
                   configuration: LyricsRenderConfiguration, size: CGFloat, scale: CGFloat,
                   engine: AMLLFrameEngine?, newDocument: Bool) {
        clear(engine)
        if newDocument || voices == nil {
            wordCache.removeAll()
            voices = FullScreenVoices(document)
            rowOffsets.removeAll(keepingCapacity: true)
            skipPrewarm = false
        }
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
        #if DEBUG
        segmentationCount += 1
        #endif
        let result = FullScreenWord.segment(line, tokens: cues[index]?.tokens ?? line.generatedRomanization ?? [])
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

    private func makeStanza(index: Int, document: AMLLDisplayDocument,
                            settings: LyricsRenderConfiguration) -> Stanza {
        var line = document.lines[index]
        line.isBackground = document.sourceBackgroundFlags[index]
        let units = words(index, line: line)
        let timed = line.precision == .word && !line.words.isEmpty
        let stanza = Stanza(start: document.actualLineStarts[index],
                            end: document.actualLineEnds[index], timed: timed, background: line.isBackground)
        let cue = cues[index]
        let mapped = settings.romanization ? pronunciations(units, line: line, cue: cue) : nil
        let base = pointSize * (line.isBackground ? 0.58 : 1)
        let auxiliary = max(12, base * CGFloat(settings.auxiliaryScale ?? LyricsRenderConfiguration.fixedAuxiliaryScale))
        let limit = max(1, viewport.width * 0.91)
        let weight: UIFont.Weight = settings.bold ? .bold : .regular
        func add(_ fragment: LyricLine, _ position: Int, _ kind: LyricsAuxiliaryKind?, _ size: CGFloat) {
            let key = "full:\(index):\(stanza.pieces.count)"
            let fontWeight: UIFont.Weight = kind == nil ? weight : (kind == .translation ? .bold : .medium)
            let font = AMLLLyricsFont.make(pointSize: size, weight: fontWeight)
            let piece = Piece(line: fragment, key: key, ordinal: position, kind: kind, font: font,
                              configuration: content, scale: rasterScale, limit: limit)
            stanza.pieces.append(piece)
            stanza.inkArea += piece.size.width * piece.size.height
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
            let density = CGFloat(units.count) * base * base / max(1, viewport.width * viewport.height)
            let contrast = min(1, max(0.18, 1.35 - density))
            let delta: CGFloat = accent ? 0.19 : (ordinal.isMultiple(of: 2) ? 0 : -0.09)
            add(fragment, ordinal, nil, base * (1 + delta * contrast))
            let arrival = timed ? unit.start : stanza.start
            let duration = timed ? unit.duration : stanza.end - stanza.start
            stanza.pieces.last?.arrival = arrival
            stanza.pieces.last?.revealDuration = duration
            if let parts = mapped?[ordinal], let first = parts.first, let last = parts.last {
                let text = parts.map(\.text).joined(separator: " ")
                var syllables = parts
                for i in syllables.indices where i > 0 { syllables[i].text = " " + syllables[i].text }
                let roman = LyricLine(id: line.id, text: text, start: first.start, end: last.end,
                                      words: syllables, precision: .word)
                add(roman, ordinal, .romanization, auxiliary)
                stanza.pieces.last?.arrival = arrival
                stanza.pieces.last?.revealDuration = duration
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
        let requested = CGSize(width: viewport.width, height: height)
        if stanza.fittedSize == requested {
            stanza.boxes = stanza.localBoxes
            stanza.height = stanza.localHeight
            return
        }
        // Reserve the maximum 1.14× ink envelope and lift above the baseline.
        // Pronunciation stays on its own baseline below the envelope.
        let accent: CGFloat = stanza.timed && content.emphasizeWords ? 1.14 : 1
        let lift: CGFloat = stanza.timed && content.emphasizeWords ? pointSize * 0.12 : 0
        var sizes: [CGSize] = []
        var reserve: CGFloat = 0
        for piece in stanza.pieces {
            if piece.ordinal < 0 {
                reserve += piece.size.height + 5
            } else if piece.kind == nil {
                sizes.append(CGSize(width: piece.size.width * accent, height: piece.size.height * accent + lift))
            } else {
                let i = piece.ordinal
                sizes[i].width = max(sizes[i].width, piece.size.width)
                sizes[i].height += piece.size.height
            }
        }
        #if DEBUG
        packingCount += 1
        #endif
        let layout = FullScreenPacking.best(sizes, in: CGSize(width: viewport.width, height: max(32, height - reserve)),
                                            duet: line.isDuet, rtl: line.isRTL)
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
                let y = piece.kind == nil ? slot.minY + lift * scale + h * (accent - 1) / 2 : slot.maxY - h
                stanza.boxes.append(CGRect(x: slot.midX - width / 2, y: y, width: width, height: h))
            }
        }
        stanza.fittedSize = requested
        stanza.localBoxes = stanza.boxes
        stanza.localHeight = stanza.height
    }

    private func updateTargets(_ next: [Int], area: CGRect, document: AMLLDisplayDocument) {
        guard next != order || viewport != area else { return }
        order = next
        viewport = area
        let lines = next.compactMap { stanzas[$0] }
        let foreground = max(1, lines.filter { !$0.background }.count)
        let shares = FullScreenVoices.shares(lines.map { (area: $0.inkArea, background: $0.background) })
        let soloTranslation = foreground == 1 && lines.contains { !$0.background && $0.pieces.last?.kind == .translation }
        let inset = soloTranslation ? min(40, area.height * 0.065) : 0
        let space = max(1, area.height - inset - CGFloat(max(0, lines.count - 1)) * 10)
        var total: CGFloat = 0
        var footer: CGFloat = 0
        for (index, share) in zip(next.filter({ stanzas[$0] != nil }), shares) {
            guard let stanza = stanzas[index] else { continue }
            let available = space * share
            arrange(stanza, line: document.lines[index], height: available)
            if stanza.background {
                let factor = min(0.66, available / max(1, stanza.height))
                for i in stanza.boxes.indices {
                    let rect = stanza.boxes[i]
                    let x = area.width / 2 + (rect.minX - area.width / 2) * factor
                    stanza.boxes[i] = CGRect(x: x, y: rect.minY * factor,
                                             width: rect.width * factor, height: rect.height * factor)
                }
                stanza.height *= factor
            } else if foreground == 1, stanza.pieces.last?.kind == .translation,
                      let translation = stanza.boxes.last {
                footer = translation.height + 5
                stanza.height -= footer
            }
            total += stanza.height + 10
        }
        total = max(1, total - 10)
        // Keep a solo translation below any attached harmonies, close to
        // the text even when the entire stanza occupies only a few lines.
        if footer > 0 { footer += min(14, area.height * 0.02) }
        let scale = min(1, (area.height - inset) / (total + footer))
        var y = area.midY - (total + footer) * scale / 2
        let footerBottom = y + (total + footer) * scale
        var travel: CGFloat = 0
        for stanza in lines {
            for i in stanza.boxes.indices {
                let rect = stanza.boxes[i]
                let x = area.midX + (rect.minX - area.width / 2) * scale
                let bottomTranslation = footer > 0 && !stanza.background && stanza.pieces[i].kind == .translation
                let top = bottomTranslation ? footerBottom - rect.height * scale : y + rect.minY * scale
                let piece = stanza.pieces[i]
                piece.origin = piece.current
                if let current = piece.current {
                    travel = max(travel, abs(current.midY - top - rect.height * scale / 2))
                }
                stanza.boxes[i] = CGRect(x: x, y: top, width: rect.width * scale, height: rect.height * scale)
            }
            y += (stanza.height + 10) * scale
        }
        // Start the incoming voices in the space already free below the
        // previous layout. Expand with the same curve as the outgoing text.
        if let firstNew = lines.first(where: { $0.pieces.first?.current == nil }),
           let incomingTop = firstNew.boxes.map(\.minY).min(),
           let occupied = lines.flatMap(\.pieces).compactMap({ $0.current?.maxY }).max(),
           occupied + 10 > incomingTop {
            let available = max(0, area.maxY - occupied - 10)
            let factor = min(1, available / max(1, area.maxY - incomingTop))
            for stanza in lines where stanza.pieces.first?.current == nil {
                for (piece, target) in zip(stanza.pieces, stanza.boxes) {
                    piece.origin = CGRect(x: area.midX + (target.minX - area.midX) * factor,
                                          y: area.maxY - (area.maxY - target.minY) * factor,
                                          width: target.width * factor, height: target.height * factor)
                }
            }
        }
        reflow.begin(travel: travel, height: area.height)
    }

    func render(state: AMLLFrameState, engine: AMLLFrameEngine, area: CGRect,
                configuration: LyricsRenderConfiguration, auxiliary: LyricsAuxiliaryFade,
                hdr: LyricsHDRFrameState, renderer: LyricsHDRRenderer?, language: String,
                time: Double, reset: Bool, scrubbing: Bool, reduceMotion: Bool) {
        guard let document, area.width > 0, area.height > 0 else { return }
        if reset || viewport.size != area.size || (wasScrubbing && !scrubbing) {
            clear(engine)
            viewport = area
        }
        wasScrubbing = scrubbing
        let now = state.animationTime
        let elapsed = now - (lastFrame ?? now)
        let first = lastFrame == nil
        lastFrame = now
        needsRefresh = false
        if rowOffsets.count != state.rows.count {
            rowOffsets.removeAll(keepingCapacity: true)
            for (offset, row) in state.rows.enumerated() { rowOffsets[row.lineIndex] = offset }
        }
        func frameRow(_ index: Int) -> AMLLFrameState.Row? {
            if let offset = rowOffsets[index], state.rows.indices.contains(offset),
               state.rows[offset].lineIndex == index { return state.rows[offset] }
            return state.rows.first { $0.lineIndex == index }
        }
        let next = voices?.layout(at: time) { index in
            guard let row = frameRow(index) else { return false }
            return engine.retainsFocus(row.groupIndex)
        } ?? []
        let candidate = voices?.upcoming(at: time)
        if scrubbing {
            for index in Array(stanzas.keys) where !next.contains(index) {
                remove(index, engine: engine)
                if preparedIndex == index { preparedIndex = nil }
            }
        }
        if let prepared = preparedIndex, !next.contains(prepared),
           (document.actualLineStarts[prepared] < time || document.actualLineStarts[prepared] > time + 2) {
            remove(prepared, engine: engine)
            preparedIndex = nil
        }
        for index in next {
            guard frameRow(index) != nil else { continue }
            if stanzas[index] == nil || preparedIndex == index {
                if preparedIndex == index {
                    preparedIndex = nil
                } else {
                    stanzas[index] = makeStanza(index: index, document: document,
                                                 settings: auxiliary.layoutConfiguration(configuration))
                }
                stanzas[index]?.pieces.forEach { addSubview($0.surface) }
                order.removeAll()
            }
            stanzas[index]?.exit = nil
        }
        if let candidate, !skipPrewarm, preparedIndex == nil, stanzas[candidate] == nil,
           !first, !scrubbing, !state.browsing, next == order, resourceBytes < 24 * 1024 * 1024 {
            preparedIndex = candidate
            let prepared = makeStanza(index: candidate, document: document,
                                      settings: auxiliary.layoutConfiguration(configuration))
            arrange(prepared, line: document.lines[candidate], height: area.height)
            stanzas[candidate] = prepared
        }
        updateTargets(next, area: area, document: document)
        hasLyrics = !next.isEmpty
        let rate = reflow.advance(delta: elapsed, immediate: reduceMotion || first || scrubbing)
        for index in Array(stanzas.keys) where index != preparedIndex {
            guard let stanza = stanzas[index] else { continue }
            var departure: CGFloat?
            if !next.contains(index) {
                let exit = stanza.exit ?? now
                stanza.exit = exit
                let fade = max(0, 1 - (now - exit) / 0.24)
                if fade <= 0 {
                    remove(index, engine: engine)
                    continue
                }
                needsRefresh = true
                departure = CGFloat(fade * fade)
            }
            guard var row = frameRow(index) else { continue }
            row.blur = 0
            row.opacity = 1
            row.hidden = false
            if scrubbing {
                row.wordClock.enable(at: time - document.lines[index].start)
                row.active = time >= stanza.start && time < stanza.end
                row.fillComplete = time >= stanza.end
                row.retirement = nil
                row.blossomWordExit = nil
            }
            let pronunciationRow = row
            if !stanza.timed {
                row.brightAlpha = 1
                row.darkAlpha = 1
                row.blossomInk = nil
            }
            let count = stanza.timed ? 1 : (bodyCount[index] ?? 1)
            let firstWord = stanza.pieces.first
            var previous: Piece?
            for (n, piece) in stanza.pieces.enumerated() {
                let destination = stanza.boxes[n]
                var rect = destination
                if departure != nil {
                    rect = piece.current ?? destination
                } else if let origin = piece.origin, origin != destination, rate < 1 {
                    rect = CGRect(x: origin.minX + (destination.minX - origin.minX) * rate,
                                  y: origin.minY + (destination.minY - origin.minY) * rate,
                                  width: origin.width + (destination.width - origin.width) * rate,
                                  height: origin.height + (destination.height - origin.height) * rate)
                    needsRefresh = true
                }
                piece.current = rect
                let entry = piece.ordinal < 0 ? (firstWord ?? piece) : piece
                let reveal = FullScreenWord.reveal(time: time, start: entry.arrival,
                    duration: entry.revealDuration, ordinal: max(0, piece.ordinal), count: count)
                let auxiliaryAlpha = piece.kind.map { auxiliary.value($0) } ?? 1
                let alpha = piece.kind == .translation ? auxiliaryAlpha * 0.68 : auxiliaryAlpha
                let opacity: CGFloat
                if let departure {
                    opacity = piece.departureAlpha * departure
                } else {
                    opacity = CGFloat(reveal * alpha) * (stanza.background ? 0.81 : 1)
                    piece.departureAlpha = opacity
                }
                if piece.surface.alpha != opacity { piece.surface.alpha = opacity }
                if piece.kind == nil {
                    if let previous, reveal > 0, reveal < 1, !reduceMotion {
                        previous.surface.center.y -= CGFloat(sin(.pi * reveal)) * 1.8
                    }
                    previous = piece
                }
                let dy = reduceMotion ? 0 : min(18, rect.height * 0.24, max(0, area.maxY - rect.maxY)) * CGFloat(1 - reveal)
                let auxiliaryOffset = piece.kind.map { CGFloat(auxiliary.geometry($0).position - 1) * min(16, rect.height) } ?? 0
                let center = CGPoint(x: rect.midX, y: rect.midY + dy + (reduceMotion ? 0 : auxiliaryOffset))
                if piece.surface.center != center { piece.surface.center = center }
                let size = rect.width / max(1, piece.size.width)
                let transform = CGAffineTransform(scaleX: size, y: size)
                if piece.surface.transform != transform { piece.surface.transform = transform }
                guard let native = piece.native, opacity > 0 else { continue }
                var visual = row
                var gain = scrubbing ? (row.active ? hdr.outputBrightness : 1) : hdr.brightness(for: row)
                let pronunciation = piece.kind == .romanization
                if pronunciation {
                    let cue = piece.line
                    visual = pronunciationRow.pronunciation(cue: cue, time: time,
                        start: cue.words.first?.start ?? cue.start, end: cue.words.last?.end ?? cue.end,
                        bodyEnd: stanza.end, animated: true)
                    gain = visual.active || visual.hdrHold
                        ? 1 + (hdr.outputBrightness - 1) * (visual.retirement?.hdrWeight ?? 1) : 1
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

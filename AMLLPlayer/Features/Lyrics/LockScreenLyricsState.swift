import Foundation

struct LockScreenLyricsTimeline {
    typealias State = LockScreenLyricsAttributes.ContentState
    private struct Cue {
        var row: LockScreenLyricsAttributes.Row
        var start: Double
        var end: Double
        var translation: String?
        var romanization: String?
    }

    private let cues: [Cue]

    init(document: LyricsDocument) {
        guard !document.isInstrumental else { cues = []; return }
        let generated = Dictionary(document.romanizationTTMLTrack?.cues.map { ($0.sourceLineIndex, $0.line) } ?? [],
                                   uniquingKeysWith: { _, latest in latest })
        let auxiliary = LyricsRenderConfiguration(translation: true, romanization: true)
        let sorted = document.lines.enumerated().compactMap { index, line -> Cue? in
            guard !line.isBackground else { return nil }
            let start = line.words.first?.start ?? line.start
            let end = line.words.last?.end ?? line.end
            guard start.isFinite, end.isFinite, start >= 0, end > start, let display = Self.text(of: line) else { return nil }
            let fallback = auxiliary.auxiliaryEntries(for: line).first { $0.kind == .romanization }?.text
            return Cue(row: .init(id: index, text: display), start: start, end: end,
                       translation: Self.normalized(line.translation),
                       romanization: generated[index].flatMap(Self.text(of:)) ?? Self.normalized(fallback))
        }.sorted { lhs, rhs in
            lhs.start == rhs.start ? lhs.row.id < rhs.row.id : lhs.start < rhs.start
        }
        var unique: [Cue] = []
        for cue in sorted where unique.last?.start != cue.start { unique.append(cue) }
        cues = unique
    }

    var isEmpty: Bool { cues.isEmpty }

    private static func text(of line: LyricLine) -> String? {
        normalized(line.text.isEmpty ? line.words.map(\.text).joined() : line.text)
    }

    private static func normalized(_ text: String?) -> String? {
        guard let text else { return nil }
        let compact = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return compact.isEmpty ? nil : compact
    }

    private func putAuxiliary(_ cue: Cue?, into state: inout State) {
        state.translation = cue?.translation
        state.romanization = cue?.romanization
    }

    func updateFrozenAuxiliary(_ state: inout State) {
        guard let current = state.current else { return }
        putAuxiliary(cues.first { $0.row == current }, into: &state)
    }

    func update(_ state: inout State, position: Double, offset: Double) -> Double? {
        guard position.isFinite, offset.isFinite else { return nil }
        let time = position - offset
        var low = 0
        var high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= time { low = middle + 1 }
            else { high = middle }
        }
        let latest = low > 0 ? cues[low - 1] : nil
        let next = low < cues.count ? cues[low] : nil
        state.previous = low >= 2 ? cues[low - 2].row : nil
        state.current = latest?.row
        state.next = next?.row
        putAuxiliary(latest, into: &state)
        if let latest, let next, next.start - 0.25 - latest.end >= 4 {
            if time < latest.end { return latest.end + offset }
            state.previous = latest.row
            state.current = nil
            putAuxiliary(nil, into: &state)
        }
        return next.map { $0.start + offset }
    }
}

enum LockScreenLyricsState {
    typealias State = LockScreenLyricsAttributes.ContentState

    static func canFollow(_ snapshot: PlaybackSnapshot, externalSampleAfter: Double?, uptime: Double) -> Bool {
        let age = uptime - snapshot.sampledAtUptime
        guard age.isFinite, age >= 0 else { return false }
        if snapshot.source == .nativeAudio { return age <= 2.5 }
        if let externalSampleAfter, snapshot.sampledAtUptime <= externalSampleAfter { return false }
        return age <= (snapshot.source == .musicKit ? 4.5 : 8)
    }

    static func scrollDirection(
        from old: State?,
        to new: State,
        discontinuity: Bool
    ) -> LockScreenLyricsAttributes.ScrollDirection {
        guard let old, !discontinuity, old.track == new.track else { return .none }
        let isActive: (LockScreenLyricsAttributes.Status) -> Bool = { $0 == .playing || $0 == .paused }
        guard isActive(old.status), isActive(new.status) else { return .none }

        if let oldCurrent = old.current?.id, let newCurrent = new.current?.id {
            if newCurrent > oldCurrent { return .forward }
            if newCurrent < oldCurrent { return .backward }
            return .none
        }

        if old.current == nil, let newCurrent = new.current?.id {
            if let oldPrev = old.previous?.id, newCurrent <= oldPrev {
                return .backward
            }
            return .forward
        }

        if let oldCurrent = old.current?.id, new.current == nil {
            if let newNext = new.next?.id, newNext <= oldCurrent {
                return .backward
            }
            if let newPrev = new.previous?.id, newPrev >= oldCurrent {
                return .forward
            }
            return .none
        }

        if let oldNext = old.next?.id, let newNext = new.next?.id, oldNext != newNext {
            return newNext > oldNext ? .forward : .backward
        }
        return .none
    }

    static func nextWakeupDelay(
        position: Double,
        nextCue: Double?,
        duration: Double,
        playbackRate: Double,
        status: LockScreenLyricsAttributes.Status,
        inForeground: Bool
    ) -> Duration? {
        switch status {
        case .paused, .outOfSync, .unavailable:
            return nil
        case .loading:
            return .milliseconds(1_500)
        case .playing:
            let rate = max(0.25, playbackRate.isFinite ? playbackRate : 1.0)
            let maxInterval: Double = inForeground ? 1.5 : 4.0
            let boundary: Double? = nextCue ?? (duration.isFinite && position.isFinite && duration > position ? duration : nil)
            guard let boundary, position.isFinite else {
                return .milliseconds(Int((maxInterval * 1000).rounded()))
            }
            let rawSeconds = (boundary - position) / rate + 0.015
            let clamped = min(maxInterval, max(0.04, rawSeconds))
            return .milliseconds(Int((clamped * 1000).rounded()))
        }
    }

    static func project(_ state: inout State, timeline: LockScreenLyricsTimeline?, position: Double,
                        offset: Double, playing: Bool, trusted: Bool, previous: State?) -> Double? {
        guard trusted else {
            if let previous, previous.track == state.track {
                state.previous = previous.previous
                state.current = previous.current
                state.next = previous.next
                state.translation = previous.translation
                state.romanization = previous.romanization
                timeline?.updateFrozenAuxiliary(&state)
            }
            state.status = .outOfSync
            return nil
        }
        guard let timeline else { return nil }
        state.status = playing ? .playing : .paused
        return timeline.update(&state, position: position, offset: offset)
    }

    static func applyAuxiliaryPreferences(_ state: inout State, translation: Bool, romanization: Bool) {
        if !translation { state.translation = nil }
        if !romanization { state.romanization = nil }
    }

    static func fitted(_ source: State) -> State {
        let fastByteEstimate = source.title.utf8.count
            + (source.previous?.text.utf8.count ?? 0)
            + (source.current?.text.utf8.count ?? 0)
            + (source.next?.text.utf8.count ?? 0)
            + (source.translation?.utf8.count ?? 0)
            + (source.romanization?.utf8.count ?? 0)
        if fastByteEstimate <= 2_400 {
            return source
        }

        var state = source
        state.title = prefix(state.title, bytes: 192)
        state.previous = state.previous.map { shortened($0, to: 480) }
        state.current = state.current.map { shortened($0, to: 960) }
        state.next = state.next.map { shortened($0, to: 480) }
        state.translation = state.translation.map { prefix($0, bytes: 480) }
        state.romanization = state.romanization.map { prefix($0, bytes: 480) }
        let encoder = JSONEncoder()
        func fits(_ value: State) -> Bool { ((try? encoder.encode(value))?.count ?? .max) <= 3_800 }
        if fits(state) { return state }
        // Quotes and control characters can take more space once encoded.
        state.title = prefix(state.title, bytes: 100)
        state.previous = state.previous.map { shortened($0, to: 90) }
        state.next = state.next.map { shortened($0, to: 90) }
        state.current = state.current.map { shortened($0, to: 155) }
        state.translation = state.translation.map { prefix($0, bytes: 60) }
        state.romanization = state.romanization.map { prefix($0, bytes: 60) }
        return state
    }

    private static func shortened(_ row: LockScreenLyricsAttributes.Row, to bytes: Int) -> LockScreenLyricsAttributes.Row {
        .init(id: row.id, text: prefix(row.text, bytes: bytes))
    }

    private static func prefix(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var length = 0
        let characters = text.prefix { character in
            length += String(character).utf8.count
            return length <= bytes - 3
        }
        return String(characters) + "…"
    }
}

struct LockScreenLyricsSession {
    private(set) var dismissed = false

    mutating func dismiss() { dismissed = true }
    mutating func ended() { dismissed = false }

    func canStart(foreground: Bool, playing: Bool, synchronized: Bool) -> Bool {
        foreground && playing && synchronized && !dismissed
    }
}

import Foundation

/// Selection time is in media seconds. Motion tickets use the display clock
/// and are invalidated by the next command on the same row and channel.
struct LyricsBlossomSelectionSchedule {
    struct Record: Decodable {
        var index: Int
        var start: Double
        var end: Double
        var lastWordEnd: Double
        var sourceStart: Double? = nil
        var interlude = false
        var excludesTakeover: Bool? = nil

        func tailReached(at now: Double, shift: Double) -> Bool {
            now > end - shift || (!interlude && now > lastWordEnd - shift)
        }
    }

    enum Kind: Int { case none, initial, append, replace }
    enum Channel: Int, Hashable { case position, scale, baseAlpha, foregroundAlpha }
    struct Ticket: Hashable {
        let row: Int
        let channel: Channel
        let generation: Int
    }

    struct Output {
        var selected: [Int] = []
        /// Activity is consumed before enter/exit keys update display selection.
        var active: [Int] = []
        var pending: Int?
        var deadline = -1.0
        var kind = Kind.none
        var catchUp: [Int] = []
        var previewCode = 0
        var removed: Int?
        var enterIndex: Int?
        var takeover = false
        var ended = false
        var anchor: Int?
        var leadGap: Double?
        var replacementGap: Double?
        var diagnostic = ""
        var entered: [Int] = []
        var left: [Int] = []
    }

    private(set) var state = Output()
    private var lastPulse = -Double.infinity
    private var tickets: Set<Ticket> = []
    private var positionTicket: Ticket?
    private var bypassClock = false

    static func supported(_ family: Int) -> Bool { family == 2 || family == 3 || family == 0 || family == 4 }

    static func lead(family: Int = 0, gap: Double = 0, adaptive: Bool = false) -> Double {
        let u = (min(0.75, max(0.2, gap)) - 0.2) / 0.55
        let z = adaptive ? 0.9 - 0.12 * u : 0.9
        let period = adaptive ? 0.48 + 0.27 * u : 2 * Double.pi / 10
        let root = sqrt(1 - z * z), decay = z * 2 * Double.pi / period
        return family == 2 || family == 3
            ? log((z / root + 1) / 0.001) / decay
            : log(1 / (0.00073 * root)) / decay
    }

    /// The source previews the old activity list before it attempts a
    /// transition. A preview can dispatch with kind == none.
    static func dispatch(family: Int, now: Double, records: [Record], selected: [Int],
                         pending: Int?, capacity: Int, mainHold: Bool, ticketHold: Bool,
                         deadline: Double, bypassClock: Bool = false, adaptive: Bool = false) -> Output {
        var output = Output(selected: selected, active: selected, pending: pending, deadline: deadline)
        let special = family == 2 || family == 3
        if special && mainHold { return output }
        if family == 0 {
            let preview = ordinaryPreview(now: now, records: records, active: selected, pending: pending,
                                          capacity: capacity, held: mainHold, adaptive: adaptive)
            output = ordinarySelection(now: now, records: records, active: selected, pending: pending,
                                       capacity: capacity, ticketHold: ticketHold, deadline: deadline,
                                       bypassClock: bypassClock, adaptive: adaptive)
            output.previewCode = preview
            if preview == 1 { output.catchUp = selected }
            return output
        }
        if special, !records.contains(where: { $0.index == output.pending }) {
            output.pending = seed(in: records, at: now, retainLast: family == 3)
        }
        guard let p = records.firstIndex(where: { $0.index == output.pending }) else { return output }
        let pendingRecord = records[p]
        let back = selected.last.flatMap { key in records.firstIndex { $0.index == key } }
        if family == 2, !selected.isEmpty, back == nil { return output }
        let currentIndex: Int?
        if family == 2 {
            currentIndex = selected.compactMap { key in records.firstIndex { $0.index == key } }
                .reduce(nil as Int?) { best, i in
                    guard let best, records[best].end > records[i].end else { return i }
                    return best
                }
        } else {
            currentIndex = back
        }
        let current = currentIndex.map { records[$0] }
        output.leadGap = back.map { pendingRecord.start - records[$0].end }
        output.replacementGap = current.map { pendingRecord.start - $0.end }
        let lead = lead(family: family, gap: output.leadGap ?? 0, adaptive: adaptive)
        let clockHold = !bypassClock && deadline >= 0 && now < deadline
        let subHold = family == 3 && clockHold
        let increasing = currentIndex.map { $0 < p } == true && current?.interlude == false && !pendingRecord.interlude
        let room = family == 2 || selected.count < capacity
        let preview = now + 0.25
        if !subHold, let current, pendingRecord.start <= preview + lead,
           !(increasing && room && pendingRecord.start < preview), current.tailReached(at: preview, shift: 0.5) {
            output.catchUp = selected
        }
        if family == 2, output.catchUp.isEmpty, selected.count > 1, let first = selected.first,
           let record = records.first(where: { $0.index == first }), record.end < now + lead {
            output.removed = output.selected.removeFirst()
        }
        output.active = output.selected
        guard pendingRecord.start <= now + lead else { return output }
        if current == nil {
            if family == 2 { output.selected.append(pendingRecord.index) }
            else { output.selected = [pendingRecord.index] }
            output.kind = .initial
        } else if increasing && room && pendingRecord.start < now {
            output.selected.append(pendingRecord.index)
            output.kind = .append
        } else if let current, current.tailReached(at: now, shift: 0.5), !subHold {
            output.selected = [pendingRecord.index]
            output.kind = .replace
        }
        output.active = output.selected
        guard output.kind != .none else { return output }
        output.enterIndex = pendingRecord.index
        output.pending = records.indices.contains(p + 1) ? records[p + 1].index : nil
        if family == 3 {
            output.deadline = output.kind == .append ? -1 : Double(Float(now + (lead + 0.5)))
        }
        return output
    }

    private static func ordinaryPreview(now: Double, records: [Record], active: [Int], pending: Int?,
                                        capacity: Int, held: Bool, adaptive: Bool) -> Int {
        guard !held, let last = active.last, let current = records.firstIndex(where: { $0.index == last }),
              let next = records.firstIndex(where: { $0.index == pending }) else { return 0 }
        let from = records[current], to = records[next], preview = now + 0.25
        guard to.start <= preview + lead(gap: to.start - from.end, adaptive: adaptive) else { return 0 }
        if current < next, !from.interlude, !to.interlude, active.count < capacity, to.start < preview { return 2 }
        return from.tailReached(at: preview, shift: to.interlude ? 0 : 0.5) ? 1 : 0
    }

    private static func ordinarySelection(now: Double, records: [Record], active: [Int], pending: Int?,
                                          capacity: Int, ticketHold: Bool, deadline: Double,
                                          bypassClock: Bool, adaptive: Bool) -> Output {
        var output = Output(selected: active, active: active, pending: pending, deadline: deadline)
        let current = active.last.flatMap { key in records.firstIndex { $0.index == key } }
        if !ticketHold, let next = records.firstIndex(where: { $0.index == pending }), current != nil || active.isEmpty {
            let to = records[next]
            output.leadGap = current.map { to.start - records[$0].end }
            let lead = lead(gap: output.leadGap ?? 0, adaptive: adaptive)
            if to.start <= now + lead {
                if let current {
                    let from = records[current]
                    let increasing = current < next && !from.interlude && !to.interlude
                    let tail = from.tailReached(at: now, shift: to.interlude ? 0 : 0.5)
                    if increasing && ((active.count < capacity && to.start < now) || (tail && to.end - now - 0.5 < 0.4)) {
                        if output.active.count >= capacity { output.removed = output.active.removeFirst() }
                        output.active.append(to.index)
                        output.kind = .append
                    } else if tail, bypassClock || deadline < 0 || now >= deadline {
                        output.active = [to.index]
                        output.kind = .replace
                    }
                } else {
                    output.active = [to.index]
                    output.kind = .initial
                }
                if output.kind != .none {
                    output.enterIndex = to.index
                    let following = records.indices.contains(next + 1) ? records[next + 1] : nil
                    output.pending = following?.index
                    let until = now + (output.kind == .append ? 0.3 : lead + 0.5)
                    let nextStart = following.map { $0.sourceStart ?? $0.start } ?? now
                    output.deadline = Double(Float(nextStart > now ? min(until, nextStart) : until))
                }
            }
        }
        if output.pending == nil, let last = output.active.last,
           let record = records.first(where: { $0.index == last }), now >= record.end {
            output.active.removeAll()
            output.ended = true
        }
        output.selected = output.active
        return output
    }

    static func row(at now: Double, in records: [Record], family: Int) -> Int? {
        var recent: Int?
        for i in records.indices {
            if records[i].start > now {
                if family == 0 { break }
                continue
            }
            if recent.map({ records[$0].start <= records[i].start }) ?? true { recent = i }
        }
        return recent
    }

    static func seed(in records: [Record], at now: Double, retainLast: Bool = true) -> Int? {
        let recent = row(at: now, in: records, family: 2)
        guard let i = recent else { return records.first?.index }
        if records[i].end > now { return records[i].index }
        return records.indices.contains(i + 1) ? records[i + 1].index : (retainLast ? records[i].index : nil)
    }

    mutating func rebase(records: [Record], now: Double, bypassClock: Bool, target: Int? = nil,
                         preserveSelection: Bool = false, opening: (family: Int, capacity: Int)? = nil) {
        let now = Double(Float(now))
        if preserveSelection {
            state = Output(selected: state.selected, active: state.active, pending: state.pending,
                           ended: state.ended, anchor: state.anchor)
        } else if !records.isEmpty {
            // A newly attached canvas can already be in the middle of a
            // duet. Restore simultaneous voices from the playback snapshot.
            // A confirmed relocation instead uses one visual anchor.
            let ongoing: [Record] = opening.map { rule in
                let overlapping = records.filter { $0.start <= now && now < $0.end }
                return rule.family == 2 ? overlapping : Array(overlapping.suffix(rule.capacity))
            } ?? []
            let clicked = target.flatMap { key in records.firstIndex { $0.index == key } }
            let restored = ongoing.last.flatMap { last in records.firstIndex { $0.index == last.index } }
            let i = clicked ?? restored ?? Self.row(at: now + 0.1, in: records, family: 2) ?? records.startIndex
            let record = records[i]
            let activates = clicked != nil || record.start < now || abs(record.start - now) <= 0.1
            let selected = ongoing.isEmpty ? (activates ? [record.index] : []) : ongoing.map(\.index)
            let pending = activates ? (records.indices.contains(i + 1) ? records[i + 1].index : nil) : record.index
            let anchor = selected.first ?? record.index
            state = Output(selected: selected, active: selected, pending: pending, anchor: anchor)
        } else {
            state = Output()
        }
        invalidateTickets()
        lastPulse = -.infinity
        self.bypassClock = bypassClock
    }

    mutating func drag(records: [Record], now: Double, family: Int) -> Output {
        let i = Self.row(at: Double(Float(now)), in: records, family: family)
        let selection = i.map { [records[$0].index] } ?? []
        let next = i.flatMap { records.indices.contains($0 + 1) ? records[$0 + 1].index : nil }
        let prior = state.selected
        if prior != selection {
            invalidateTickets()
            state = Output(selected: selection, active: selection, pending: next, anchor: selection.first)
        } else {
            state = Output(selected: state.selected, active: state.active, pending: state.pending,
                           deadline: state.deadline, anchor: state.anchor)
        }
        state.entered = selection.filter { !prior.contains($0) }
        state.left = prior.filter { !selection.contains($0) }
        return state
    }

    mutating func invalidateTickets() {
        tickets.removeAll()
        positionTicket = nil
    }

    mutating func installed(_ ticket: Ticket, family: Int, kind: Kind) {
        guard kind != .none || family == 2 else { return }
        if family == 3 {
            if ticket.channel == .position && kind != .append { positionTicket = ticket }
        } else {
            tickets.insert(ticket)
        }
    }

    func willPulse(family: Int, wall: Double, running: Bool, rebased: Bool, hasRecords: Bool) -> Bool {
        running && !rebased && hasRecords
            && ((family != 2 && family != 3) || (wall.isFinite && wall - lastPulse >= 1.0 / 30))
    }

    mutating func update(family: Int, now: Double, wall: Double, records: [Record],
                         capacity: Int, running: Bool, rebased: Bool, browsing: Bool,
                         adaptive: Bool = false,
                         isPending: (Ticket) -> Bool) -> Output {
        let bypass = bypassClock
        if !rebased { bypassClock = false }
        if let positionTicket, !isPending(positionTicket) { self.positionTicket = nil }
        tickets = tickets.filter(isPending)
        let now = Double(Float(now))
        let ticketHold = !bypass && !tickets.isEmpty
        let clockHold = !bypass && state.deadline >= 0 && now < state.deadline
        let mainHold = family == 3 ? positionTicket != nil : ticketHold || (family != 2 && clockHold)
        let pulse = willPulse(family: family, wall: wall, running: running, rebased: rebased, hasRecords: !records.isEmpty)
        var output = Output(selected: state.selected, active: state.active, pending: state.pending,
                            deadline: state.deadline, ended: state.ended, anchor: state.anchor)
        if pulse {
            lastPulse = wall
            if !state.ended {
                if output.pending == nil, output.active.isEmpty, let first = records.first {
                    if now > first.start, let i = Self.row(at: now, in: records, family: family) {
                        if now >= records[i].end, records.indices.contains(i + 1) {
                            output.pending = records[i + 1].index
                            if family != 0 { output.active = [records[i].index]; output.selected = output.active }
                        } else { output.pending = records[i].index }
                    } else { output.pending = first.index }
                }
                let priorDisplay = output.selected
                output = Self.dispatch(family: family, now: now, records: records, selected: output.active,
                    pending: output.pending, capacity: capacity, mainHold: mainHold, ticketHold: ticketHold,
                    deadline: state.deadline, bypassClock: bypass, adaptive: adaptive)
                if family != 0 {
                    output.selected = priorDisplay
                    if let removed = output.removed { output.selected.removeAll { $0 == removed } }
                    if let entered = output.enterIndex {
                        if output.kind == .replace || output.kind == .initial { output.selected = [entered] }
                        else if !output.selected.contains(entered) { output.selected.append(entered) }
                    }
                }
                output.anchor = output.selected.first ?? output.pending ?? state.anchor
            }
            output.entered = output.selected.filter { !state.selected.contains($0) }
            output.left = state.selected.filter { !output.selected.contains($0) }
        }
        if family == 0, running, !rebased, !browsing, !bypass, let key = output.active.last,
           let last = records.first(where: { $0.index == key }), !last.interlude, last.excludesTakeover != true {
            output.takeover = (last.end - now) - 0.5 < 0.4
        }
        output.diagnostic = "family=\(family) adaptive=\(adaptive) pulse=\(pulse) mainHold=\(mainHold) clockHold=\(clockHold) deadline=\(output.deadline) tickets=\(tickets.count) positionTicket=\(String(describing: positionTicket)) kind=\(output.kind) preview=\(output.previewCode) active=\(output.active) display=\(output.selected) enter=\(String(describing: output.enterIndex)) exit=\(String(describing: output.removed)) entered=\(output.entered) left=\(output.left) catchUp=\(output.catchUp)"
        state = output
        return output
    }
}

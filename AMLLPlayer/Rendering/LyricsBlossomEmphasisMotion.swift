import Foundation

/// The merged display word owns one base, glow and pair of whole-word
/// channels. Its scalar slots own the three glyph channels and their history.
struct LyricsBlossomEmphasisMotion {
    private struct Channel {
        var spring = LyricsBlossomSpring()

        init(_ parameters: AMLLSpringParameters) { spring.parameters = parameters }

        var arrived: Bool { spring.emphasisArrived }

        mutating func tick(_ delta: Double, target: Double? = nil) -> Double {
            if let target, spring.target != target { spring.retargetPreservingVelocity(target) }
            spring.updateEmphasis(delta)
            return spring.position
        }

        mutating func snap(_ target: Double) { spring.resume(position: target, velocity: 0, target: target) }
    }

    private struct Glyph {
        var scale: Channel
        var lift: Channel
        var settle: Channel
        var pose = LyricsBlossomWordEmphasis.Sample()
        var history = LyricsBlossomGlyphHistory()
        var rise = false
        var settleGate = false
    }

    let model: LyricsBlossomWordEmphasis
    let ascii: Bool
    private var base: Channel
    private var glow: Channel
    private var first: Channel
    private var second: Channel
    private var glyphs: [Glyph]
    private var paintedHistoryDelta = 0.016
    private var departed = false
    private var late = false
    private var cancelRemaining: Float?
    private var cancelBase = 0.0
    private var armed = true
    private var started = false
    private var soft = false
    private var firstFired = false
    private var secondFired = false
    private var glowFired = false
    private(set) var window = false
    private(set) var baseLift = 0.0
    private(set) var glowOpacity = 0.0
    private(set) var firstLift = 0.0
    private(set) var secondLift = 0.0

    var isSoftRewinding: Bool { soft }
    var isCancelling: Bool { (cancelRemaining ?? 0) > 0 }

    init(_ model: LyricsBlossomWordEmphasis, ascii: Bool) {
        self.model = model; self.ascii = ascii
        let ordinary = AMLLSpringParameters(mass: 1, damping: 7, stiffness: 14)
        let duration = min(model.span, 3)
        let critical = LyricsBlossomRowAppearance.criticalSpring(response: duration)
        let whole = LyricsBlossomRowAppearance.criticalSpring(response: 1.25 * duration)
        base = .init(ordinary)
        glow = .init(critical)
        first = .init(whole); second = .init(whole)
        glyphs = ascii ? [] : Array(repeating: .init(scale: .init(critical), lift: .init(model.cjk ? ordinary : critical),
                                                     settle: .init(critical)), count: model.glyphCount)
    }

    mutating func reset(animatedEntry: Bool = true) {
        let ordinary = AMLLSpringParameters(mass: 1, damping: 7, stiffness: 14)
        let duration = min(model.span, 3)
        let critical = LyricsBlossomRowAppearance.criticalSpring(response: duration)
        let whole = LyricsBlossomRowAppearance.criticalSpring(response: 1.25 * duration)
        base = .init(ordinary)
        glow = .init(critical)
        first = .init(whole); second = .init(whole)
        glyphs = ascii ? [] : Array(repeating: .init(scale: .init(critical), lift: .init(model.cjk ? ordinary : critical),
                                                     settle: .init(critical)), count: model.glyphCount)
        paintedHistoryDelta = 0.016
        late = false
        cancelRemaining = nil
        cancelBase = 0
        window = false
        baseLift = 0
        glowOpacity = 0
        firstLift = 0
        secondLift = 0
        armed = animatedEntry
        started = false
        soft = false
        firstFired = false
        secondFired = false
        glowFired = false
    }

    mutating func leave(modern: Bool) {
        guard !departed else { return }
        departed = true
        soft = false
        if modern && !ascii {
            cancelRemaining = 0.25
            cancelBase = baseLift
            glow.snap(0)
            first.snap(0)
            second.snap(0)
            for index in glyphs.indices {
                glyphs[index].scale.snap(0)
                glyphs[index].lift.snap(0)
                glyphs[index].settle.snap(0)
            }
        } else {
            _ = base.tick(0, target: 0)
            for index in glyphs.indices {
                _ = glyphs[index].scale.tick(0, target: 0)
                _ = glyphs[index].lift.tick(0, target: 0)
                _ = glyphs[index].settle.tick(0, target: 0)
            }
        }
    }

    // An offscreen or reanchored word can start partway through a cue. Seed
    // from the actual gate times instead of replaying the animation from zero.
    mutating func reconstruct(time: Double, modern: Bool) {
        guard time > 0 else { return }
        var gates = [0.0, model.glowEnd, model.secondaryStart]
        for i in glyphs.indices {
            let gate = model.glyphStart(i)
            gates.append(gate); gates.append(Double(Float(gate) + Float(model.hold)))
        }
        var previous = Double(Float.leastNonzeroMagnitude)
        for gate in Set(gates).sorted() where gate > 0 && gate < time {
            tick(time: previous, delta: gate - previous, modern: modern, record: false)
            previous = gate
        }
        tick(time: previous, delta: time - previous, modern: modern, record: false)
        tick(time: time, delta: 0, modern: modern, record: false)
    }

    private var allChannelsArrived: Bool {
        base.arrived && glow.arrived && first.arrived && second.arrived && glyphs.allSatisfy {
            $0.scale.arrived && $0.lift.arrived && $0.settle.arrived
        }
    }

    mutating func tick(time: Double, delta: Double, modern: Bool, lateEntry: Bool = false,
                       softRewind: Bool = false, record: Bool = true) {
        let delta = Double(Float(max(0, delta)))
        let time = Double(Float(time))
        let amplitude = model.liftAmplitude
        if let remaining = cancelRemaining {
            let oldBase = baseLift
            baseLift = amplitude * base.tick(delta)
            guard remaining > 0 else { return }
            let left = max(0, remaining - Float(delta))
            let weight = Double(left / remaining)
            glowOpacity *= weight
            firstLift *= weight
            secondLift *= weight
            for index in glyphs.indices {
                glyphs[index].pose.ordinaryLift = oldBase
                glyphs[index].pose = glyphs[index].pose.contracted(weight: weight, toward: baseLift)
                glyphs[index].history.contract(weight: weight, toward: baseLift, from: oldBase)
                if left == 0 { glyphs[index].history = .init() }
            }
            cancelRemaining = left
            if left == 0 { window = false }
            return
        }
        if time < 0 {
            if !armed {
                if !softRewind {
                    reset(animatedEntry: true)
                    return
                }
                armed = true
                soft = true
                started = false
                late = false
                glowFired = false
                firstFired = false
                secondFired = false
                _ = base.tick(0, target: 0)
                _ = glow.tick(0, target: 0)
                _ = first.tick(0, target: 0)
                _ = second.tick(0, target: 0)
                for index in glyphs.indices {
                    _ = glyphs[index].scale.tick(0, target: 0)
                    _ = glyphs[index].lift.tick(0, target: 0)
                    _ = glyphs[index].settle.tick(0, target: 0)
                    glyphs[index].rise = false
                    glyphs[index].settleGate = false
                }
            }
            guard soft else { return }
            if allChannelsArrived {
                soft = false
                window = false
                return
            }
        } else {
            if !started { late = !armed || lateEntry }
            armed = false
            soft = false
            started = true
        }
        baseLift = amplitude * base.tick(delta, target: time >= 0 && !departed ? 1 : nil)
        if !departed, time > 0, !firstFired { firstFired = true; _ = first.tick(0, target: 1) }
        if !departed, time >= model.secondaryStart, !secondFired { secondFired = true; _ = second.tick(0, target: 1) }
        firstLift = amplitude * first.tick(delta)
        secondLift = amplitude * second.tick(delta)
        if ascii { return }
        if !soft, time > model.windowEnd, !departed {
            base.snap(1); glow.snap(0)
            baseLift = amplitude; glowOpacity = 0; window = false
            for index in glyphs.indices {
                glyphs[index].scale.snap(1); glyphs[index].lift.snap(1); glyphs[index].settle.snap(1)
                glyphs[index].pose = .init(lift: amplitude, ordinaryLift: amplitude)
            }
            return
        }
        if !soft, time <= model.windowEnd, !departed || !modern { window = true }
        let glowTarget: Double?
        if time >= model.glowEnd {
            glowTarget = 0
        } else if !departed, time > 0, !glowFired {
            glowFired = true
            glowTarget = 1
        } else {
            glowTarget = nil
        }
        glowOpacity = model.glowMaximum * glow.tick(delta, target: glowTarget)
        for index in glyphs.indices {
            if late, !departed, !soft {
                glyphs[index].rise = true
                glyphs[index].settleGate = true
                glyphs[index].scale.snap(1); glyphs[index].lift.snap(1); glyphs[index].settle.snap(1)
                glyphs[index].pose = .init(lift: amplitude, ordinaryLift: baseLift, emphasisVisible: true)
                if record, delta > 0, model.canDrawHistory {
                    _ = glyphs[index].history.push(glyphs[index].pose, step: model.step, delta: delta)
                }
            } else {
                let gate = model.glyphStart(index)
                var riseTarget: Double?
                var settleTarget: Double?
                if !departed, time >= gate, !glyphs[index].rise {
                    glyphs[index].rise = true
                    riseTarget = 1
                }
                if !departed, time >= Double(Float(gate) + Float(model.hold)), !glyphs[index].settleGate {
                    glyphs[index].settleGate = true
                    settleTarget = 1
                }
                let s0 = glyphs[index].scale.tick(delta, target: riseTarget)
                let s1 = glyphs[index].lift.tick(delta, target: riseTarget)
                let s2 = glyphs[index].settle.tick(delta, target: settleTarget)
                glyphs[index].pose = model.glyph(index: index, s0: s0, s1: s1, s2: s2, modern: modern,
                                                 base: baseLift, visible: window)
                if record, delta > 0, model.canDrawHistory {
                    _ = glyphs[index].history.push(glyphs[index].pose, step: model.step, delta: delta)
                    paintedHistoryDelta = delta
                }
            }
        }
        if soft, allChannelsArrived {
            soft = false
            window = false
        }
    }

    func pose(_ index: Int) -> LyricsBlossomWordEmphasis.Sample { glyphs[index].pose }

    func historicalPose(_ index: Int) -> LyricsBlossomWordEmphasis.Sample? {
        guard window, model.canDrawHistory else { return nil }
        return glyphs[index].history.trailing(step: model.step, delta: paintedHistoryDelta)
    }
}

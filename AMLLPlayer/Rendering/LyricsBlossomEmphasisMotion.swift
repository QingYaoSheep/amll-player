import Foundation

/// The merged display word owns one base, glow and pair of whole-word
/// channels. Its scalar slots own the three glyph channels and their history.
struct LyricsBlossomEmphasisMotion {
    private struct Channel {
        var spring = LyricsBlossomSpring()

        init(_ parameters: AMLLSpringParameters) { spring.parameters = parameters }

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
    private(set) var window = false
    private(set) var baseLift = 0.0
    private(set) var glowOpacity = 0.0
    private(set) var firstLift = 0.0
    private(set) var secondLift = 0.0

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

    mutating func leave(modern: Bool) {
        guard !departed else { return }
        departed = true
        if modern && !ascii {
            cancelRemaining = 0.25
            cancelBase = baseLift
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

    mutating func tick(time: Double, delta: Double, modern: Bool, lateEntry: Bool = false, record: Bool = true) {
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
            for index in glyphs.indices {
                glyphs[index].pose.ordinaryLift = oldBase
                glyphs[index].pose = glyphs[index].pose.contracted(weight: weight, toward: baseLift)
                if left == 0 { glyphs[index].history = .init() }
            }
            cancelRemaining = left
            if left == 0 { window = false }
            return
        }
        guard time >= 0 else { return }
        late = late || lateEntry
        baseLift = amplitude * base.tick(delta, target: departed ? nil : 1)
        if ascii {
            firstLift = amplitude * first.tick(delta, target: !departed && time > 0 ? 1 : nil)
            secondLift = amplitude * second.tick(delta, target: !departed && time >= model.secondaryStart ? 1 : nil)
            return
        }
        if time > model.windowEnd, !departed {
            base.snap(1); glow.snap(0)
            baseLift = amplitude; glowOpacity = 0; window = false
            for index in glyphs.indices {
                glyphs[index].scale.snap(1); glyphs[index].lift.snap(1); glyphs[index].settle.snap(1)
                glyphs[index].pose = .init(lift: amplitude, ordinaryLift: amplitude)
            }
            return
        }
        if time <= model.windowEnd, !departed || !modern { window = true }
        let glowTarget: Double? = if time >= model.glowEnd { 0 } else if !departed && time > 0 { 1 } else { nil }
        glowOpacity = model.glowMaximum * glow.tick(delta, target: glowTarget)
        for index in glyphs.indices {
            if late, !departed {
                glyphs[index].scale.snap(1); glyphs[index].lift.snap(1); glyphs[index].settle.snap(1)
                glyphs[index].pose = .init(lift: amplitude, ordinaryLift: baseLift, emphasisVisible: true)
            } else {
                let gate = model.glyphStart(index)
                let rise = !departed && time >= gate
                let settle = !departed && time >= Double(Float(gate) + Float(model.hold))
                let s0 = glyphs[index].scale.tick(delta, target: rise ? 1 : nil)
                let s1 = glyphs[index].lift.tick(delta, target: rise ? 1 : nil)
                let s2 = glyphs[index].settle.tick(delta, target: settle ? 1 : nil)
                glyphs[index].pose = model.glyph(index: index, s0: s0, s1: s1, s2: s2, modern: modern,
                                                 base: baseLift, visible: window)
            }
            if record, delta > 0, model.canDrawHistory {
                _ = glyphs[index].history.push(glyphs[index].pose, step: model.step, delta: delta)
                paintedHistoryDelta = delta
            }
        }
    }

    func pose(_ index: Int) -> LyricsBlossomWordEmphasis.Sample { glyphs[index].pose }

    func historicalPose(_ index: Int) -> LyricsBlossomWordEmphasis.Sample? {
        guard window, model.canDrawHistory,
              var sample = glyphs[index].history.trailing(step: model.step, delta: paintedHistoryDelta) else { return nil }
        if let remaining = cancelRemaining {
            sample.ordinaryLift = cancelBase
            return sample.contracted(weight: Double(remaining) / 0.25, toward: baseLift)
        }
        return sample
    }
}

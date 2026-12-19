import Foundation

/// Verified motion from LyricsBlossom's LineRenderState path. See the adoption
/// table in Docs/Lyrics-Animation-Styles.md; its 100/160ms button curves are excluded.
struct LyricsAnimationMotion: Sendable {
    var style: LyricsAnimationStyle
    var options: LyricsBlossomAnimationOptions? = nil

    // FUN_14030c9a0: stack template decoded from 1434dd9c0/1434dd330.
    private static let blossomLine = AMLLSpringParameters(mass: 1, damping: 18, stiffness: 100)

    var mainScale: AMLLSpringParameters {
        style == .appleMusic164 ? Self.blossomLine : .scale
    }

    var backgroundScale: AMLLSpringParameters {
        style == .appleMusic164 ? Self.blossomLine : .backgroundScale
    }

    func mainScale(focused: Bool) -> AMLLSpringParameters {
        // k=30,c=9 belongs to emphasis; it is not a selected-row scale preset.
        return mainScale
    }

    func vertical(lineInterval: TimeInterval?, gap: TimeInterval? = nil, seeking: Bool, interlude: Bool) -> AMLLSpringParameters {
        guard style == .appleMusic164 else {
            return AMLLMotionMetrics.verticalSpring(lineInterval: lineInterval, seeking: seeking, interlude: interlude)
        }
        // The gap uses source start minus previous source end, before advance
        // or offsets. Missing context keeps the constructor's fixed template.
        guard let gap, gap.isFinite, !seeking, !interlude else { return Self.blossomLine }
        return Self.adaptiveSpring(duration: gap)
    }

    static func adaptiveSpring(duration: Double) -> AMLLSpringParameters {
        let d = (min(0.75, max(0.2, duration)) - 0.2) / 0.55
        let response = 0.48 + 0.27 * d
        let dampingRatio = 0.90 - 0.12 * d
        let omega = 2 * Double.pi / response
        return .init(mass: 1, damping: 2 * dampingRatio * omega, stiffness: omega * omega)
    }

    static func selectionSpring(gap: Double?, kind: LyricsBlossomSelectionSchedule.Kind,
                                inViewAppend: Bool, exitOnly: Bool, heavy: Bool = false) -> AMLLSpringParameters {
        if inViewAppend || exitOnly { return blossomLine }
        if kind != .initial, kind != .append, let gap, gap.isFinite {
            return adaptiveSpring(duration: gap)
        }
        return heavy ? .init(mass: 2, damping: 50, stiffness: 260) : blossomLine
    }

    static func ordinaryRetime(_ parameters: AMLLSpringParameters, remaining: Double, takeover: Bool) -> AMLLSpringParameters {
        let omega = sqrt(parameters.stiffness / parameters.mass)
        let ratio = min(1, max(0.1, parameters.damping / (2 * omega * parameters.mass)))
        guard takeover || (remaining < 0.8 && -log(0.01) / (omega * ratio) - remaining < -0.05) else {
            return parameters
        }
        let frequency = -log(0.01) / (takeover ? 0.30 : max(0.20, remaining - 0.45))
        return .init(mass: parameters.mass, damping: 2 * parameters.mass * frequency,
                     stiffness: parameters.mass * frequency * frequency)
    }

    var initialVertical: AMLLSpringParameters {
        style == .appleMusic164 ? Self.blossomLine : .verticalDefault
    }
}

enum LyricsBlossomRowAppearance {
    static let backgroundVisibilityThreshold = 2.0 / 255

    static func scale(special: Bool, selected: Bool, wordVersion: Int) -> Double {
        if special { return selected ? 0.70 : 0.63 }
        return selected || wordVersion == 2 ? 1 : 0.98
    }

    static func backgroundOffset(version: Int, selected: Bool, beforeParent: Bool,
                                 parentAdvance: Double, parentScale: Double,
                                 childAdvance: Double, childScale: Double) -> Double {
        let dormant = version == 1 ? 0.50 : 0.85
        return beforeParent
            ? -childAdvance * (selected ? 0.70 : childScale * dormant)
            : parentAdvance * parentScale * (selected ? 1 : dormant)
    }

    static func anchorsHiddenBackground(version: Int, selected: Bool, snap: Bool,
                                        dragging: Bool, target: Double, alpha: Double) -> Bool {
        version == 1 && selected && !snap && !dragging && target <= 0.0002 && alpha < backgroundVisibilityThreshold
    }

    static func criticalSpring(response: Double) -> AMLLSpringParameters {
        let omega = 2 * Double.pi / max(0.001, response)
        return .init(mass: 1, damping: 2 * omega, stiffness: omega * omega)
    }
}

struct LyricsBlossomBackgroundAlpha: Sendable {
    private var spring = LyricsBlossomSpring()
    var target: Double { spring.target }
    var value: Double { min(1, max(0, spring.position)) }
    var arrived: Bool { spring.arrived }

    mutating func update(visible: Bool, delta: Double, immediately: Bool, visibleTarget: Double = 0.30) {
        let target = visible ? visibleTarget : 0
        if immediately {
            spring.resume(position: target, velocity: 0, target: target)
        } else if abs(spring.target - target) > 0.0002 {
            spring.parameters = visible ? .init(mass: 1, damping: 9, stiffness: 30)
                : LyricsBlossomRowAppearance.criticalSpring(response: 0.20)
            spring.resume(position: spring.position, velocity: 0, target: target)
        }
        spring.update(delta)
    }
}

/// The selector samples media time on its own cadence. Spring time still
/// advances on frames between selector pulses, even when the media time repeats.
struct LyricsBlossomEmphasisClock: Codable, Equatable, Sendable {
    private(set) var mediaTime: Float?
    private(set) var springTime = 0.0
    private(set) var delta = 0.0

    mutating func update(time: Double, delta: Double, playing: Bool, refresh: Bool, reset: Bool,
                         allowBackward: Bool = false) {
        let time = Float(time)
        if reset { self = .init() }
        self.delta = playing && !reset ? delta : 0
        springTime += self.delta
        if refresh || mediaTime == nil {
            mediaTime = allowBackward ? time : max(mediaTime ?? time, time)
        }
    }

    func localTime(start: Double, family: Int) -> Double? {
        mediaTime.map { Double(($0 + (family == 3 ? 0.1 : 0)) - Float(start)) }
    }
}

/// The native layout supplies shaped character ranges. The spring clocks use
/// the original timed word, even for a character shaped onto a continuation.
struct LyricsBlossomWordEmphasis {
    struct Sample {
        var scale = 1.0
        var fanOffset = 0.0
        var lift = 0.0
        var glow = 0.0
        var ordinaryLift = 0.0
        var secondaryLift: Double?
        var emphasisVisible = false

        func contracted(weight: Double, toward base: Double) -> Self {
            .init(scale: 1 + (scale - 1) * weight, fanOffset: fanOffset * weight,
                  lift: base + (lift - ordinaryLift) * weight, glow: glow * weight,
                  ordinaryLift: base, emphasisVisible: emphasisVisible && weight > 0)
        }
    }

    /// When a gate first opens its spring consumes this frame's delta. A
    /// newly prepared view can seed ages from media time at its first sample.
    struct Timing {
        struct Ages {
            var base: Double
            var glyph: Double
            var hold: Double
            var glow: Double
            var glowRelease: Double
            var second: Double
            var primary: Double

            init(time: Double, start: Double, hold: Double, glowEnd: Double, second: Double) {
                base = time
                glyph = time - start
                self.hold = time - start - hold
                glow = min(time, glowEnd)
                glowRelease = max(0, time - glowEnd)
                self.second = time - second
                primary = time
            }
        }

        private var baseStart: Double?
        private var glyphStart: Double?
        private var holdStart: Double?
        private var glowStart: Double?
        private var glowEnd: Double?
        private var glowAgeAtEnd: Double?
        private var secondStart: Double?
        private var hasSample = false
        private(set) var elapsedOnEntry = false

        mutating func update(time: Double, clock: LyricsBlossomEmphasisClock,
                             glyph: Double, hold: Double, glowEnd: Double, second: Double,
                             elapsedOnEntry: Bool = false) -> Ages {
            let first = !hasSample
            hasSample = true
            self.elapsedOnEntry = self.elapsedOnEntry || elapsedOnEntry
            func age(_ stamp: inout Double?, _ gate: Double, open: Bool = true) -> Double {
                guard time >= gate, open else { return 0 }
                if stamp == nil { stamp = clock.springTime - (first ? time - gate : clock.delta) }
                return max(0, clock.springTime - (stamp ?? clock.springTime))
            }
            var ages = Ages(time: time, start: glyph, hold: hold, glowEnd: glowEnd, second: second)
            ages.base = age(&baseStart, 0)
            ages.glyph = age(&glyphStart, glyph)
            ages.hold = age(&holdStart, glyph + hold)
            ages.primary = age(&glowStart, 0, open: time > 0)
            ages.glowRelease = age(&self.glowEnd, glowEnd)
            if glowAgeAtEnd == nil, let end = self.glowEnd, let start = glowStart {
                glowAgeAtEnd = max(0, end - start)
            }
            ages.glow = glowAgeAtEnd ?? ages.primary
            ages.second = age(&secondStart, second)
            return ages
        }
    }

    let span: Double
    let glyphCount: Int
    let cjk: Bool
    let eligible: Bool
    let byteCount: Int
    let longASCII: Bool
    let sourceSpan: Double
    let liftAmplitude: Double
    static let ordinaryLiftAmplitude = 3.0
    private static let ordinaryLift = AMLLSpringParameters(mass: 1, damping: 7, stiffness: 14)

    init(text: String, span: Double, glyphCount: Int, sourceSpan: Double? = nil,
         sourceSpecial: Bool = false, liftSetting: Int = 1) {
        self.span = span
        self.glyphCount = max(1, glyphCount)
        let scalars = text.unicodeScalars
        cjk = Self.containsNarrowCJK(text)
        eligible = cjk ? scalars.count > 1 : span >= 1 && (1...7).contains(scalars.count) && !sourceSpecial
        byteCount = text.utf8.count
        longASCII = span >= 1 && scalars.count > 7 && scalars.allSatisfy {
            (0x20...0x7e).contains($0.value) || $0.value == 9 || $0.value == 10 || $0.value == 13
        }
        self.sourceSpan = sourceSpan ?? span
        liftAmplitude = Double(2 + min(4, max(0, liftSetting)))
    }

    static func containsNarrowCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            let value = scalar.value
            return (0x4e00..<0xa000).contains(value) || (0x3400..<0x4dc0).contains(value)
                || (0x3040..<0x3100).contains(value)
        }
    }

    var step: Double {
        let limit: Float = cjk ? 0.8 : 0.4
        return Double(min(limit, limit * (Float(span) / Float(glyphCount))))
    }
    func glyphStart(_ index: Int) -> Double { Double(Float(index + 1) * Float(step)) }
    var hold: Double { Double(Float(span) / (Float(glyphCount) * 0.5)) }
    var secondaryStart: Double { Double(Float(byteCount + 1) * Float(step) * 1.5) }
    var scaleCap: Double { cjk ? 1 : 1 + 0.14 * min(1, max(0, span - 1)) }
    var glowMaximum: Double { cjk ? 0 : Double(Float(0.35) * min(1, max(0, (Float(span) - 1) / 0.5))) }
    var glowEnd: Double { Double(Float(byteCount) * Float(step) + Float(hold)) }
    var windowEnd: Double { Double(Float(glowEnd + Self.settlingTail(glyphLiftSpring))) }
    private var glyphSpring: AMLLSpringParameters { LyricsBlossomRowAppearance.criticalSpring(response: min(span, 3)) }
    private var glyphLiftSpring: AMLLSpringParameters { cjk ? Self.ordinaryLift : glyphSpring }
    var canDrawHistory: Bool {
        eligible && !cjk && scaleCap >= 1.13 && sourceSpan > 1.2 && glyphCount <= 4
            && byteCount > 0 && Float(Double(Float(sourceSpan) / Float(byteCount)) * 0.4) < 0.1
    }

    static func settlingTail(_ spring: AMLLSpringParameters) -> Double {
        let criticalDamping = 2 * sqrt(spring.stiffness * spring.mass)
        let error = -log(0.01)
        if spring.damping >= criticalDamping { return 2 * spring.mass * error / spring.damping }
        let omega = sqrt(spring.stiffness / spring.mass), zeta = spring.damping / criticalDamping
        return max(4 / (omega * sqrt(1 - zeta * zeta)), error / (omega * zeta))
    }

    func sample(index: Int, elapsed: Double, releasedFor: Double?, modern: Bool,
                emphasis: Bool, ages: Timing.Ages? = nil, elapsedOnEntry: Bool = false,
                liveElapsed: Double? = nil) -> Sample {
        guard span.isFinite, span > 0, elapsed.isFinite, elapsed >= 0 else { return .init() }
        let response = min(span, 3)
        let release = max(0, releasedFor ?? 0)
        let start = Double(index + 1) * step
        let ages = ages ?? .init(time: elapsed, start: start, hold: hold, glowEnd: glowEnd, second: secondaryStart)
        let ordinaryLift = liftAmplitude * Self.channel(Self.ordinaryLift, elapsed: ages.base + release, release: 0)
        let spring = glyphSpring
        if emphasis, longASCII {
            let follow = LyricsBlossomRowAppearance.criticalSpring(response: response * 1.25)
            // The ASCII overlays are separate spring channels. The .25-second
            // cancellation is gated by the ordinary/CJK submodes.
            let main = elapsed > 0 ? liftAmplitude * Self.channel(follow, elapsed: ages.primary + release, release: 0) : 0
            let second = elapsed >= secondaryStart
                ? liftAmplitude * Self.channel(follow, elapsed: ages.second + release, release: 0) : 0
            let base = liftAmplitude * Self.channel(Self.ordinaryLift, elapsed: ages.base, release: release)
            return .init(lift: main, ordinaryLift: base, secondaryLift: second)
        }
        guard eligible, emphasis else {
            return .init(lift: ordinaryLift, ordinaryLift: ordinaryLift)
        }
        let liftSpring = glyphLiftSpring
        let pastTail = elapsed > windowEnd
        let snap = elapsedOnEntry || pastTail
        let baseAge = snap ? .infinity : ages.base
        let baseAtRelease = liftAmplitude * Self.channel(Self.ordinaryLift, elapsed: baseAge, release: 0)
        if pastTail, releasedFor == nil {
            return .init(lift: liftAmplitude, ordinaryLift: liftAmplitude)
        }
        let exit = modern ? 0 : release
        let s0 = Self.channel(spring, elapsed: snap ? .infinity : ages.glyph, release: exit)
        let s1 = Self.channel(liftSpring, elapsed: snap ? .infinity : ages.glyph, release: exit)
        let s2 = Self.channel(spring, elapsed: snap ? .infinity : ages.hold, release: exit)
        // Legacy departure retargets the base and glyph springs immediately.
        // Glow keeps its own media gate and continues with display-frame time.
        let glowExit = ages.glowRelease > 0 ? exit : min(exit, max(0, (liveElapsed ?? elapsed + exit) - glowEnd))
        let glowAge = ages.glow + (elapsed > 0 ? exit - glowExit : 0)
        let whole = pastTail ? 0 : Self.channel(spring, elapsed: glowAge, release: ages.glowRelease + glowExit)
        let glow = cjk ? 0 : 0.35 * min(1, max(0, (span - 1) / 0.5)) * whole
        let base = modern ? baseAtRelease : liftAmplitude * Self.channel(Self.ordinaryLift, elapsed: baseAge, release: exit)
        let value = glyph(index: index, s0: s0, s1: s1, s2: s2, modern: modern, glow: glow, base: base,
                          visible: !pastTail)
        return modern && releasedFor != nil
            ? value.contracted(weight: Self.releaseWeight(elapsed: release), toward: snap ? liftAmplitude : ordinaryLift) : value
    }

    static let releaseDuration = 0.25
    static func releaseWeight(elapsed: Double) -> Double { max(0, 1 - elapsed / releaseDuration) }

    func glyph(index: Int, s0: Double, s1: Double, s2: Double, modern: Bool,
               glow: Double = 0, base: Double = 0, visible: Bool = true) -> Sample {
        let envelope = (1 - s2) * s0
        let intensity = min(1, max(0, span - 1))
        let scale = (scaleCap - 1) * envelope
        let extra = modern && !cjk ? 1.5 * liftAmplitude * intensity * envelope : 0
        return .init(scale: 1 + scale, fanOffset: (Double(index) - Double(glyphCount - 1) * 0.5) * 0.5 * scale,
                     lift: liftAmplitude * s1 + extra, glow: glow, ordinaryLift: base, emphasisVisible: visible)
    }

    private static func channel(_ spring: AMLLSpringParameters, elapsed: Double, release: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        let value = elapsed.isInfinite ? (position: 1.0, velocity: 0.0)
            : LyricsBlossomSpring.sample(from: 0, to: 1, velocity: 0, time: elapsed, parameters: spring)
        guard release > 0 else { return value.position }
        return LyricsBlossomSpring.sample(from: value.position, to: 0, velocity: value.velocity,
                                         time: release, parameters: spring).position
    }
}

/// Samples only the glyphs that can take the source history branch. A row's
/// existing frame loop owns writes, and resets drop the bounded history.
struct LyricsBlossomGlyphHistory {
    private var samples: [LyricsBlossomWordEmphasis.Sample] = []
    private var next = 0

    mutating func push(_ sample: LyricsBlossomWordEmphasis.Sample, step: Double,
                       delta: Double) -> LyricsBlossomWordEmphasis.Sample? {
        guard delta.isFinite, delta > 0 else { return nil }
        if samples.count < 80 { samples.append(sample) }
        else { samples[next] = sample }
        next = (next + 1) % 80
        return trailing(step: step, delta: delta)
    }

    func trailing(step: Double, delta: Double) -> LyricsBlossomWordEmphasis.Sample? {
        guard samples.count > 1 else { return nil }
        let lag = Int(min(Float(samples.count - 1), max(1, (1.5 * Float(step)) / max(0.000_001, Float(delta)))))
        return samples[(next - lag + 159) % 80]
    }

    mutating func contract(weight: Double, toward base: Double, from oldBase: Double) {
        for index in samples.indices {
            samples[index].ordinaryLift = oldBase
            samples[index] = samples[index].contracted(weight: weight, toward: base)
        }
    }
}

extension AMLLSpringParameters {
    var sourceParameters: AMLLSourceSpring.Parameters {
        .init(mass: mass, damping: damping, stiffness: stiffness)
    }
}

/// The decoded light-up template drives focus opacity independently of scale.
/// Existing SDR endpoints remain app policy; no unknown style slots are used.
struct LyricsBlossomFocusAlpha: Sendable {
    private var bright = LyricsBlossomSpring(1)
    private var dark = LyricsBlossomSpring(0.2)
    var arrived: Bool { bright.arrived && dark.arrived }
    var requireAccelerationAtRest: Bool {
        get { bright.requireAccelerationAtRest }
        set {
            bright.requireAccelerationAtRest = newValue
            dark.requireAccelerationAtRest = newValue
        }
    }
    var value: (bright: Double, dark: Double) {
        (min(1, max(0, bright.position)), min(1, max(0, dark.position)))
    }

    mutating func resume(bright: Double, dark: Double) {
        self.bright.resume(position: bright, velocity: 0, target: bright)
        self.dark.resume(position: dark, velocity: 0, target: dark)
    }

    mutating func setFocused(_ focused: Bool, immediately: Bool, variant: Int = 1, timed: Bool = true) {
        // The selected parent already applies 0.85. Timed, fallback, and
        // dormant text have different source paint targets.
        let brightTarget = focused ? (timed ? 1 : 0.50 / 0.85) : 0.175
        let darkTarget = focused ? (timed ? 0.30 / 0.85 : brightTarget) : 0.175
        if immediately {
            resume(bright: brightTarget, dark: darkTarget)
        } else if abs(bright.target - brightTarget) > 0.0002 || abs(dark.target - darkTarget) > 0.0002 {
            bright.resume(position: bright.position, velocity: bright.velocity, target: brightTarget)
            if !focused && variant == 1 {
                dark.resume(position: dark.position, velocity: dark.velocity, target: darkTarget)
            } else {
                dark.resume(position: darkTarget, velocity: 0, target: darkTarget)
            }
        }
    }

    mutating func update(focused: Bool, delta: Double, force: Bool, variant: Int = 1, timed: Bool = true) {
        setFocused(focused, immediately: force, variant: variant, timed: timed)
        if !force { bright.update(delta); dark.update(delta) }
    }
}

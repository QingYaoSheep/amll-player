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
                                inViewAppend: Bool, exitOnly: Bool) -> AMLLSpringParameters {
        if inViewAppend || exitOnly { return blossomLine }
        if kind == .initial || kind == .append {
            return .init(mass: 2, damping: 50, stiffness: 260)
        }
        return gap.flatMap { $0.isFinite ? adaptiveSpring(duration: $0) : nil } ?? blossomLine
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

    mutating func update(visible: Bool, delta: Double, immediately: Bool) {
        let target = visible ? 0.30 : 0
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
        let limit = cjk ? 0.8 : 0.4
        return min(limit, limit * span / Double(glyphCount))
    }
    var hold: Double { 2 * span / Double(glyphCount) }
    var secondaryStart: Double { (Double(byteCount) + 1) * step * 1.5 }
    var scaleCap: Double { cjk ? 1 : 1 + 0.14 * min(1, max(0, span - 1)) }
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
                emphasis: Bool, liftElapsed: Double? = nil) -> Sample {
        guard span.isFinite, span > 0, elapsed.isFinite, elapsed >= 0 else { return .init() }
        let response = min(span, 3)
        let release = releasedFor ?? max(0, elapsed - span)
        let liftTime = (liftElapsed ?? elapsed) + (releasedFor ?? 0)
        let ordinaryLift = liftAmplitude * Self.channel(Self.ordinaryLift, elapsed: liftTime, release: 0)
        let time = releasedFor == nil ? min(span, elapsed) : elapsed
        let spring = LyricsBlossomRowAppearance.criticalSpring(response: response)
        if emphasis, longASCII, release < 3 {
            let follow = LyricsBlossomRowAppearance.criticalSpring(response: response * 1.25)
            let baseline = Self.channel(Self.ordinaryLift, elapsed: time, release: 0)
            func lift(after start: Double) -> Double {
                guard release > 0 else { return liftAmplitude * Self.channel(follow, elapsed: time - start, release: 0) }
                let departing = Self.channel(follow, elapsed: time - start, release: 0) - baseline
                return ordinaryLift + liftAmplitude * LyricsBlossomSpring.sample(
                    from: departing, to: 0, velocity: 0, time: release, parameters: follow).position
            }
            let main = lift(after: 0)
            let second = lift(after: secondaryStart)
            return .init(lift: main, ordinaryLift: ordinaryLift, secondaryLift: second)
        }
        guard release < 3 else { return .init(lift: ordinaryLift, ordinaryLift: ordinaryLift) }
        guard eligible, emphasis else {
            return .init(lift: ordinaryLift, ordinaryLift: ordinaryLift)
        }
        let start = Double(index + 1) * step
        let liftSpring = cjk ? Self.ordinaryLift : spring
        let exit = modern ? 0 : release
        let weight = modern ? max(0, 1 - release / 0.25) : 1
        let wholeEnd = Double(byteCount) * step + hold
        guard time <= wholeEnd + Self.settlingTail(liftSpring), weight > 0 else {
            return .init(lift: ordinaryLift, ordinaryLift: ordinaryLift)
        }
        let s0 = Self.channel(spring, elapsed: time - start, release: exit)
        let s1 = Self.channel(liftSpring, elapsed: time - start, release: exit)
        let s2 = Self.channel(spring, elapsed: time - start - hold, release: exit)
        let envelope = (1 - s2) * s0
        let intensity = min(1, max(0, span - 1))
        let scaleDelta = (scaleCap - 1) * envelope * weight
        let whole = Self.channel(spring, elapsed: min(time, wholeEnd), release: exit + max(0, time - wholeEnd))
        let glow = cjk ? 0 : 0.35 * min(1, max(0, (span - 1) / 0.5)) * whole
        let extra = modern && !cjk ? 1.5 * liftAmplitude * intensity * envelope : 0
        let glyphLift = liftAmplitude * s1 + extra
        let baseAtRelease = liftAmplitude * Self.channel(Self.ordinaryLift, elapsed: time, release: 0)
        let lift = modern && release > 0
            ? (glyphLift - baseAtRelease) * weight + ordinaryLift
            : glyphLift
        return .init(scale: 1 + scaleDelta,
                     fanOffset: (Double(index) - Double(glyphCount - 1) * 0.5) * 0.5 * scaleDelta,
                     lift: lift, glow: glow * weight, ordinaryLift: ordinaryLift, emphasisVisible: time > 0)
    }

    private static func channel(_ spring: AMLLSpringParameters, elapsed: Double, release: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        let value = LyricsBlossomSpring.sample(from: 0, to: 1, velocity: 0, time: elapsed, parameters: spring)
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
        guard samples.count > 1 else { return nil }
        let lag = Int(min(Double(samples.count - 1), max(1, 1.5 * step / delta)))
        return samples[(next - lag + 159) % 80]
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

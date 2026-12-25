import CoreGraphics
import Foundation
import QuartzCore
import UIKit

/// Reconstructed iOS 27.0 (24A437) Apple Music LyricsX animation engine.
/// Units: time in seconds, geometry in layer-local points, springs in (mass, stiffness, damping).
enum LyricsXNativeDefaults {
    static let displayScale = 1.0
    static let firstLineStartingPosition = 60.0
    static let staticTopContentInset = 22.0
    static let staticBottomContentInset = 30.0
    static let paragraphSpacing = 39.0
    static let translationSpacing = 7.0
    static let translationBottomPadding = 4.0
    static let transliterationLineHeightAdjustment = 5.0
    static let transliterationMinWordSpacing = 5.0
    static let lineSpacing = 25.0
    static let backgroundVocalsTopSpacing = 15.0
    static let backgroundVocalsDeselectedScale = 0.90
    static let lineDelay = 0.05
    static let maxEndTimeOffset = 0.5
    static let maxSelectedLines = 2
    static let emphasizingScaleMin = 1.0
    static let emphasizingScaleMax = 1.14
    static let deselectedScale = 0.98
    static let animationHeadstart = 0.1
    static let glowRadius = 5.0
    static let glowMinOpacity = 0.0
    static let glowMaxOpacity = 0.4
    static let lineProgressionGradientFeather = 30.0
    static let touchDownScale = 0.95
    static let highlightLabelAlpha = 0.85
    static let highlightBackgroundAlpha = 0.08
    static let highlightViewCornerRadius = 16.0
    static let highlightViewMargin = 16.0
    static let instrumentalBreakCountdownDotCount = 3
    static let instrumentalBreakViewHeight = 40.0
    static let instrumentalBreakDotLength = 12.0
    static let instrumentalBreakDotMargin = 8.0
    static let syllableLift = 2.0
    static let vocalGroupWidthCoefficient = 0.85
    static let lineTapProgressFreezeDuration = 0.1
    static let lineFinishProgressAnimationDuration = 0.25
    static let backwardThreshold = 0.5
    static let scrollTimer = 3.0
    static let blurMax = 4.0
    static let blurExitRemove = 3.0
    static let blurDuration = 0.12
    static let blurControl1 = CGPoint(x: 0.33, y: 0)
    static let blurControl2 = CGPoint(x: 0.20, y: 0.10)
    static let accentDurationExclusive = 1.0
    static let accentLengthExclusive = 8
    static let accentFactorSaturation = 2.0
    static let accentResponseLimit = 3.0
    static let accentStaggerLimit = 0.4
    static let accentRiseAnchor = CGPoint(x: 0.5, y: 1.0)
    static let accentRestoreAnchor = CGPoint(x: 0.5, y: 0.5)
}

/// Color alpha specification from iOS 27 LyricsX dynamic color providers
/// (`ecaa9c–ecb348`, `ecb9ac -> ecb910`).
struct LyricsXNativeColors: Equatable, Sendable {
    enum BaseColor: String, Equatable, Sendable { case white, label, tint }
    struct Tone: Equatable, Sendable {
        var color: BaseColor
        var alpha: Double
    }

    var selected: Tone
    var upcoming: Tone
    var deselected: Tone
    var secondary: Tone
    var secondaryUpcoming: Tone
    var scroll: Tone
    var primaryGradient: Tone
    var secondaryGradient: Tone
    var glow: Tone
    var highlightBackground: Tone

    static func palette(increasedContrast: Bool) -> Self {
        let text: BaseColor = increasedContrast ? .label : .white
        let gradient: BaseColor = increasedContrast ? .tint : .white
        return Self(
            selected: .init(color: text, alpha: 1.0),
            upcoming: .init(color: text, alpha: increasedContrast ? 0.85 : 0.35),
            deselected: .init(color: text, alpha: increasedContrast ? 0.40 : 0.175),
            secondary: .init(color: text, alpha: increasedContrast ? 0.85 : 0.35),
            secondaryUpcoming: .init(color: text, alpha: increasedContrast ? 0.65 : 0.175),
            scroll: .init(color: text, alpha: 0.40),
            primaryGradient: .init(color: gradient, alpha: 1.0),
            secondaryGradient: .init(color: gradient, alpha: 0.175),
            glow: .init(color: .white, alpha: 1.0),
            highlightBackground: .init(color: .white, alpha: LyricsXNativeDefaults.highlightBackgroundAlpha)
        )
    }
}

/// Core Animation spring specification & analytic frame evaluator for iOS 27 LyricsX.
struct LyricsXNativeSpring: Equatable, Sendable {
    var mass: Double
    var stiffness: Double
    var damping: Double

    init(_ mass: Double, _ stiffness: Double, _ damping: Double) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
    }

    init(response: Double, ratio: Double) {
        let safeResponse = max(0.001, response)
        let omega = 2 * Double.pi / safeResponse
        self.init(1, omega * omega, 2 * ratio * omega)
    }

    static let fixedLine = Self(1, 100, 18)
    static let lift = Self(1, 14, 7)
    static let tap = Self(2, 260, 50)
    static let translationIn = Self(1, 150, 30)
    static let translationOut = Self(1, 130, 30)

    var amllParameters: AMLLSpringParameters {
        .init(mass: mass, damping: damping, stiffness: stiffness)
    }

    static func lineSpring(gap: Double?, timedWords: Bool) -> Self {
        guard timedWords, let gap, gap.isFinite else { return fixedLine }
        let u = max(0, min(1, (gap - 0.2) / 0.55))
        return Self(response: 0.48 + 0.27 * u, ratio: 0.78 + 0.12 * (1 - u))
    }

    func animation(_ keyPath: String = "position.y") -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.mass = CGFloat(mass)
        animation.stiffness = CGFloat(stiffness)
        animation.damping = CGFloat(damping)
        animation.duration = animation.settlingDuration
        return animation
    }

    /// Reads the system `CASpringAnimation.settlingDuration`, matching `ec9c68`/`e6572c`.
    var settlingDuration: Double {
        let duration = animation("position.y").settlingDuration
        return duration.isFinite && duration > 0 ? duration : 0.5
    }

    /// Exact analytic position and velocity of the damped harmonic oscillator.
    func sample(from: Double, to: Double, velocity: Double, time: Double) -> (position: Double, velocity: Double) {
        guard time > 0, time.isFinite else { return (from, velocity) }
        let m = max(0.0001, mass)
        let k = max(0.0001, stiffness)
        let c = max(0, damping)
        let delta = from - to
        let alpha = c / (2 * m)
        let omega0Squared = k / m
        let omega0 = sqrt(omega0Squared)
        let discriminant = alpha * alpha - omega0Squared

        if abs(discriminant) <= 1e-9 * omega0Squared {
            // Critically damped
            let decay = exp(-omega0 * time)
            let a = delta
            let b = velocity + omega0 * delta
            let pos = to + decay * (a + b * time)
            let vel = decay * (b - omega0 * (a + b * time))
            return (pos, vel)
        } else if discriminant < 0 {
            // Underdamped
            let omegaD = sqrt(-discriminant)
            let decay = exp(-alpha * time)
            let a = delta
            let b = (velocity + alpha * delta) / omegaD
            let cosT = cos(omegaD * time)
            let sinT = sin(omegaD * time)
            let wave = a * cosT + b * sinT
            let pos = to + decay * wave
            let vel = decay * ((-alpha * a + omegaD * b) * cosT - (alpha * b + omegaD * a) * sinT)
            return (pos, vel)
        } else {
            // Overdamped
            let root = sqrt(discriminant)
            let r1 = -alpha + root
            let r2 = -alpha - root
            let c1 = (velocity - r2 * delta) / (r1 - r2)
            let c2 = delta - c1
            let e1 = exp(r1 * time)
            let e2 = exp(r2 * time)
            let pos = to + c1 * e1 + c2 * e2
            let vel = c1 * r1 * e1 + c2 * r2 * e2
            return (pos, vel)
        }
    }

    /// Stateful frame-driven spring channel that supports velocity-preserving retargets.
    struct Channel: Equatable, Sendable {
        var spring: LyricsXNativeSpring
        private var from: Double
        private var initialVelocity = 0.0
        private var elapsed = 0.0
        private(set) var target: Double
        private(set) var position: Double
        private(set) var velocity = 0.0

        init(_ value: Double = 0, spring: LyricsXNativeSpring = .lift) {
            self.spring = spring
            from = value
            target = value
            position = value
        }

        var arrived: Bool {
            abs(position - target) < 0.001 && abs(velocity) < 0.005
        }

        mutating func snap(_ value: Double) {
            from = value
            position = value
            target = value
            initialVelocity = 0
            velocity = 0
            elapsed = 0
        }

        mutating func shiftOrigin(by delta: Double) {
            from += delta
            position += delta
            target += delta
        }

        mutating func retarget(_ nextTarget: Double, spring nextSpring: LyricsXNativeSpring? = nil) {
            if let nextSpring { spring = nextSpring }
            guard abs(target - nextTarget) > 1e-9 || !arrived else { return }
            from = position
            initialVelocity = velocity
            target = nextTarget
            elapsed = 0
        }

        @discardableResult
        mutating func advance(_ delta: Double) -> Double {
            guard delta.isFinite, delta > 0 else { return position }
            guard !arrived else {
                position = target
                velocity = 0
                return position
            }
            elapsed += delta
            let sampled = spring.sample(from: from, to: target, velocity: initialVelocity, time: elapsed)
            position = sampled.position
            velocity = sampled.velocity
            if arrived { snap(target) }
            return position
        }
    }

    struct PositionPlan: Equatable, Sendable {
        var spring: LyricsXNativeSpring
        var delay: Double
        var durationOverride: Double?
    }

    static func positionPlan(gap: Double?, timedWords: Bool, special: Bool = false, rank: Int,
                             now: Double, end: Double, settlingDuration: Double? = nil) -> PositionPlan {
        let spring: LyricsXNativeSpring
        if timedWords, let gap, gap.isFinite {
            spring = lineSpring(gap: gap, timedWords: true)
        } else if special {
            spring = tap
        } else {
            spring = fixedLine
        }
        let settling = settlingDuration ?? spring.settlingDuration
        let remaining = end - LyricsXNativeDefaults.maxEndTimeOffset - now
        let durationOverride: Double? = !special && remaining < settling ? remaining : nil
        return PositionPlan(
            spring: spring,
            delay: LyricsXNativeDefaults.lineDelay * Double(max(0, rank - 1)),
            durationOverride: durationOverride
        )
    }
}

/// Three-exit dynamic line selector reconstructed from `SyncedLyricsManager` (`ecc5e4–ecce94`).
struct LyricsXNativeSelection: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case text, instrumental, credits }
        var index: Int
        var start: Double
        var end: Double
        var primaryEnd: Double? = nil
        var kind: Kind = .text
    }

    enum Event: Equatable, Sendable {
        case finish(Int)
        case remove(Int)
        case append(Int)
        case replace(Int)
    }

    struct StepResult: Equatable, Sendable {
        var events: [Event]
        var lead: Double
        var gap: Double
        var entered: [Int]
        var left: [Int]
        var catchUp: [Int]
        var removed: Int?
        var replacementGap: Double?
    }

    var lines: [Row] = []
    var active: [Row] = []
    var next = 0
    var timedWords = true
    var endOffset = LyricsXNativeDefaults.maxEndTimeOffset
    var finishDuration = LyricsXNativeDefaults.lineFinishProgressAnimationDuration

    init(lines: [Row] = [], timedWords: Bool = true,
         endOffset: Double = LyricsXNativeDefaults.maxEndTimeOffset,
         finishDuration: Double = LyricsXNativeDefaults.lineFinishProgressAnimationDuration) {
        self.lines = lines
        self.timedWords = timedWords
        self.endOffset = endOffset
        self.finishDuration = finishDuration
    }

    mutating func bind(at t: Double, targetIndex: Int? = nil, restoreOverlapping: Bool = false) {
        active.removeAll()
        next = 0
        guard !lines.isEmpty else { return }
        if let targetIndex, let match = lines.firstIndex(where: { $0.index == targetIndex }) {
            active = [lines[match]]
            next = match + 1
            return
        }
        if restoreOverlapping {
            let overlapping = lines.filter { $0.start <= t && t < $0.end }
            if !overlapping.isEmpty, let last = overlapping.last,
               let lastPosition = lines.firstIndex(where: { $0.index == last.index }) {
                active = overlapping
                next = lastPosition + 1
                return
            }
        }
        if let i = lines.lastIndex(where: { $0.start <= t + LyricsXNativeDefaults.animationHeadstart }) {
            active = [lines[i]]
            next = i + 1
        }
    }

    /// Evaluates one frame of `SyncedLyricsManager` selection logic.
    /// Pass `settlingOverride` in deterministic unit tests to reproduce fixed-fixture replays.
    mutating func update(at elapsed: Double, spatialOffset: Double = 0,
                         settlingOverride: Double? = nil) -> StepResult {
        let priorSelected = active.map(\.index)
        guard lines.indices.contains(next) else {
            return StepResult(events: [], lead: 0, gap: 0, entered: [], left: [], catchUp: [], removed: nil, replacementGap: nil)
        }
        let t = elapsed - spatialOffset
        let n = lines[next]
        let gap = active.last.map { n.start - $0.end } ?? 0
        let spring = LyricsXNativeSpring.lineSpring(gap: gap, timedWords: timedWords)
        let lead = settlingOverride ?? spring.settlingDuration
        let last = active.sorted { $0.end < $1.end }.last
        let replacementGap = last.map { n.start - $0.end }
        let offset = endOffset

        func action(_ time: Double) -> Event? {
            guard n.start <= time + lead else { return nil }
            guard let l = last else { return .replace(n.index) }
            if n.kind != .instrumental, l.kind != .instrumental,
               l.index < n.index, n.start < time {
                return .append(n.index)
            }
            if l.end - offset < time { return .replace(n.index) }
            if l.kind == .text, let p = l.primaryEnd, p - offset < time { return .replace(n.index) }
            return nil
        }

        var events: [Event] = []
        var catchUp: [Int] = []
        var removed: Int? = nil

        if !active.isEmpty, action(t + finishDuration) == .replace(n.index) {
            for old in active {
                events.append(.finish(old.index))
                catchUp.append(old.index)
            }
        }
        if active.count >= 2, active[0].end < t + lead {
            let dropped = active.removeFirst().index
            removed = dropped
            events.append(.remove(dropped))
        }
        if let event = action(t) {
            if case .replace = event { active.removeAll() }
            active.append(n)
            next += 1
            events.append(event)
        }

        let afterSelected = active.map(\.index)
        let entered = afterSelected.filter { !priorSelected.contains($0) }
        let left = priorSelected.filter { !afterSelected.contains($0) }
        return StepResult(
            events: events,
            lead: lead,
            gap: gap,
            entered: entered,
            left: left,
            catchUp: catchUp,
            removed: removed,
            replacementGap: replacementGap
        )
    }

    static func canScroll(tracking: Bool, dragging: Bool, needsTap: Bool, snap: Bool,
                          blocked: Bool, allowAfterScroll: Bool) -> Bool {
        !tracking && !blocked && (!dragging || (needsTap && snap)) && allowAfterScroll
    }
}

/// Language capabilities and word-group long-note accent model (`ebc7f0`, `ebdab4–ebdb58`, `e8bf40–e8e7bc`).
struct LyricsXNativeAccent: Equatable, Sendable {
    enum Capability: Equatable, Sendable { case gradient, lift, emphasis }

    struct GlyphPlan: Equatable, Sendable {
        var startDelay: Double
        var returnDelay: Double
        var target: CGPoint
        var restore: CGPoint
        var riseAnchor: CGPoint
        var restoreAnchor: CGPoint
    }

    let factor: Double
    let duration: Double

    var scale: Double { LyricsXNativeDefaults.emphasizingScaleMin + 0.14 * factor }
    var glowOpacity: Float { Float(LyricsXNativeDefaults.glowMaxOpacity * factor) }
    var glowRadius: Double { LyricsXNativeDefaults.glowRadius }
    var riseSpring: LyricsXNativeSpring {
        LyricsXNativeSpring(response: min(duration, LyricsXNativeDefaults.accentResponseLimit), ratio: 1.0)
    }

    static func languageCode(from identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let code = Locale.Language(identifier: trimmed).languageCode?.identifier.lowercased(), !code.isEmpty {
            return code
        }
        return trimmed.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
    }

    static func capabilities(for language: String, allowCJK: Bool = false) -> [Capability] {
        let code = languageCode(from: language)
        let excluded: Set<String> = allowCJK ? ["ar", "he"] : ["ar", "he", "zh", "ja"]
        return excluded.contains(code) ? [.gradient, .lift] : [.gradient, .lift, .emphasis]
    }

    init?(start: Double, end: Double, utf16Length: Int, language: String,
          isBackground: Bool, allowsEmphasis: Bool = true, allowCJK: Bool = false) {
        let span = end - start
        let caps = Self.capabilities(for: language, allowCJK: allowCJK)
        guard !isBackground, allowsEmphasis, caps.contains(.emphasis),
              utf16Length > 0, utf16Length < LyricsXNativeDefaults.accentLengthExclusive,
              span.isFinite, span > LyricsXNativeDefaults.accentDurationExclusive else { return nil }
        duration = span
        factor = min(LyricsXNativeDefaults.accentFactorSaturation, span) - 1.0
    }

    func glyphPlan(index: Int, count: Int, origin p: CGPoint, wordSize: CGSize) -> GlyphPlan {
        precondition(index >= 0 && index < count)
        let step = min(LyricsXNativeDefaults.accentStaggerLimit,
                       LyricsXNativeDefaults.accentStaggerLimit * duration / Double(count))
        let startDelay = step * Double(index + 1)
        let returnDelay = startDelay + 2.0 * duration / Double(count)
        let s = CGFloat(scale)
        let dx = (wordSize.width - wordSize.width * s) * 0.5
        let dy = wordSize.height - wordSize.height * s
        let targetX = (p.x + dx + s * p.x) * 0.5
        let targetY = (p.y + dy + s * p.y) * 0.25 - CGFloat(LyricsXNativeDefaults.syllableLift)
        return GlyphPlan(
            startDelay: startDelay,
            returnDelay: returnDelay,
            target: CGPoint(x: targetX, y: targetY),
            restore: CGPoint(x: p.x, y: p.y - CGFloat(LyricsXNativeDefaults.syllableLift)),
            riseAnchor: LyricsXNativeDefaults.accentRiseAnchor,
            restoreAnchor: LyricsXNativeDefaults.accentRestoreAnchor
        )
    }
}

/// Frame-driven deterministic playback state for one iOS 27 Native emphasized word.
/// Produces exact center-based affine transforms mathematically identical to
/// `AccentPlayback.move` anchor switches `(0.5, 1.0) <-> (0.5, 0.5)`, so both
/// SDR `CALayer` and Metal `LyricsHDRRow` render identical geometry and halo.
struct LyricsXNativeAccentMotion: Sendable {
    struct GlyphInput: Equatable, Sendable {
        var rect: CGRect
        var wordLocalOrigin: CGPoint
    }

    private struct GlyphState: Sendable {
        enum Phase { case idle, rising, returning }
        var rect: CGRect
        var plan: LyricsXNativeAccent.GlyphPlan
        var anchorY: Double = 0.5
        var posX: LyricsXNativeSpring.Channel
        var posY: LyricsXNativeSpring.Channel
        var scale: LyricsXNativeSpring.Channel
        var phase: Phase = .idle

        init(input: GlyphInput, plan: LyricsXNativeAccent.GlyphPlan, spring: LyricsXNativeSpring) {
            rect = input.rect
            self.plan = plan
            let originX = Double(input.wordLocalOrigin.x)
            let originY = Double(input.wordLocalOrigin.y)
            let w = Double(input.rect.width)
            let h = Double(input.rect.height)
            posX = .init(originX + 0.5 * w, spring: spring)
            posY = .init(originY + 0.5 * h, spring: spring)
            scale = .init(1.0, spring: spring)
        }

        mutating func switchAnchor(to newAnchorY: Double) {
            guard abs(anchorY - newAnchorY) > 1e-9 else { return }
            let h = Double(rect.height)
            // Exact equivalent of `e03ba0`: preserve visual point when changing anchorPoint.
            let compensation = (newAnchorY - anchorY) * h * scale.position
            posY.shiftOrigin(by: compensation)
            anchorY = newAnchorY
        }

        mutating func enterRise(spring: LyricsXNativeSpring, targetScale: Double) {
            phase = .rising
            let w = Double(rect.width)
            let h = Double(rect.height)
            switchAnchor(to: Double(plan.riseAnchor.y))
            posX.retarget(Double(plan.target.x) + Double(plan.riseAnchor.x) * w, spring: spring)
            posY.retarget(Double(plan.target.y) + Double(plan.riseAnchor.y) * h, spring: spring)
            scale.retarget(targetScale, spring: spring)
        }

        mutating func enterReturn(spring: LyricsXNativeSpring) {
            phase = .returning
            let w = Double(rect.width)
            let h = Double(rect.height)
            switchAnchor(to: Double(plan.restoreAnchor.y))
            posX.retarget(Double(plan.restore.x) + Double(plan.restoreAnchor.x) * w, spring: spring)
            posY.retarget(Double(plan.restore.y) + Double(plan.restoreAnchor.y) * h, spring: spring)
            scale.retarget(1.0, spring: spring)
        }

        mutating func advance(_ delta: Double) {
            posX.advance(delta)
            posY.advance(delta)
            scale.advance(delta)
        }

        /// Converts `(position, scale, anchorY)` into an equivalent center-anchored `CGAffineTransform`.
        func centerTransform(wordOrigin: CGPoint) -> CGAffineTransform {
            let w = Double(rect.width)
            let h = Double(rect.height)
            let initialCenterX = Double(rect.midX - wordOrigin.x)
            let initialCenterY = Double(rect.midY - wordOrigin.y)
            let s = scale.position
            let currentCenterX = posX.position
            let currentCenterY = posY.position + (0.5 - anchorY) * h * s
            let tx = currentCenterX - initialCenterX
            let ty = currentCenterY - initialCenterY
            return CGAffineTransform(translationX: tx, y: ty).scaledBy(x: s, y: s)
        }

        var settled: Bool {
            phase == .returning && posX.arrived && posY.arrived && scale.arrived
        }
    }

    let accent: LyricsXNativeAccent
    let wordBounds: CGRect
    private var glyphs: [GlyphState]
    private var glow: LyricsXNativeSpring.Channel
    private var glowReleased = false
    private(set) var started = false
    private(set) var elapsedSinceStart = 0.0
    private(set) var active = false

    var glowOpacity: Double { max(0, min(LyricsXNativeDefaults.glowMaxOpacity, glow.position)) }
    var isSettled: Bool {
        started && glowReleased && glow.arrived && glyphs.allSatisfy(\.settled)
    }

    init(accent: LyricsXNativeAccent, wordBounds: CGRect, glyphs inputs: [GlyphInput]) {
        self.accent = accent
        self.wordBounds = wordBounds
        let rise = accent.riseSpring
        glow = .init(0, spring: rise)
        glyphs = inputs.enumerated().map { index, input in
            let plan = accent.glyphPlan(index: index, count: inputs.count, origin: input.wordLocalOrigin, wordSize: wordBounds.size)
            return GlyphState(input: input, plan: plan, spring: rise)
        }
    }

    mutating func reset() {
        started = false
        active = false
        elapsedSinceStart = 0
        glowReleased = false
        glow.snap(0)
        let rise = accent.riseSpring
        for index in glyphs.indices {
            let rect = glyphs[index].rect
            let origin = CGPoint(x: rect.minX - wordBounds.minX, y: rect.minY - wordBounds.minY)
            glyphs[index] = GlyphState(
                input: .init(rect: rect, wordLocalOrigin: origin),
                plan: glyphs[index].plan,
                spring: rise
            )
        }
    }

    /// Reconstructs mid-word state cleanly when jumping or attaching partway into a word.
    mutating func reconstruct(elapsed targetElapsed: Double) {
        reset()
        guard targetElapsed >= 0 else { return }
        var gates: [Double] = [0, accent.duration]
        for glyph in glyphs {
            gates.append(glyph.plan.startDelay)
            gates.append(glyph.plan.returnDelay)
        }
        let sorted = Array(Set(gates.filter { $0 >= 0 && $0 < targetElapsed })).sorted()
        var cursor = 0.0
        for gate in sorted {
            step(localElapsed: gate, delta: max(0, gate - cursor))
            cursor = gate
        }
        step(localElapsed: targetElapsed, delta: max(0, targetElapsed - cursor))
    }

    mutating func step(localElapsed: Double, delta: Double) {
        guard localElapsed.isFinite else { return }
        if localElapsed < 0 {
            if started { reset() }
            return
        }
        let dt = delta.isFinite ? max(0, delta) : 0
        let rise = accent.riseSpring
        if !started {
            started = true
            active = true
            elapsedSinceStart = max(0, localElapsed)
            glow.retarget(Double(accent.glowOpacity), spring: rise)
        } else {
            elapsedSinceStart = max(elapsedSinceStart + dt, localElapsed)
        }

        if !glowReleased, elapsedSinceStart >= accent.duration {
            glowReleased = true
            glow.retarget(0, spring: .lift)
        }
        glow.advance(dt)

        for index in glyphs.indices {
            let plan = glyphs[index].plan
            if glyphs[index].phase == .idle, elapsedSinceStart >= plan.startDelay {
                glyphs[index].enterRise(spring: rise, targetScale: accent.scale)
            }
            if glyphs[index].phase == .rising, elapsedSinceStart >= plan.returnDelay {
                glyphs[index].enterReturn(spring: rise)
            }
            glyphs[index].advance(dt)
        }
        if isSettled { active = false }
    }

    func stamps() -> [LyricsBlossomEmphasisPaint.Stamp] {
        glyphs.map { glyph in
            .init(rect: glyph.rect, transform: glyph.centerTransform(wordOrigin: wordBounds.origin))
        }
    }
}

/// Progressive 30pt feather mask, dynamic overshoot fractions, 0.25s finish lock,
/// backward suppression, and `-2pt` `(1,14,7)` ordinary syllable lift (`e6a100–e6c218`).
struct LyricsXNativeMask: Equatable, Sendable {
    struct Segment: Equatable, Sendable {
        var start: Double
        var end: Double
        var wordX: CGFloat
        var syllable: CGRect
        var wordLength: Int
        var text: String
        /// Supplied only at a word boundary where the next word lies on the same display row.
        var nextWordX: CGFloat?
        var range: NSRange
    }

    struct MaskChange: Equatable, Sendable {
        var x: CGFloat
        var width: CGFloat
        var duration: Double
        var fraction: CGFloat? = nil
    }

    let start: Double
    let end: Double
    let segments: [Segment]
    let width: CGFloat
    let padding: CGFloat
    var rtl = false
    var feather: CGFloat = CGFloat(LyricsXNativeDefaults.lineProgressionGradientFeather)

    // Presented linear tween state
    private(set) var currentX: CGFloat
    private(set) var currentWidth: CGFloat
    private var fromX: CGFloat
    private var toX: CGFloat
    private var fromWidth: CGFloat
    private var toWidth: CGFloat
    private var tweenElapsed: Double = 0
    private var tweenDuration: Double = 0
    private(set) var tweenActive = false

    private(set) var widthInLayer: CGFloat? = nil
    private(set) var lastIndex: Int? = nil
    private(set) var ignoreUntil = -Double.infinity
    private(set) var lastProgress = -Double.infinity

    init(start: Double, end: Double, segments: [Segment], width: CGFloat, padding: CGFloat,
         rtl: Bool = false, feather: CGFloat = CGFloat(LyricsXNativeDefaults.lineProgressionGradientFeather)) {
        self.start = start
        self.end = end
        self.segments = segments
        self.width = width
        self.padding = padding
        self.rtl = rtl
        self.feather = feather
        let initialX = rtl ? width + padding / 2 : -padding
        let initialWidth = padding
        currentX = initialX
        currentWidth = initialWidth
        fromX = initialX
        toX = initialX
        fromWidth = initialWidth
        toWidth = initialWidth
    }

    static func inset(ascent: CGFloat, descent: CGFloat, height: CGFloat) -> CGFloat {
        abs((ascent + descent) * CGFloat(LyricsXNativeDefaults.emphasizingScaleMax)
            + 2 * CGFloat(LyricsXNativeDefaults.glowRadius) - height) / 2
    }

    static func progress(previous: Double, time: Double) -> Double {
        if previous == time || (time < previous && previous - time < LyricsXNativeDefaults.backwardThreshold) {
            return previous
        }
        return time
    }

    /// Priority-ordered feather overshoot fraction (`e6a710–e6a9d0`):
    /// 1. terminal syllable -> `1.0`
    /// 2. `0 < wordLength < 3` (UTF-16) -> `0.5`
    /// 3. `hasNext && text.count < 3` (Swift grapheme cluster count) -> `0.25`
    /// 4. otherwise -> `0.12`
    static func featherFraction(terminal: Bool, wordLength: Int, text: String, hasNext: Bool) -> CGFloat {
        if terminal { return 1.0 }
        if (1...2).contains(wordLength) { return 0.5 }
        if hasNext && text.count < 3 { return 0.25 }
        return 0.12
    }

    func complete(_ duration: Double) -> MaskChange? {
        guard let last = segments.last else { return nil }
        let edge = rtl ? width : last.wordX + last.syllable.maxX
        return MaskChange(
            x: rtl ? -padding - feather : -padding,
            width: edge + padding + feather,
            duration: duration
        )
    }

    private mutating func install(_ change: MaskChange) {
        if change.duration > 0 {
            fromX = currentX
            fromWidth = currentWidth
            toX = change.x
            toWidth = change.width
            tweenElapsed = 0
            tweenDuration = change.duration
            tweenActive = true
        } else {
            currentX = change.x
            currentWidth = change.width
            fromX = change.x
            toX = change.x
            fromWidth = change.width
            toWidth = change.width
            tweenElapsed = 0
            tweenDuration = 0
            tweenActive = false
        }
    }

    mutating func advanceTween(_ delta: Double) {
        guard tweenActive, delta.isFinite, delta > 0 else { return }
        tweenElapsed += delta
        let progress = tweenDuration > 0 ? min(1.0, max(0.0, tweenElapsed / tweenDuration)) : 1.0
        currentX = fromX + (toX - fromX) * CGFloat(progress)
        currentWidth = fromWidth + (toWidth - fromWidth) * CGFloat(progress)
        if progress >= 1.0 {
            currentX = toX
            currentWidth = toWidth
            tweenActive = false
        }
    }

    mutating func finish(wall: Double, unlockFirst: Bool = true) -> MaskChange? {
        let locked = unlockFirst ? wall < ignoreUntil : wall <= ignoreUntil
        guard !locked, let target = complete(LyricsXNativeDefaults.lineFinishProgressAnimationDuration) else { return nil }
        widthInLayer = target.width
        ignoreUntil = wall + LyricsXNativeDefaults.lineFinishProgressAnimationDuration
        install(target)
        return target
    }

    /// Reconstructs exact instantaneous mask geometry at a seeked/attached time.
    mutating func reconstruct(at time: Double) {
        lastProgress = time
        ignoreUntil = -Double.infinity
        lastIndex = nil
        let t = time + LyricsXNativeDefaults.animationHeadstart
        if t < start {
            install(MaskChange(x: rtl ? width + padding / 2 : -padding, width: padding, duration: 0))
            return
        }
        if t >= end {
            if let target = complete(0) {
                widthInLayer = target.width
                install(target)
            }
            return
        }
        guard let i = segments.firstIndex(where: { $0.start <= t && t < $0.end })
            ?? segments.lastIndex(where: { $0.end <= t }) else {
            install(MaskChange(x: rtl ? width + padding / 2 : -padding, width: padding, duration: 0))
            return
        }
        let s = segments[i]
        let fraction = Self.featherFraction(
            terminal: rtl ? i == 0 : i == segments.count - 1,
            wordLength: s.wordLength,
            text: s.text,
            hasNext: i + 1 < segments.count
        )
        let targetX = rtl ? s.wordX + s.syllable.minX - feather * fraction - padding : -padding
        let edge = s.nextWordX ?? (s.wordX + s.syllable.maxX)
        let targetWidth = rtl ? width - targetX : edge + feather * fraction + padding
        if t >= s.end {
            widthInLayer = targetWidth
            lastIndex = i
            install(MaskChange(x: targetX, width: targetWidth, duration: 0, fraction: fraction))
            return
        }
        // Interpolate linearly from the previous syllable boundary into the current segment.
        let prevX: CGFloat
        let prevWidth: CGFloat
        if i > 0 {
            let prev = segments[i - 1]
            let prevEdge = prev.nextWordX ?? (prev.wordX + prev.syllable.maxX)
            prevX = rtl ? prev.wordX + prev.syllable.minX - padding : -padding
            prevWidth = rtl ? width - prevX : prevEdge + padding
        } else {
            prevX = rtl ? width + padding / 2 : -padding
            prevWidth = padding
        }
        let span = max(0.0001, s.end - s.start)
        let p = CGFloat(min(1, max(0, (t - s.start) / span)))
        currentX = prevX + (targetX - prevX) * p
        currentWidth = prevWidth + (targetWidth - prevWidth) * p
        fromX = prevX; toX = targetX
        fromWidth = prevWidth; toWidth = targetWidth
        tweenElapsed = max(0, t - s.start)
        tweenDuration = span
        tweenActive = p < 1
        widthInLayer = targetWidth
        lastIndex = i
    }

    @discardableResult
    mutating func step(time: Double, wall: Double, delta: Double = 0, unlockFirst: Bool = true) -> MaskChange? {
        advanceTween(delta)
        let filtered = Self.progress(previous: lastProgress, time: time)
        if filtered == lastProgress && lastProgress.isFinite { return nil }
        lastProgress = filtered
        let locked = unlockFirst ? wall < ignoreUntil : wall <= ignoreUntil
        guard !locked else { return nil }
        let t = filtered + LyricsXNativeDefaults.animationHeadstart
        if t < start {
            lastIndex = nil
            let change = MaskChange(
                x: rtl ? width + padding / 2 : -padding,
                width: rtl ? (widthInLayer ?? padding) : padding,
                duration: 0
            )
            install(change)
            return change
        }
        if t >= end {
            guard let target = complete(0) else { return nil }
            widthInLayer = target.width
            install(target)
            return target
        }
        guard let i = segments.firstIndex(where: { $0.start <= t && t < $0.end }), i != lastIndex else {
            return nil
        }
        lastIndex = i
        let s = segments[i]
        let fraction = Self.featherFraction(
            terminal: rtl ? i == 0 : i == segments.count - 1,
            wordLength: s.wordLength,
            text: s.text,
            hasNext: i + 1 < segments.count
        )
        let targetX = rtl ? s.wordX + s.syllable.minX - feather * fraction - padding : -padding
        let edge = s.nextWordX ?? (s.wordX + s.syllable.maxX)
        let targetWidth = rtl ? width - targetX : edge + feather * fraction + padding
        widthInLayer = targetWidth
        let change = MaskChange(x: targetX, width: targetWidth, duration: max(0, s.end - s.start), fraction: fraction)
        install(change)
        return change
    }

    /// Converts the presented mask frame into the local gradient start edge expected by `AMLLNativeRow.applyMask`.
    func localEdge(for pieceRect: CGRect) -> Double {
        if rtl {
            return Double(pieceRect.maxX - (currentX + feather))
        }
        return Double((currentX + currentWidth - feather) - pieceRect.minX)
    }
}

/// Engine-owned store for iOS 27 Native row masks, syllable `-2pt` lift springs, and crossfade fallback.
/// Survives UIView recycling and keeps advancing catch-ups across frames.
final class LyricsXNativeMaskStore {
    struct RowLayout: Equatable, Sendable {
        struct Group: Equatable, Sendable {
            var start: Double
            var end: Double
            var width: CGFloat
            var padding: CGFloat
            var rtl: Bool
            var segments: [LyricsXNativeMask.Segment]
        }

        struct Syllable: Equatable, Sendable {
            var start: Double
            var end: Double
            var range: NSRange
        }

        let identity = UUID()
        var groups: [Group]
        var placements: [NSRange: Int]
        var syllables: [Syllable]
        var isTransliteration: Bool
        var isCrossfade: Bool

        func equivalent(to other: Self) -> Bool {
            groups == other.groups && placements == other.placements
                && syllables == other.syllables && isTransliteration == other.isTransliteration
                && isCrossfade == other.isCrossfade
        }
    }

    struct Sample: Equatable, Sendable {
        var masks: [LyricsXNativeMask]
        var placements: [NSRange: Int]
        var syllableLifts: [NSRange: Double]
        var crossfadeAlpha: Double?

        func window(for range: NSRange, rect: CGRect) -> (edge: Double, feather: Double)? {
            guard let groupIndex = placements[range], masks.indices.contains(groupIndex) else { return nil }
            let mask = masks[groupIndex]
            return (mask.localEdge(for: rect), Double(mask.feather))
        }

        func lift(for range: NSRange) -> Double {
            syllableLifts[range] ?? 0
        }
    }

    struct Frame {
        var time: Double
        var wall: Double
        var delta: Double
        var playing: Bool
        var revision: Int
        var offset: Double = 0
        var draftTime: Double? = nil
        var rebase = false
        var frozen = false
        var catchUpRows: Set<Int> = []
    }

    private struct Entry {
        var layout: RowLayout
        var masks: [LyricsXNativeMask]
        var lifts: [LyricsXNativeSpring.Channel]
        var liftTargets: [Bool]
        var row: Int
        var crossfadeAlpha: Double?
        var lastClock = -Double.infinity
    }

    private var entries: [String: Entry] = [:]

    func discardRun(_ key: String) { entries.removeValue(forKey: key) }
    private var frame: Frame?
    private var pendingCatchUp: [Int: Double] = [:]
    private(set) var finishCount = 0

    var active: Bool {
        entries.values.contains { entry in
            entry.masks.contains(where: \.tweenActive) || entry.lifts.contains { !$0.arrived }
        }
    }

    func isTailCatchUpActive(key: String) -> Bool {
        guard let entry = entries[key], let wall = frame?.wall else { return false }
        return entry.masks.contains { $0.tweenActive && wall < $0.ignoreUntil }
    }

    func reset() {
        entries.removeAll()
        frame = nil
        pendingCatchUp.removeAll()
        finishCount = 0
    }

    func beginFrame(_ next: Frame) {
        let rebuild = next.rebase || frame == nil || frame?.revision != next.revision || frame?.offset != next.offset
            || (frame?.draftTime != nil && next.draftTime == nil)
        frame = next
        if rebuild || next.draftTime != nil {
            pendingCatchUp.removeAll()
        }
        for key in Array(entries.keys) {
            guard var entry = entries.removeValue(forKey: key) else { continue }
            update(&entry, rebuild: rebuild)
            entries[key] = entry
        }
        if !next.catchUpRows.isEmpty {
            applyCatchUp(rows: next.catchUpRows, wall: next.wall)
        }
    }

    func applyCatchUp(rows: Set<Int>, wall: Double) {
        guard !rows.isEmpty else { return }
        var unmatched = rows
        for key in Array(entries.keys) {
            guard var entry = entries[key], rows.contains(entry.row), !entry.layout.isCrossfade else { continue }
            unmatched.remove(entry.row)
            var fired = false
            for index in entry.masks.indices {
                if entry.masks[index].finish(wall: wall) != nil { fired = true }
            }
            if fired { finishCount += 1 }
            entries[key] = entry
        }
        for row in unmatched {
            pendingCatchUp[row] = wall
        }
    }

    func sample(key: String, row: Int, layout: RowLayout) -> Sample {
        if var entry = entries[key], entry.layout.identity == layout.identity || entry.layout.equivalent(to: layout) {
            entry.layout = layout
            entries[key] = entry
            return buildSample(for: entry)
        }
        let masks = layout.groups.map {
            LyricsXNativeMask(start: $0.start, end: $0.end, segments: $0.segments, width: $0.width, padding: $0.padding, rtl: $0.rtl)
        }
        let lifts = layout.syllables.map { _ in LyricsXNativeSpring.Channel(0, spring: .lift) }
        var entry = Entry(
            layout: layout,
            masks: masks,
            lifts: lifts,
            liftTargets: Array(repeating: false, count: lifts.count),
            row: row,
            crossfadeAlpha: layout.isCrossfade ? 0 : nil
        )
        update(&entry, rebuild: true)
        if let catchUpWall = pendingCatchUp.removeValue(forKey: row), !layout.isCrossfade {
            var fired = false
            for index in entry.masks.indices {
                if entry.masks[index].finish(wall: catchUpWall) != nil { fired = true }
            }
            if fired { finishCount += 1 }
        }
        entries[key] = entry
        return buildSample(for: entry)
    }

    private func update(_ entry: inout Entry, rebuild: Bool) {
        guard let frame else { return }
        let mediaTime = frame.draftTime ?? frame.time
        let filtered = rebuild || frame.draftTime != nil
            ? mediaTime
            : LyricsXNativeMask.progress(previous: entry.lastClock, time: mediaTime)
        let didRewind = !rebuild && frame.draftTime == nil && filtered < entry.lastClock
        entry.lastClock = filtered
        let clock = filtered + LyricsXNativeDefaults.animationHeadstart

        if entry.layout.isCrossfade {
            if let first = entry.layout.syllables.first, let last = entry.layout.syllables.last {
                let span = max(0.0001, last.end - first.start)
                let p = min(1, max(0, (clock - first.start) / span))
                // Ease-in-out cubic smoothstep for crossfade fallback
                entry.crossfadeAlpha = p * p * (3 - 2 * p)
            } else {
                entry.crossfadeAlpha = nil
            }
        } else {
            for index in entry.masks.indices {
                if rebuild || frame.draftTime != nil || didRewind {
                    entry.masks[index].reconstruct(at: filtered)
                } else if frame.frozen {
                    entry.masks[index].advanceTween(frame.delta)
                } else if frame.playing {
                    _ = entry.masks[index].step(time: filtered, wall: frame.wall, delta: frame.delta)
                }
            }
        }

        if !entry.layout.isTransliteration {
            let dt = (frame.playing || frame.draftTime != nil) ? frame.delta : 0
            for index in entry.layout.syllables.indices {
                let active = clock >= entry.layout.syllables[index].start
                let targetY = active ? -LyricsXNativeDefaults.syllableLift : 0.0
                if rebuild {
                    entry.liftTargets[index] = active
                    entry.lifts[index].snap(targetY)
                } else {
                    if entry.liftTargets[index] != active {
                        entry.liftTargets[index] = active
                        entry.lifts[index].retarget(targetY, spring: .lift)
                    }
                    entry.lifts[index].advance(dt)
                }
            }
        }
    }

    private func buildSample(for entry: Entry) -> Sample {
        var liftMap: [NSRange: Double] = [:]
        liftMap.reserveCapacity(entry.layout.syllables.count)
        for index in entry.layout.syllables.indices {
            liftMap[entry.layout.syllables[index].range] = entry.lifts[index].position
        }
        return Sample(
            masks: entry.masks,
            placements: entry.layout.placements,
            syllableLifts: liftMap,
            crossfadeAlpha: entry.crossfadeAlpha
        )
    }
}

/// Interlude 3-dot timing model reconstructed from `e91ec0` / `e929f4`.
enum LyricsXNativeInterlude {
    struct Timing: Equatable, Sendable {
        var first: Double
        var interval: Double
        var halfCycle: Double?
        var width: Double
    }

    static func dotTiming(start: Double, end: Double) -> Timing {
        let t = end - start - 1.8
        let count = LyricsXNativeDefaults.instrumentalBreakCountdownDotCount
        let cycles = floor(t / 4.0)
        let halfCycle: Double? = cycles > 0 ? t / (2.0 * cycles) : nil
        let width = Double(count) * LyricsXNativeDefaults.instrumentalBreakDotLength
            + Double(count - 1) * LyricsXNativeDefaults.instrumentalBreakDotMargin
        return Timing(
            first: start + 1.0,
            interval: (t - 1.0) / Double(count),
            halfCycle: halfCycle,
            width: width
        )
    }

    static func presentation(time: TimeInterval, start: TimeInterval, end: TimeInterval,
                             playing: Bool) -> AMLLInterludePresentation? {
        _ = playing
        guard time >= start, time <= end, end > start else { return nil }
        let timing = dotTiming(start: start, end: end)
        let total = end - start
        let elapsed = time - start
        let remaining = end - time

        // Smooth fade-in (0.5s) and fade-out (0.35s) around the native countdown window.
        let fadeIn = min(1.0, max(0.0, elapsed / 0.5))
        let fadeOut = min(1.0, max(0.0, remaining / 0.35))
        let envelope = min(fadeIn, fadeOut)

        let breathe: Double
        if let halfCycle = timing.halfCycle, halfCycle > 0 {
            breathe = 1.0 + 0.08 * sin(Double.pi * max(0, elapsed - 1.0) / halfCycle)
        } else {
            breathe = 1.0
        }
        let scale = max(0.0, breathe * (0.85 + 0.15 * envelope))

        let count = LyricsXNativeDefaults.instrumentalBreakCountdownDotCount
        let step = max(0.001, timing.interval > 0 ? timing.interval : total / Double(count))
        var dotOpacities: [Double] = []
        dotOpacities.reserveCapacity(count)
        for index in 0 ..< count {
            let dotStart = timing.first + Double(index) * step
            let progress = min(1.0, max(0.0, (time - dotStart) / step))
            let alpha = envelope * (0.25 + 0.75 * progress)
            dotOpacities.append(min(1.0, max(0.0, alpha)))
        }
        return AMLLInterludePresentation(scale: scale, dotOpacities: dotOpacities)
    }
}

/// Builds iOS 27 Native UTF-16 word groups and mask segments directly from `AMLLCoreTextLayout`.
enum LyricsXNativeLayoutBuilder {
    struct AccentUnit: Sendable {
        var text: String
        var start: Double
        var end: Double
        var utf16Length: Int
        var range: NSRange
        var bounds: CGRect
        var rtl: Bool
        var glyphs: [Glyph]

        struct Glyph: Sendable {
            var range: NSRange
            var rect: CGRect
        }
    }

    private struct WordPart {
        var text: String
        var atomIndices: [Int]
        var rangeStart: Int
        var rangeEnd: Int
        var start: Double
        var end: Double
    }

    /// Merges adjacent timed syllables into UTF-16 word groups (splitting on spaces / hyphens).
    @MainActor
    static func wordGroups(in layout: AMLLCoreTextLayout, line: LyricLine) -> [AccentUnit] {
        guard line.precision == .word else { return [] }
        let byAtom = Dictionary(grouping: layout.characterFragments, by: \.wordIndex)
        let wordBoxes = Dictionary(grouping: layout.fragments, by: \.wordIndex)
        let atoms = layout.sourceAtoms
        var parts: [WordPart] = []
        var units: [AccentUnit] = []

        func flush() {
            guard !parts.isEmpty, let first = parts.first, let last = parts.last else {
                parts.removeAll(keepingCapacity: true)
                return
            }
            let text = parts.map(\.text).joined()
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let span = last.end - first.start
            guard !trimmed.isEmpty, span.isFinite, span > 0 else {
                parts.removeAll(keepingCapacity: true)
                return
            }
            let range = NSRange(location: first.rangeStart, length: last.rangeEnd - first.rangeStart)
            let atomSet = Set(parts.flatMap(\.atomIndices)).sorted()
            let boxes = atomSet.flatMap { wordBoxes[$0] ?? [] }.filter {
                $0.rect.width > 0 && NSIntersectionRange(range, $0.range).length > 0
            }
            guard let anchor = boxes.first,
                  boxes.allSatisfy({ abs($0.rect.minY - anchor.rect.minY) < 0.5 && $0.rtl == anchor.rtl }) else {
                parts.removeAll(keepingCapacity: true)
                return
            }
            let shaped = atomSet.flatMap { byAtom[$0] ?? [] }.sorted { $0.range.location < $1.range.location }
            let visible = shaped.filter {
                $0.rect.width > 0 && $0.rect.height > 0 && NSIntersectionRange(range, $0.range) == $0.range
            }
            guard !visible.isEmpty else {
                parts.removeAll(keepingCapacity: true)
                return
            }
            let bounds = visible.reduce(CGRect.null) { $0.union($1.rect) }
            let glyphs = visible.map { AccentUnit.Glyph(range: $0.range, rect: $0.rect) }
            units.append(AccentUnit(
                text: trimmed,
                start: first.start,
                end: last.end,
                utf16Length: trimmed.utf16.count,
                range: range,
                bounds: bounds,
                rtl: anchor.rtl,
                glyphs: glyphs
            ))
            parts.removeAll(keepingCapacity: true)
        }

        var offset = 0
        for (index, atom) in atoms.enumerated() {
            let word = atom.word
            let startOffset = offset
            offset += word.text.utf16.count
            guard !word.text.isEmpty else { continue }
            let collapsed = word.text.replacingOccurrences(of: #"[\x09-\x0D\x20]+"#, with: " ", options: .regularExpression)
            if collapsed == " " {
                flush()
                continue
            }
            guard word.start.isFinite, word.end.isFinite, word.end > word.start else {
                flush()
                continue
            }
            if collapsed.dropLast().contains(" ") {
                flush()
                parts.append(WordPart(text: collapsed, atomIndices: [index], rangeStart: startOffset, rangeEnd: offset,
                                      start: word.start, end: word.end))
                flush()
                continue
            }
            parts.append(WordPart(text: collapsed, atomIndices: [index], rangeStart: startOffset, rangeEnd: offset,
                                  start: word.start, end: word.end))
            if collapsed.hasSuffix(" ") || collapsed.hasSuffix("-") {
                flush()
            }
        }
        flush()
        return units
    }

    @MainActor
    static func maskLayout(in layout: AMLLCoreTextLayout, line: LyricLine, isTransliteration: Bool) -> LyricsXNativeMaskStore.RowLayout {
        let sortedFragments = layout.fragments.filter { $0.rect.width > 0 }.sorted { $0.range.location < $1.range.location }
        let nsText = layout.sourceAtoms.map(\.word.text).joined() as NSString
        let groups = wordGroups(in: layout, line: line)

        func wordMeta(for range: NSRange) -> (wordLength: Int, wordEndLocation: Int)? {
            if let match = groups.first(where: { NSIntersectionRange($0.range, range).length > 0 }) {
                return (match.utf16Length, NSMaxRange(match.range))
            }
            return nil
        }

        // Group fragments by visual row (`minY`) and bidi direction (`rtl`).
        var rowBuckets: [[AMLLCoreTextLayout.WordFragment]] = []
        for fragment in sortedFragments {
            if let lastRow = rowBuckets.last, let first = lastRow.first,
               abs(first.rect.minY - fragment.rect.minY) < 0.5 && first.rtl == fragment.rtl {
                rowBuckets[rowBuckets.count - 1].append(fragment)
            } else {
                rowBuckets.append([fragment])
            }
        }

        let ascent = layout.font.ascender
        let descent = abs(layout.font.descender)
        var maskGroups: [LyricsXNativeMaskStore.RowLayout.Group] = []
        var placements: [NSRange: Int] = [:]
        var syllables: [LyricsXNativeMaskStore.RowLayout.Syllable] = []

        for bucket in rowBuckets {
            guard let first = bucket.first else { continue }
            let rtl = first.rtl
            let rowBounds = bucket.reduce(CGRect.null) { $0.union($1.rect) }
            let rowHeight = max(1, rowBounds.height)
            let padding = LyricsXNativeMask.inset(ascent: ascent, descent: descent, height: rowHeight)
            let ordered = bucket.sorted { $0.range.location < $1.range.location }

            var segments: [LyricsXNativeMask.Segment] = []
            var groupStart = Double.infinity
            var groupEnd = -Double.infinity
            for (idx, fragment) in ordered.enumerated() {
                guard layout.sourceAtoms.indices.contains(fragment.wordIndex) else { continue }
                let atom = layout.sourceAtoms[fragment.wordIndex]
                let source = line.words.indices.contains(atom.sourceWordIndex) ? line.words[atom.sourceWordIndex] : atom.word
                guard source.start.isFinite, source.end.isFinite, source.end >= source.start else { continue }
                groupStart = min(groupStart, source.start)
                groupEnd = max(groupEnd, source.end)

                let text = NSMaxRange(fragment.range) <= nsText.length ? nsText.substring(with: fragment.range) : source.text
                let meta = wordMeta(for: fragment.range)
                let wordLength = meta?.wordLength ?? text.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count
                let isWordEnd = meta.map { NSMaxRange(fragment.range) >= $0.wordEndLocation } ?? true
                let nextWordX: CGFloat? = if isWordEnd, idx + 1 < ordered.count {
                    ordered[idx + 1].rect.minX
                } else {
                    nil
                }

                let localSyllable = CGRect(x: 0, y: fragment.rect.minY, width: fragment.rect.width, height: fragment.rect.height)
                segments.append(LyricsXNativeMask.Segment(
                    start: source.start,
                    end: source.end,
                    wordX: fragment.rect.minX,
                    syllable: localSyllable,
                    wordLength: wordLength,
                    text: text,
                    nextWordX: nextWordX,
                    range: fragment.range
                ))
                placements[fragment.range] = maskGroups.count
                syllables.append(.init(start: source.start, end: source.end, range: fragment.range))
            }
            guard !segments.isEmpty, groupStart.isFinite, groupEnd.isFinite else { continue }
            maskGroups.append(LyricsXNativeMaskStore.RowLayout.Group(
                start: groupStart,
                end: groupEnd,
                width: max(layout.size.width, rowBounds.maxX),
                padding: padding,
                rtl: rtl,
                segments: segments
            ))
        }

        // Map character fragments onto their owning row group and syllable timing.
        for charFragment in layout.characterFragments where charFragment.rect.width > 0 {
            if let owner = sortedFragments.first(where: {
                $0.range.location <= charFragment.range.location && NSMaxRange(charFragment.range) <= NSMaxRange($0.range)
            }), let groupIndex = placements[owner.range] {
                placements[charFragment.range] = groupIndex
            }
            if layout.sourceAtoms.indices.contains(charFragment.wordIndex) {
                let word = layout.sourceAtoms[charFragment.wordIndex].word
                if word.start.isFinite, word.end.isFinite {
                    syllables.append(.init(start: word.start, end: word.end, range: charFragment.range))
                }
            }
        }

        let isCrossfade = line.precision != .word || maskGroups.isEmpty
        return LyricsXNativeMaskStore.RowLayout(
            groups: maskGroups,
            placements: placements,
            syllables: syllables,
            isTransliteration: isTransliteration,
            isCrossfade: isCrossfade
        )
    }
}

/// Semantic reconstruction of iOS 27.0 (24A437) `LineBlur` (`ed1fd0`–`ed9a88`, `e9e274`–`e9e2fc`).
enum LyricsXNativeLineBlur {
    struct Row: Equatable, Sendable {
        let index: Int
        let frame: CGRect
        var songwriters: Bool = false
    }

    struct Write: Equatable, Sendable {
        let index: Int
        let radius: Double
        let animated: Bool
        var duration: Double { animated ? LyricsXNativeDefaults.blurDuration : 0 }
    }

    static let controlPoints: [Float] = [0.33, 0, 0.2, 0.1]

    /// `ed96a4`: array is indexed by lineIndex, not flattened display fragments.
    static func candidates(_ rows: [Row], viewport: CGRect, selected: [Int]) -> [Row] {
        let anchor = selected.first ?? 0
        guard rows.indices.contains(anchor) else { return [] }
        var found: [Row] = []
        for i in stride(from: anchor, through: 0, by: -1) {
            guard rows[i].frame.intersects(viewport) else { break }
            found.append(rows[i])
        }
        for i in (anchor + 1) ..< rows.count {
            guard rows[i].frame.intersects(viewport) else { break }
            found.append(rows[i])
        }
        found.sort { $0.index < $1.index }
        if selected.isEmpty && !found.isEmpty { found.removeFirst() }
        return found
    }

    /// `ed24c4`..`ed2b18`: `first` and `last` preserve selection order.
    static func target(_ row: Row, ordinal: Int, selected: [Int]) -> Double {
        guard let first = selected.first, let last = selected.last else {
            return min(LyricsXNativeDefaults.blurMax, Double(ordinal + 3))
        }
        let i = row.index
        if row.songwriters && i == last + 1 { return 0 }
        if i > last { return min(LyricsXNativeDefaults.blurMax, Double(i - last + 1)) }
        return i < first ? LyricsXNativeDefaults.blurExitRemove : 0
    }

    struct State: Equatable, Sendable {
        private(set) var blurred: [Int: Double] = [:]

        mutating func apply(_ i: Int, _ raw: Double, animated: Bool) -> Write? {
            let value = min(LyricsXNativeDefaults.blurMax, raw)
            guard blurred[i, default: 0] != value else { return nil }
            if value == 0 {
                blurred.removeValue(forKey: i)
            } else {
                blurred[i] = value
            }
            return Write(index: i, radius: value, animated: animated)
        }

        mutating func update(rows: [Row], viewport: CGRect, selected: [Int],
                             supplied: [Row]? = nil, hasDelegate: Bool = true,
                             enabled: Bool = true, increasedContrast: Bool = false,
                             mode: Int = 0) -> [Write] {
            guard hasDelegate else { return [] }
            guard enabled && !increasedContrast else {
                let changes = blurred.keys.sorted().map { Write(index: $0, radius: 0, animated: false) }
                blurred.removeAll()
                return changes
            }
            guard mode != 1 else { return [] }
            let visible = supplied ?? LyricsXNativeLineBlur.candidates(rows, viewport: viewport, selected: selected)
            var stale = Set(blurred.keys)
            var changes: [Write] = []
            for (k, row) in visible.enumerated() {
                stale.remove(row.index)
                if let w = apply(row.index, LyricsXNativeLineBlur.target(row, ordinal: k, selected: selected), animated: true) {
                    changes.append(w)
                }
            }
            for i in stale.sorted() {
                if let w = apply(i, 0, animated: false) { changes.append(w) }
            }
            return changes
        }

        /// `ee0a4c` and `ed93d4` are separate from the batch update.
        mutating func selectionEvent(index: Int, removed: Bool, canBlur: Bool) -> Write? {
            if removed && !canBlur { return nil }
            return apply(index, removed ? LyricsXNativeDefaults.blurExitRemove : 0, animated: true)
        }
    }
}

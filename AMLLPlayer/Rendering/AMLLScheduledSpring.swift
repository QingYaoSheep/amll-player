import Foundation

/// Production scheduling around the pinned analytic solver. Delays are absolute
/// deadlines, so repeated layout and frame loss cannot postpone a queued row.
/// AMLLSourceSpring remains unchanged for source-parity tests.
struct AMLLScheduledSpring: Sendable {
    struct Schedule: Codable, Equatable, Sendable {
        var revision: Int
        var target: Double
        var scheduledAt: Double?
        var startedAt: Double?
    }

    private var spring: LyricsAnimationSpring
    private var parameters = AMLLSourceSpring.Parameters()
    private var time = 0.0
    private struct Pending: Sendable {
        var start: Double
        var target: Double
        var blossom: AMLLBlossomRowCommand? = nil
    }
    private var pending: Pending?
    private var sourceDeadline: Double?
    private var sourceCurve: (from: Double, velocity: Double, start: Double, parameters: AMLLSpringParameters)?
    private(set) var commandGeneration = 0
    private(set) var schedule: Schedule

    init(_ value: Double = 0) {
        spring = LyricsAnimationSpring(value)
        schedule = .init(revision: 0, target: value)
    }

    var position: Double {
        sourceCurve.map { sourceSample($0).position } ?? spring.position
    }

    var target: Double {
        schedule.target
    }

    var velocity: Double { sourceCurve.map { sourceSample($0).velocity } ?? spring.velocity }
    var requireAccelerationAtRest: Bool {
        get { spring.requireAccelerationAtRest }
        set { spring.requireAccelerationAtRest = newValue }
    }

    mutating func selectStyle(_ style: LyricsAnimationStyle) {
        if style != spring.style { materializeSourceCurve() }
        spring.selectStyle(style)
    }

    mutating func resume(position: Double, velocity: Double, at time: Double) {
        materializeSourceCurve()
        if pending?.blossom != nil {
            pending = nil
            commandGeneration &+= 1
        }
        let resumedTarget = pending == nil ? target : spring.target
        spring.resume(position: position, velocity: velocity, target: resumedTarget)
        self.time = time
        if pending == nil, position != target { schedule.startedAt = time }
    }

    var arrived: Bool {
        pending == nil && sourceCurve == nil && spring.arrived
    }

    mutating func setPosition(_ value: Double, at time: Double = 0) {
        // Rebuild instead of using the source's setPosition, which deliberately
        // retains queued targets. Direct positioning cancels production work.
        let style = spring.style
        let requireAccelerationAtRest = spring.requireAccelerationAtRest
        spring = LyricsAnimationSpring(value)
        spring.selectStyle(style)
        spring.requireAccelerationAtRest = requireAccelerationAtRest
        spring.updateParameters(parameters)
        self.time = time
        pending = nil
        sourceCurve = nil
        sourceDeadline = nil
        commandGeneration &+= 1
        schedule = .init(revision: schedule.revision, target: value)
    }

    mutating func updateParameters(_ value: AMLLSourceSpring.Parameters) {
        var merged = parameters
        merged.merge(value)
        guard merged != parameters else { return }
        parameters = merged
        spring.updateParameters(merged)
    }

    /// Remove a queued wait while retaining the current position and velocity.
    /// Used by Blossom's pause path; this never snaps an in-progress movement.
    @discardableResult
    mutating func clearPendingDelay(at time: Double) -> Bool {
        guard time.isFinite, time >= self.time, let queued = pending, queued.start > time else { return false }
        pending?.start = time
        schedule.scheduledAt = min(queued.start, time)
        advance(to: time)
        return true
    }

    mutating func setTarget(_ value: Double, startTime: Double, at time: Double, revision: Int) {
        guard value.isFinite, startTime.isFinite, time.isFinite else { return }
        guard value != schedule.target else { return }
        advance(to: time)
        materializeSourceCurve()
        let start: Double = if let pending {
            min(pending.start, max(time, startTime))
        } else if !spring.arrived {
            // A moving row retains velocity and never waits a second time.
            time
        } else {
            max(time, startTime)
        }
        schedule = .init(revision: revision, target: value, scheduledAt: start)
        pending = Pending(start: start, target: value)
        advance(to: time)
    }

    /// Installs only accepted row commands. The old curve keeps its descriptor
    /// through the wait; the new one begins at the presented value.
    @discardableResult
    mutating func installBlossom(_ command: AMLLBlossomRowCommand, at time: Double,
                                 revision: Int, tolerance: Double) -> Int? {
        guard command.target.isFinite, time.isFinite,
              command.force || abs(command.target - target) > tolerance else { return nil }
        advance(to: time)
        let start = time + max(0, command.wait)
        schedule = .init(revision: revision, target: command.target, scheduledAt: start)
        pending = Pending(start: start, target: command.target, blossom: command)
        commandGeneration &+= 1
        advance(to: time)
        return commandGeneration
    }

    mutating func advance(to end: Double) {
        guard end.isFinite, end >= time else { return }
        if let queued = pending, queued.start <= end {
            let boundary = queued.blossom?.timed == false ? end : max(time, queued.start)
            advanceCurve(to: boundary)
            pending = nil
            schedule.startedAt = boundary
            if let command = queued.blossom {
                let presented = position
                let springParameters = command.resolvedParameters
                let speed = command.timed ? 0 : velocity
                spring.resume(position: presented, velocity: speed, target: command.target)
                sourceCurve = (presented, speed, boundary, springParameters)
                sourceDeadline = command.deadline.map { boundary + $0 }
            } else {
                materializeSourceCurve()
                spring.setTarget(queued.target)
            }
        }
        advanceCurve(to: end)
    }

    private func sourceSample(_ curve: (from: Double, velocity: Double, start: Double, parameters: AMLLSpringParameters))
        -> (position: Double, velocity: Double) {
        LyricsBlossomSpring.sample(from: curve.from, to: spring.target, velocity: curve.velocity,
                                   time: time - curve.start, parameters: curve.parameters)
    }

    private mutating func advanceCurve(to end: Double) {
        let dt = end - time
        time = end
        if let curve = sourceCurve {
            guard dt > 0 else { return }
            let value = sourceSample(curve)
            let p = curve.parameters
            let k = p.stiffness / p.mass
            let acceleration = k * (spring.target - value.position) - min(p.damping / p.mass, 2 * sqrt(k)) * value.velocity
            let settled = abs(value.position - spring.target) < 0.01 && value.velocity < 0.01 && acceleration < 0.01
            if sourceDeadline.map({ $0 - end < 1e-12 }) ?? settled {
                spring.resume(position: spring.target, velocity: 0, target: spring.target)
                sourceCurve = nil
                sourceDeadline = nil
            }
        } else {
            spring.update(dt)
        }
    }

    private mutating func materializeSourceCurve() {
        guard let curve = sourceCurve else { return }
        let presented = sourceSample(curve)
        spring.resume(position: presented.position, velocity: presented.velocity, target: spring.target)
        sourceCurve = nil
        sourceDeadline = nil
    }
}

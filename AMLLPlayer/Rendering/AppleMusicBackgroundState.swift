import Foundation

struct AppleMusicBackgroundConfiguration: Codable, Equatable, Sendable {
    init() {}

    var rotation = 1.0, flow = 1.0, distortion = 1.0
    var blur = 1.0, saturation = 1.0, contrast = 1.0
    // Optional storage keeps configurations exported before the brightness control decodable.
    private var brightnessMultiplier: Double?
    var brightness: Double {
        get { brightnessMultiplier ?? 1 }
        set { brightnessMultiplier = newValue == 1 ? nil : newValue }
    }
    // Absent in v2 exports. Keep the default encoding unchanged.
    private var refined: Bool?
    var usesRefinedColors: Bool {
        get { refined ?? false }
        set { refined = newValue ? true : nil }
    }
    var enabled = true
    var strength = 1.0, low = 1.0, mid = 1.0, high = 1.0
    var period = 4.0, amplitude = 0.0, transition = 1.0

    func validated() -> Self {
        var copy = self
        func limit(_ key: WritableKeyPath<Self, Double>, _ minValue: Double, _ maxValue: Double) {
            let x = self[keyPath: key]
            copy[keyPath: key] = x.isFinite ? min(maxValue, max(minValue, x)) : Self()[keyPath: key]
        }
        limit(\.rotation, 0, 3)
        limit(\.flow, 0, 3)
        limit(\.distortion, 0, 1.5)
        limit(\.blur, 0, 2)
        limit(\.saturation, 0, 2)
        limit(\.contrast, 0.5, 1.5)
        limit(\.brightness, 0, 2)
        limit(\.strength, 0, 1)
        limit(\.low, 0, 2)
        limit(\.mid, 0, 2)
        limit(\.high, 0, 2)
        limit(\.period, 2, 10)
        limit(\.amplitude, 0, 0.1)
        limit(\.transition, 0.25, 3)
        return copy
    }

    // Preserve the previous ratio through a stop/resume from the quick controls.
    var stoppedRotation: Double?
    var stoppedFlow: Double?

    var speed: Double {
        get { max(rotation, flow) }
        set {
            let old = speed
            if old > 0 {
                stoppedRotation = rotation / old
                stoppedFlow = flow / old
            }
            rotation = (stoppedRotation ?? 1) * newValue
            flow = (stoppedFlow ?? 1) * newValue
        }
    }
}

struct AppleBackgroundFrame {
    var time = 0.0, grid = 0.0, breathing = 0.0
    var phase = 0.5, zoom = 1.0, contrast = 1.0, saturation = 2.0
    var blur = 80.0, blend = 1.0, lyric = 0.0
    private(set) var refinement = 0.0
    private(set) var pulse = SIMD2<Double>.zero
    private var refinementStart = 0.0, refinementGoal = 0.0, refinementElapsed = 300.0
    private var initialized = false

    private mutating func updateRefinement(_ enabled: Bool, dt: Double) {
        let goal = enabled ? 1.0 : 0.0
        if !initialized {
            refinement = goal
            refinementGoal = goal
            initialized = true
        }
        if goal != refinementGoal {
            refinementStart = refinement
            refinementGoal = goal
            refinementElapsed = 0
        }
        guard refinementElapsed < 300 else { return }
        refinementElapsed = min(300, refinementElapsed + dt)
        let t = refinementElapsed / 300
        refinement = refinementStart + (goal - refinementStart) * t * t * (3 - 2*t)
        if refinementElapsed >= 300 - 1e-8 { refinementElapsed = 300; refinement = goal }
    }

    private var target = 0.0, origin = 0.0, elapsed = 400.0
    private var gain = 0.0, audioMix = 0.0
    private var previous = SIMD3<Double>.zero

    mutating func resetAudio() {
        audioMix = 0
        previous = .zero
    }

    static func ease(_ progress: Double) -> Double {
        var t = progress
        for _ in 0..<8 {
            let error = t * (1.26 + t * (-0.78 + 0.52 * t)) - progress
            t -= error / (1.26 - 1.56*t + 1.56*t*t)
        }
        return t*t*(3-2*t)
    }

    mutating func advance(ms: Double, size: CGSize, settings c: AppleMusicBackgroundConfiguration,
                          visible: Bool, playing: Bool, reduced: Bool, bands: SIMD3<Double>?) {
        let dt = ms > 0 ? min(100,ms) : 16.667
        updateRefinement(c.usesRefinedColors, dt: dt)
        let wide = size.width >= 1.3 * size.height
        let delta = dt * (reduced ? 0.05 : 0.13) * (wide ? 1 : 0.7)
        time += delta * c.rotation
        grid += delta * c.flow
        let q = acos(sin(grid * 0.0015 * (wide ? 1 : 0.5) * Double.pi)) / Double.pi
        phase = q*q*(3-2*q)
        if visible != (target == 1) {
            origin = lyric
            target = visible ? 1 : 0
            elapsed = 0
        }
        elapsed = min(400,elapsed + dt)
        lyric = origin + (target-origin) * Self.ease(elapsed/400)
        blend += (1-blend) * min(1,dt*c.transition/300)
        let narrow = size.width > 1024 || size.height > 1200
        let goal: Double = wide ? (visible ? 60 : 100) : (visible ? (narrow ? 47.5 : 42.5) : 80)
        func approach(_ x: Double, _ end: Double, _ step: Double) -> Double {
            x + max(-step,min(step,end-x))
        }
        blur = approach(blur,goal,0.5*dt/16.667)
        let live = playing && c.enabled && !reduced
        gain = approach(gain,live ? target : 0,dt/400)
        if let bands {
            if previous == .zero && breathing == 0 { audioMix = 1 }
            previous = bands
        }
        if live && visible {
            audioMix = approach(audioMix,bands == nil ? 0 : 1,dt/300)
            breathing += dt / (1000*c.period)
        }
        let l = min(1,previous.x*c.low)*gain
        let m = min(1,previous.y*c.mid)*gain
        let h = min(1,previous.z*c.high)*gain
        let breath = (1-cos(2 * Double.pi * breathing))*0.5*c.amplitude*gain
        let mixed = 0.9*l + 0.1*m
        let intensity = live ? c.strength : 0
        pulse = SIMD2(l, m) * (intensity * audioMix)
        zoom = (1 + intensity*(audioMix*0.33*mixed*mixed + (1-audioMix)*breath)) * (1+0.25*(1-lyric))
        contrast = c.contrast + intensity*audioMix*l*0.076
        saturation = c.saturation * (2 + (1-lyric)*0.5 + intensity*audioMix*h*0.166)
    }
}

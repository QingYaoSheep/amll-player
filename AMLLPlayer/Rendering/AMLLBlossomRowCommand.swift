import Foundation

/// Pane command consumed by one presented row channel. Times are wall-clock seconds.
struct AMLLBlossomRowCommand: Sendable {
    var target: Double
    var wait: Double = 0
    var parameters: AMLLSpringParameters
    var duration: Double? = nil
    var force = false
    var timed = true

    var deadline: Double? {
        guard timed else { return nil }
        if let duration { return duration == 0 ? 0.2 : max(0, duration) }
        return Self.settlingTime(parameters)
    }

    var resolvedParameters: AMLLSpringParameters {
        guard let duration else { return parameters }
        let time = min(10, max(0.01, duration == 0 ? 0.2 : duration))
        let ratio = max(Double(Float.ulpOfOne), parameters.damping / (2 * sqrt(parameters.mass * parameters.stiffness)))
        let root = ratio < 1 ? Double(sqrt(Float(1 - ratio * ratio))) : 0
        let frequency = Self.frequency(time: time, ratio: ratio, root: root, seed: 5, iterations: 12)
            ?? Self.frequency(time: time, ratio: ratio, root: root, seed: 1, iterations: 20)
            ?? sqrt(parameters.stiffness / parameters.mass)
        let stiffness = max(0.01, frequency * frequency)
        return .init(mass: 1, damping: 2 * sqrt(stiffness) * min(1, ratio), stiffness: stiffness)
    }

    private static func frequency(time: Double, ratio: Double, root: Double, seed: Double, iterations: Int) -> Double? {
        var frequency = seed / time
        var largeDrop = false
        for iteration in 0..<iterations {
            let product = time * frequency * (ratio >= 1 ? 1 : ratio)
            let value: Double
            let derivative: Double
            if ratio >= 1 {
                value = Double(exp(Float(-product))) * (product + 1) - (frequency >= 0 ? 0.001 : -0.001)
                derivative = -time * time * frequency / Double(exp(Float(product)))
            } else {
                let envelope = exp(-product) * ratio / root
                value = 0.001 - abs(envelope)
                derivative = ratio * ratio * time / (Double(exp(Float(product))) * root)
            }
            let next = frequency - value / derivative
            guard next.isFinite else { return nil }
            if iteration >= 2 && abs(next - frequency) <= 0.001 {
                return largeDrop ? nil : next
            }
            largeDrop = frequency - next > 100
            frequency = next
        }
        return frequency
    }

    static func limitedDuration(parameters: AMLLSpringParameters, remaining: Double) -> Double? {
        guard parameters.mass == 1, let settle = settlingTime(parameters) else { return nil }
        return remaining < settle ? remaining : nil
    }

    private static func settlingTime(_ parameters: AMLLSpringParameters) -> Double? {
        let omega = sqrt(parameters.stiffness / parameters.mass)
        let ratio = parameters.damping / (2 * parameters.mass * omega)
        let settle: Double
        if ratio > 0 && ratio < 1 {
            settle = log((ratio / sqrt(1 - ratio * ratio) + 1) / 0.001) / (ratio * omega)
        } else if ratio >= 1 {
            let x = -log(0.001)
            let s = sqrt(x * 0.5) * 0.3361 / (1 - exp(-sqrt(x) * 0.0201) * x * 0.0042)
            settle = (x + (1 - 1 / (1 + s)) * 5.950609937518595) / omega
        } else {
            return nil
        }
        return settle
    }
}

import Accelerate
import AVFoundation
import MediaToolbox
import QuartzCore

struct ArtworkSpectrumReport: Equatable, Sendable {
    let bands: SIMD3<Float>
    let total: Float
}

struct ArtworkSpectrum {
    private let fft = vDSP.FFT(log2n: 11, radix: .radix2, ofType: DSPSplitComplex.self)
    private var re = [Float](repeating: 0, count: 1024)
    private var im = [Float](repeating: 0, count: 1024)
    private var power = [Float](repeating: 0, count: 1024)
    private var history = [SIMD3<Double>](repeating: .zero, count: 4)
    private var pendingReports: [ArtworkSpectrumReport] = []
    private var peaks = SIMD3<Double>.zero
    private var smoothed = SIMD3<Double>.zero
    private var elapsed = 0.0
    private(set) var bands = SIMD3<Double>.zero

    mutating func push(_ input: [Float], rate: Double) {
        guard let fft, input.count == 2048, rate > 0 else { return }
        for i in 0..<1024 {
            re[i] = input[i*2]
            im[i] = input[i*2+1]
        }
        re.withUnsafeMutableBufferPointer { real in
            im.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                let source = split
                fft.transform(input: source, output: &split, direction: .forward)
                vDSP_zvmags(&split, 1, &power, 1, 1024)
            }
        }
        // vDSP's packed real transform doubles amplitudes and packs Nyquist with DC.
        let total = Double(power.reduce(0,+)) / 4
        let cuts = [20,300,3500,min(23000,rate/2)].map { min(1023,max(1,Int($0 * 2048 / rate))) }
        var value = SIMD3<Double>.zero
        var rawBands = SIMD3<Float>.zero
        if total > 0 && total.isFinite {
            for i in 0..<3 {
                let part = Double(power[cuts[i]..<cuts[i+1]].reduce(0,+)) / 4
                let ratio = part / total
                value[i] = max(0,min(1,log10(total)*ratio/6))
                rawBands[i] = Float(ratio)
            }
        }
        history.removeFirst()
        history.append(value)
        pendingReports.append(ArtworkSpectrumReport(
            bands: rawBands,
            total: total > 0 && total.isFinite ? Float(total) : 0
        ))
        if pendingReports.count > 4 {
            pendingReports.removeFirst(pendingReports.count - 4)
        }
    }

    mutating func drainPendingReports() -> [ArtworkSpectrumReport] {
        let drained = pendingReports
        pendingReports.removeAll(keepingCapacity: true)
        return drained
    }

    mutating func advance(_ seconds: Double) {
        elapsed += min(0.5,max(0,seconds))
        let count = Int(elapsed*120)
        elapsed = count > 8 ? 0 : elapsed-Double(count)/120
        for _ in 0..<min(count,8) {
            var weighted = SIMD3<Double>.zero
            for i in 0..<4 { weighted += history[i] * (Double(i+1)/10) }
            for i in 0..<3 {
                peaks[i] = max(weighted[i], peaks[i]*(1-1/[50.0,100,1000][i]))
                smoothed[i] += 0.5*(peaks[i]-smoothed[i])
                let x = min(1,max(0,smoothed[i]))
                bands[i] = x*x*x*(10+x*(6*x-15))
            }
        }
    }
}

/// Only the serial worker touches FFT buffers. The main actor schedules at most one
/// read and rejects stale replies after a track change or a confirmed seek.
private final class SpectrumWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "amll.artwork.spectrum",qos: .userInitiated)
    private var analysis = ArtworkSpectrum()
    private var input = [Float](repeating: 0, count: 2048)
    private var last = 0.0, received = 0.0

    func reset() {
        queue.async { [self] in
            analysis = ArtworkSpectrum()
            last = 0
            received = 0
        }
    }

    func read(at now: Double, reply: @escaping @MainActor @Sendable (SIMD3<Double>?, [ArtworkSpectrumReport]?) -> Void) {
        queue.async { [self] in
            for _ in 0..<32 {
                let rate = input.withUnsafeMutableBufferPointer { ArtworkReadBlock($0.baseAddress!) }
                guard rate > 0 else { break }
                analysis.push(input,rate: rate)
                received = now
            }
            let drained = analysis.drainPendingReports()
            analysis.advance(last == 0 ? 1.0/60 : now-last)
            last = now
            let active = received > 0 && now-received < 0.45
            let output = active ? analysis.bands : nil
            let reports = active ? drained : nil
            Task { @MainActor in reply(output, reports) }
        }
    }
}

/// Consumers share the same decoded blocks and smoothing clock. Absence and silence are distinct.
@MainActor final class ArtworkAudio {
    static let shared = ArtworkAudio()
    private weak var item: AVPlayerItem?
    private var readers = Set<ObjectIdentifier>()
    private var generation: UInt64 = 0
    private var loading: Task<Void, Never>?
    private var installed: AVAudioMix?
    private let worker = SpectrumWorker()
    private var latest: SIMD3<Double>?
    private var pendingNativeReports: [ArtworkSpectrumReport]?
    private var reading = false
    private var revision: UInt64 = 0
    private var sampledAt = 0.0

    func bind(_ next: AVPlayerItem?) {
        detach()
        item = next
        if !readers.isEmpty { attach() }
    }

    func listen(_ owner: AnyObject, enabled: Bool) {
        let key = ObjectIdentifier(owner)
        if enabled {
            if readers.insert(key).inserted && readers.count == 1 { attach() }
        } else if readers.remove(key) != nil && readers.isEmpty { detach() }
    }

    func reset() {
        ArtworkSetGeneration(generation)
        revision &+= 1
        latest = nil
        pendingNativeReports = nil
        sampledAt = 0
        worker.reset()
    }

    private func detach() {
        generation &+= 1
        loading?.cancel()
        loading = nil
        if let installed, item?.audioMix === installed { item?.audioMix = nil }
        installed = nil
        reset()
    }

    private func attach() {
        guard let item, item.audioMix == nil else { return }
        let id = generation
        loading = Task { [weak item] in
            guard let item, let track = try? await item.asset.loadTracks(withMediaType: .audio).first,
                  !Task.isCancelled, self.item === item, id == generation, item.audioMix == nil,
                  let tap = ArtworkCreateTap(id) else { return }
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.audioTapProcessor = tap
            let mix = AVMutableAudioMix()
            mix.inputParameters = [parameters]
            item.audioMix = mix
            installed = item.audioMix
        }
    }

    private func triggerReadIfNeeded(at now: Double) {
        if !reading && now-sampledAt >= 1.0/120 {
            let expected = revision
            reading = true
            sampledAt = now
            worker.read(at: now) { [weak self] result, reports in
                guard let self else { return }
                reading = false
                if expected == revision {
                    latest = result
                    if let reports {
                        if pendingNativeReports == nil {
                            pendingNativeReports = reports
                        } else {
                            pendingNativeReports?.append(contentsOf: reports)
                            if let count = pendingNativeReports?.count, count > 4 {
                                pendingNativeReports?.removeFirst(count - 4)
                            }
                        }
                    } else {
                        pendingNativeReports = nil
                    }
                }
            }
        }
    }

    func sample(at now: Double) -> SIMD3<Double>? {
        guard installed != nil, item != nil else { return nil }
        triggerReadIfNeeded(at: now)
        return latest
    }

    func sampleReports(at now: Double) -> [ArtworkSpectrumReport]? {
        guard installed != nil, item != nil else { return nil }
        triggerReadIfNeeded(at: now)
        guard let current = pendingNativeReports else { return nil }
        pendingNativeReports = []
        return current
    }
}

import Foundation

/// Analysis constants. Changing any of them changes results; they are part of the engine version.
public enum AnalysisConfig {
    public static let sampleRate: Double = 22_050
    /// Chroma frames: 4096-sample window, 20 ms hop (50 frames per second).
    public static let chromaWindow = 4096
    public static let chromaHop = 441
    /// Onset frames: 1024-sample window, 5 ms hop (200 frames per second).
    public static let onsetWindow = 1024
    public static let onsetHop = 110
    /// Pitch bands kept for onset analysis (MIDI numbers).
    public static let bandLow = 48
    public static let bandHigh = 120
    public static var chromaRate: Double { sampleRate / Double(chromaHop) }
    public static var onsetRate: Double { sampleRate / Double(onsetHop) }
}

/// Features of a recording used by the aligner and the refiner.
public struct AudioFeatures: Sendable {
    public let duration: Double
    public let tuningSemitones: Double
    /// Unit-norm chroma vectors at 50 fps.
    public var chroma: [[Float]]
    /// Frame level in dB (power, Hann normalised) at 50 fps.
    public var chromaLevelDB: [Float]
    /// Unit-norm log pitch spectrum (MIDI 21...108, 88 bins) at 50 fps: keeps the register that chroma discards.
    public var pitch: [[Float]]
    /// Onset-chroma (DLNCO-like) at 50 fps.
    public var onsetChroma: [[Float]]
    /// Pitch-band energies at 200 fps, bands bandLow...bandHigh, flattened [frame * nb + band].
    public let bandEnergy: [Float]
    public let bandCount: Int
    public let onsetFrames: Int
    /// A-weighted level (dBFS) at 200 fps.
    public let levelDB: [Float]

    public var chromaFrames: Int { chroma.count }

    public func band(_ midi: Int, frame: Int) -> Float {
        let b = midi - AnalysisConfig.bandLow
        guard b >= 0, b < bandCount, frame >= 0, frame < onsetFrames else { return 0 }
        return bandEnergy[frame * bandCount + b]
    }
}

public enum FeatureExtractor {
    /// Compute all features. `samples` must be mono at AnalysisConfig.sampleRate.
    public static func extract(samples: [Float], progress: ((Double) -> Void)? = nil) -> AudioFeatures {
        let sr = AnalysisConfig.sampleRate
        let duration = Double(samples.count) / sr
        progress?(0)
        let tuning = estimateTuning(samples)
        progress?(0.1)
        let (chroma, chromaDB, pitch) = chromaFeatures(samples, tuning: tuning) { p in progress?(0.1 + 0.4 * p) }
        let (bands, nb, frames, level) = onsetBands(samples, tuning: tuning) { p in progress?(0.5 + 0.45 * p) }
        let oc = onsetChroma(bands: bands, bandCount: nb, frames: frames, chromaFrames: chroma.count)
        progress?(1)
        return AudioFeatures(duration: duration, tuningSemitones: tuning, chroma: chroma, chromaLevelDB: chromaDB,
                             pitch: pitch, onsetChroma: oc, bandEnergy: bands, bandCount: nb, onsetFrames: frames, levelDB: level)
    }

    /// Global tuning offset in semitones (-0.5..0.5) relative to A4 = 440 Hz, from spectral peaks.
    static func estimateTuning(_ x: [Float]) -> Double {
        let n = 4096
        let fft = PowerSpectrum(size: n)
        let sr = AnalysisConfig.sampleRate
        var spec = [Float](repeating: 0, count: n / 2 + 1)
        var sx = 0.0, sy = 0.0
        let hop = max(n, x.count / 400)   // at most ~400 frames
        x.withUnsafeBufferPointer { xp in
            spec.withUnsafeMutableBufferPointer { sp in
                var start = 0
                while start + n <= x.count {
                    fft.power(xp, start: start, into: sp)
                    let lo = Int(150.0 * Double(n) / sr), hi = Int(2500.0 * Double(n) / sr)
                    var frameMax: Float = 0
                    for k in lo...hi { frameMax = max(frameMax, sp[k]) }
                    if frameMax > 0 {
                        for k in (lo + 1)..<hi where sp[k] > sp[k - 1] && sp[k] >= sp[k + 1] && sp[k] > frameMax * 0.05 {
                            let a = log(Double(sp[k - 1]) + 1e-12), b = log(Double(sp[k]) + 1e-12), c = log(Double(sp[k + 1]) + 1e-12)
                            let denom = a - 2 * b + c
                            let delta = abs(denom) > 1e-12 ? 0.5 * (a - c) / denom : 0
                            let f = (Double(k) + delta) * sr / Double(n)
                            let semis = 12 * log2(f / 440.0)
                            let frac = semis - semis.rounded()
                            let w = sqrt(Double(sp[k]))
                            sx += w * cos(2 * .pi * frac)
                            sy += w * sin(2 * .pi * frac)
                        }
                    }
                    start += hop
                }
            }
        }
        if sx == 0 && sy == 0 { return 0 }
        return atan2(sy, sx) / (2 * .pi)
    }

    /// Map FFT bins to MIDI pitches (nearest semitone, with tuning).
    static func binPitch(n: Int, tuning: Double, minHz: Double, maxHz: Double) -> [Int] {
        let sr = AnalysisConfig.sampleRate
        return (0...(n / 2)).map { k in
            let f = Double(k) * sr / Double(n)
            guard f >= minHz, f <= maxHz else { return -1 }
            return Int((69 + 12 * log2(f / 440.0) - tuning).rounded())
        }
    }

    static func chromaFeatures(_ x: [Float], tuning: Double, progress: (Double) -> Void) -> ([[Float]], [Float], [[Float]]) {
        let n = AnalysisConfig.chromaWindow, hop = AnalysisConfig.chromaHop
        let fft = PowerSpectrum(size: n)
        let frames = max(1, Int(ceil(Double(x.count) / Double(hop))))
        let map = binPitch(n: n, tuning: tuning, minHz: 25, maxHz: 5000)
        let wsum = fft.window.reduce(0) { $0 + Double($1 * $1) }
        var pitchE = [[Float]](repeating: [Float](repeating: 0, count: 128), count: frames)
        var levels = [Float](repeating: -120, count: frames)
        var spec = [Float](repeating: 0, count: n / 2 + 1)
        x.withUnsafeBufferPointer { xp in
            spec.withUnsafeMutableBufferPointer { sp in
                for f in 0..<frames {
                    fft.power(xp, start: f * hop - n / 2, into: sp)
                    var total = 0.0
                    for k in 1..<(n / 2) {
                        let p = map[k]
                        total += Double(sp[k])
                        if p >= 21 && p <= 108 { pitchE[f][p] += sp[k] }
                    }
                    let ms = 2 * total / (Double(n) * wsum)
                    levels[f] = Float(10 * log10(ms + 1e-12))
                    if f % 500 == 0 { progress(Double(f) / Double(frames)) }
                }
            }
        }
        // Log compression relative to a loud reference so the constant is level independent.
        var frameTotals = pitchE.map { $0.reduce(0, +) }
        frameTotals.sort()
        let ref = max(frameTotals[min(frameTotals.count - 1, Int(Double(frameTotals.count) * 0.95))], 1e-12)
        let eta: Float = 1000
        let silent = (levels.sorted().last ?? 0) - 55
        var chroma = [[Float]](repeating: [Float](repeating: 0, count: 12), count: frames)
        var pitch = [[Float]](repeating: [Float](repeating: 0, count: 88), count: frames)
        for f in 0..<frames {
            var c = [Float](repeating: 0, count: 12)
            var pv = [Float](repeating: 0, count: 88)
            for p in 21...108 where pitchE[f][p] > 0 {
                let v = log(1 + eta * pitchE[f][p] / ref)
                c[p % 12] += v
                pv[p - 21] = v
            }
            chroma[f] = normalize(c, silent: levels[f] < silent)
            pitch[f] = normalizeVector(pv, silent: levels[f] < silent)
        }
        return (chroma, levels, pitch)
    }

    static func normalizeVector(_ v: [Float], silent: Bool) -> [Float] {
        let norm = sqrt(v.reduce(0) { $0 + $1 * $1 })
        if silent || norm < 1e-6 { return [Float](repeating: 1 / sqrt(Float(v.count)), count: v.count) }
        return v.map { $0 / norm }
    }

    static func normalize(_ c: [Float], silent: Bool) -> [Float] {
        let norm = sqrt(c.reduce(0) { $0 + $1 * $1 })
        if silent || norm < 1e-6 { return [Float](repeating: 1 / sqrt(12), count: 12) }
        return c.map { $0 / norm }
    }

    /// Pitch-band energies at 200 fps (bands bandLow...bandHigh), plus A-weighted level.
    static func onsetBands(_ x: [Float], tuning: Double, progress: (Double) -> Void)
        -> ([Float], Int, Int, [Float]) {
        let n = AnalysisConfig.onsetWindow, hop = AnalysisConfig.onsetHop
        let sr = AnalysisConfig.sampleRate
        let fft = PowerSpectrum(size: n)
        let lo = AnalysisConfig.bandLow, hi = AnalysisConfig.bandHigh
        let nb = hi - lo + 1
        let frames = max(1, Int(ceil(Double(x.count) / Double(hop))))
        // Each band: bins within +-0.5 semitone of the (tuned) centre, at least the nearest bin.
        var bandBins: [[Int]] = []
        for p in lo...hi {
            let fc = 440 * pow(2, (Double(p) - 69 + tuning) / 12)
            let f0 = fc * pow(2, -0.5 / 12), f1 = fc * pow(2, 0.5 / 12)
            var bins = Array(Int(ceil(f0 * Double(n) / sr))...max(Int(ceil(f0 * Double(n) / sr)), Int(floor(f1 * Double(n) / sr))))
                .filter { $0 > 0 && $0 < n / 2 }
            if bins.isEmpty { bins = [min(n / 2 - 1, max(1, Int((fc * Double(n) / sr).rounded())))] }
            bandBins.append(bins)
        }
        // A-weighting (IEC 61672) per bin, as power gain.
        let aw: [Float] = (0...(n / 2)).map { k in
            let f = Double(k) * sr / Double(n)
            guard f > 10 else { return 0 }
            let f2 = f * f
            let num = 12194.0 * 12194.0 * f2 * f2
            let den = (f2 + 20.6 * 20.6) * sqrt((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)) * (f2 + 12194.0 * 12194.0)
            let ra = num / den
            let g = ra * 1.2589   // +2.0 dB normalisation at 1 kHz
            return Float(g * g)
        }
        let wsum = fft.window.reduce(0) { $0 + Double($1 * $1) }
        var bands = [Float](repeating: 0, count: frames * nb)
        var level = [Float](repeating: -120, count: frames)
        var spec = [Float](repeating: 0, count: n / 2 + 1)
        x.withUnsafeBufferPointer { xp in
            spec.withUnsafeMutableBufferPointer { sp in
                bands.withUnsafeMutableBufferPointer { bp in
                    for f in 0..<frames {
                        fft.power(xp, start: f * hop - n / 2, into: sp)
                        var a = 0.0
                        for k in 1..<(n / 2) { a += Double(sp[k] * aw[k]) }
                        level[f] = Float(10 * log10(2 * a / (Double(n) * wsum) + 1e-12))
                        let row = f * nb
                        for b in 0..<nb {
                            var e: Float = 0
                            for k in bandBins[b] { e += sp[k] }
                            bp[row + b] = e
                        }
                        if f % 2000 == 0 { progress(Double(f) / Double(frames)) }
                    }
                }
            }
        }
        return (bands, nb, frames, level)
    }

    /// Decaying locally normalised chroma onset features at chroma rate (after Ewert, Müller & Grosche 2009).
    static func onsetChroma(bands: [Float], bandCount nb: Int, frames: Int, chromaFrames: Int) -> [[Float]] {
        let lo = AnalysisConfig.bandLow
        // log compression with a global reference
        var maxE: Float = 1e-12
        for v in bands where v > maxE { maxE = v }
        let ref = maxE * 1e-3
        var prev = [Float](repeating: 0, count: nb)
        var oc = [[Float]](repeating: [Float](repeating: 0, count: 12), count: chromaFrames)
        let ratio = Double(AnalysisConfig.chromaHop) / Double(AnalysisConfig.onsetHop)
        for f in 0..<frames {
            let cf = min(chromaFrames - 1, Int(Double(f) / ratio))
            for b in 0..<nb {
                let l = log(1 + bands[f * nb + b] / ref)
                let d = l - prev[b]
                prev[b] = l
                if d > 0 && f > 0 {
                    oc[cf][(lo + b) % 12] += d
                }
            }
        }
        return normalizeDecay(oc)
    }

    /// Local adaptive normalisation (by the max norm in a +-1.5 s window) and sqrt decay over 10 frames.
    static func normalizeDecay(_ raw: [[Float]]) -> [[Float]] {
        let n = raw.count
        let norms = raw.map { sqrt($0.reduce(0) { $0 + $1 * $1 }) }
        let w = 75
        var localMax = [Float](repeating: 0, count: n)
        // sliding max via deque
        var dq: [Int] = []
        var head = 0
        var j = 0
        for i in 0..<n {
            while j < n && j <= i + w {
                while dq.count > head && norms[dq[dq.count - 1]] <= norms[j] { dq.removeLast() }
                dq.append(j); j += 1
            }
            while dq[head] < i - w { head += 1 }
            localMax[i] = norms[dq[head]]
        }
        let decay: [Float] = (0..<10).map { Float(sqrt(Double(10 - $0) / 10)) }
        var out = [[Float]](repeating: [Float](repeating: 0, count: 12), count: n)
        for i in 0..<n {
            let m = localMax[i]
            guard m > 1e-9 else { continue }
            for c in 0..<12 {
                let v = raw[i][c] / m
                guard v > 0.01 else { continue }
                for k in 0..<10 where i + k < n {
                    let dv = v * decay[k]
                    if dv > out[i + k][c] { out[i + k][c] = dv }
                }
            }
        }
        return out
    }
}

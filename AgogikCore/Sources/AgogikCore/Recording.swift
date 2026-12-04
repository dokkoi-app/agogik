import Foundation

/// A pause (間): between two notes the sound stops or dies away, for longer than the surrounding notes take.
public struct Pause: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var length: Double { end - start }

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

/// What can be measured from a recording alone, without a score or another recording.
public struct RecordingProfile: Codable, Hashable, Sendable {
    public var format = "agogik.profile/1"
    public var duration: Double
    /// First and last moment with sound (s).
    public var soundStart: Double
    public var soundEnd: Double
    /// A-weighted level (dBFS) at `envelopeRate` frames per second, for drawing and for levels between onsets.
    public var envelope: [Float]
    /// Note onsets found in the sound (s), with their strength (peak over the local median of the energy rise).
    public var onsets: [Double]
    public var onsetStrength: [Float]
    public var pauses: [Pause]

    public static let envelopeRate = 20.0

    /// Level (dBFS) at time `t`, from the envelope.
    public func level(at t: Double) -> Double {
        guard !envelope.isEmpty else { return -120 }
        let i = max(0, min(envelope.count - 1, Int((t * Self.envelopeRate).rounded())))
        return Double(envelope[i])
    }

    /// Loudest level in [t, t + window] (an attack level), in dBFS.
    public func attackLevel(at t: Double, window: Double = 0.15) -> Double {
        guard !envelope.isEmpty else { return -120 }
        let i0 = max(0, min(envelope.count - 1, Int((t * Self.envelopeRate).rounded(.down))))
        let i1 = max(i0, min(envelope.count - 1, Int(((t + window) * Self.envelopeRate).rounded(.up))))
        var v: Float = -120
        for i in i0...i1 { v = max(v, envelope[i]) }
        return Double(v)
    }
}

public enum Profiler {
    /// Minimum quiet time (s) for a pause.
    nonisolated(unsafe) public static var minPause = 0.25
    /// How far (dB) below the note's attack the sound must fall to count as quiet.
    nonisolated(unsafe) public static var pauseDrop: Float = 18

    public static func profile(_ f: AudioFeatures) -> RecordingProfile {
        let rate = AnalysisConfig.onsetRate
        let level = f.levelDB
        let n = level.count
        // envelope at 20 fps: max over each block
        let block = Int((rate / RecordingProfile.envelopeRate).rounded())
        var env: [Float] = []
        env.reserveCapacity(n / block + 1)
        var i = 0
        while i < n {
            var v: Float = -120
            for k in i..<min(n, i + block) { v = max(v, level[k]) }
            env.append(v)
            i += block
        }
        // sound range
        let peak = level.max() ?? -120
        let floor = peak - 45
        let first = level.firstIndex { $0 > floor } ?? 0
        let last = level.lastIndex { $0 > floor } ?? max(0, n - 1)
        let (onsets, strength) = detectOnsets(f, from: first, to: last)
        let pauses = detectPauses(level: level, onsets: onsets, floor: floor + 6)
        return RecordingProfile(duration: f.duration, soundStart: Double(first) / rate, soundEnd: Double(last) / rate,
                                envelope: env, onsets: onsets, onsetStrength: strength, pauses: pauses)
    }

    /// Spectral energy rise per frame (200 fps), summed over pitch bands, log compressed.
    static func novelty(_ f: AudioFeatures) -> [Float] {
        let nb = f.bandCount, frames = f.onsetFrames
        var maxE: Float = 1e-12
        for v in f.bandEnergy where v > maxE { maxE = v }
        let ref = maxE * 1e-4
        var out = [Float](repeating: 0, count: frames)
        let lag = 2
        f.bandEnergy.withUnsafeBufferPointer { e in
            for fr in lag..<frames {
                var s: Float = 0
                let row = fr * nb, prev = (fr - lag) * nb
                for b in 0..<nb {
                    let d = log(1 + e[row + b] / ref) - log(1 + e[prev + b] / ref)
                    if d > 0 { s += d }
                }
                out[fr] = s
            }
        }
        return out
    }

    /// Peaks of the energy rise that stand out from their surroundings, at least 50 ms apart.
    static func detectOnsets(_ f: AudioFeatures, from a: Int, to b: Int) -> ([Double], [Float]) {
        let rate = AnalysisConfig.onsetRate
        let nov = novelty(f)
        let n = nov.count
        guard n > 10, b > a else { return ([], []) }
        // light smoothing
        var s = nov
        for k in 1..<(n - 1) { s[k] = (nov[k - 1] + 2 * nov[k] + nov[k + 1]) / 4 }
        let sorted = s[max(0, a)...min(n - 1, b)].sorted()
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let w = Int(0.3 * rate), local = 6, minGap = Int(0.05 * rate)
        var times: [Double] = [], strengths: [Float] = []
        var lastPeak = -minGap
        // running median via sampled window (every 4th frame) for speed
        for k in max(a, 1)..<min(b + 1, n - 1) {
            let v = s[k]
            guard v > 0.08 * p95 else { continue }
            var isMax = true
            for d in -local...local where d != 0 && k + d >= 0 && k + d < n {
                if s[k + d] > v || (d < 0 && s[k + d] == v) { isMax = false; break }
            }
            guard isMax, k - lastPeak >= minGap else { continue }
            var win: [Float] = []
            var j = max(0, k - w)
            while j < min(n, k + w) { win.append(s[j]); j += 4 }
            win.sort()
            let med = win[win.count / 2]
            let strength = v / (med + 0.02 * p95)
            guard strength >= 2 else { continue }
            // much weaker than a nearby onset: beating partials or noise, not a note
            var near: Float = 0
            for j in max(0, k - Int(0.4 * rate))..<min(n, k + Int(0.4 * rate)) { near = max(near, s[j]) }
            guard v >= 0.08 * near else { continue }
            times.append(Double(k) / rate)
            strengths.append(strength)
            lastPeak = k
        }
        return (times, strengths)
    }

    /// Quiet stretches between consecutive onsets that last longer than the notes around them.
    static func detectPauses(level: [Float], onsets: [Double], floor: Float) -> [Pause] {
        let rate = AnalysisConfig.onsetRate
        guard onsets.count >= 3 else { return [] }
        let iois = zip(onsets.dropFirst(), onsets).map { $0 - $1 }
        var out: [Pause] = []
        for k in 0..<(onsets.count - 1) {
            let t0 = onsets[k], t1 = onsets[k + 1]
            guard t1 - t0 >= minPause else { continue }
            let f0 = Int(t0 * rate), f1 = min(level.count - 1, Int(t1 * rate))
            guard f1 > f0 + 4 else { continue }
            var attack: Float = -120
            for f in f0...min(f1, f0 + Int(0.15 * rate)) { attack = max(attack, level[f]) }
            let quietLevel = max(attack - pauseDrop, floor)
            guard let q = (f0 + Int(0.03 * rate)...f1).first(where: { level[$0] < quietLevel }) else { continue }
            let quietStart = Double(q) / rate
            let lo = max(0, k - 8), hi = min(iois.count - 1, k + 8)
            let around = (lo...hi).filter { $0 != k }.map { iois[$0] }.sorted()
            let med = around.isEmpty ? 0 : around[around.count / 2]
            if t1 - quietStart >= max(minPause, 1.2 * med) {
                out.append(Pause(start: quietStart, end: t1))
            }
        }
        return out
    }
}

/// Matching instants between a model recording (the teacher's demonstration, or an earlier take)
/// and another recording of the same music, found without a score.
public struct TimeMap: Codable, Hashable, Sendable {
    public var format = "agogik.timemap/1"
    public var engine = agogikEngineVersion
    /// Matching instants (s), strictly increasing in both recordings.
    public var model: [Double]
    public var take: [Double]
    /// True where the take's instant was refined to an onset heard in the take.
    public var refined: [Bool]
    public var meanCost: Double
    /// The take covers only part of the model, or goes on past its end.
    public var partial: Bool
    public var confidence: Double

    public var isLowConfidence: Bool { confidence < Quality.threshold }
    public var refinedFraction: Double { refined.isEmpty ? 0 : Double(refined.filter { $0 }.count) / Double(refined.count) }

    /// Time in the take that matches time `t` of the model (linear between matching instants).
    public func takeTime(atModel t: Double) -> Double { Self.interpolate(t, model, take) }
    /// Time in the model that matches time `t` of the take.
    public func modelTime(atTake t: Double) -> Double { Self.interpolate(t, take, model) }

    static func interpolate(_ x: Double, _ xs: [Double], _ ys: [Double]) -> Double {
        guard let x0 = xs.first, let xn = xs.last, xs.count == ys.count, !xs.isEmpty else { return x }
        if xs.count == 1 { return ys[0] + (x - x0) }
        if x <= x0 { return ys[0] + (x - x0) }
        if x >= xn { return ys[ys.count - 1] + (x - xn) }
        var lo = 0, hi = xs.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if xs[mid] <= x { lo = mid } else { hi = mid }
        }
        let fr = (x - xs[lo]) / max(1e-9, xs[hi] - xs[lo])
        return ys[lo] + fr * (ys[hi] - ys[lo])
    }
}

public enum RecordingAligner {
    /// Seconds of unrelated sound allowed before the first and after the last note of either recording.
    nonisolated(unsafe) public static var slackSeconds: Double = 3
    /// Gaussian width (s) of the search for a take onset around the DTW estimate.
    nonisolated(unsafe) public static var refineSigma: Double = 0.05
    nonisolated(unsafe) public static var refineEnabled = true

    /// Aligns `take` to `model`, both recordings of the same music on the same instrument.
    public static func align(model mf: AudioFeatures, modelProfile mp: RecordingProfile,
                             take tf: AudioFeatures, takeProfile tp: RecordingProfile,
                             instrument: Instrument = .piano) throws -> TimeMap {
        let rate = AnalysisConfig.chromaRate
        let (m0, m1) = try activeRange(mf)
        let (t0, t1) = try activeRange(tf)
        let ms = FeatureSequence(chromaFrames: mf.chroma[m0...m1], onsetFrames: mf.onsetChroma[m0...m1], pitchFrames: mf.pitch[m0...m1])
        let ts = FeatureSequence(chromaFrames: tf.chroma[t0...t1], onsetFrames: tf.onsetChroma[t0...t1], pitchFrames: tf.pitch[t0...t1])
        let slack = Int(slackSeconds * rate)

        // model rows, take columns; then the two partial cases
        let closed = DTW.multiscale(ms, ts, openEnd: false, slack: slack, endSlack: slack)
        guard !closed.cells.isEmpty else { throw AlignmentError.failed }
        var cells = closed.cells
        var cost = closed.meanCost
        var partial = false
        // the take stops before the model ends
        let takeStops = DTW.multiscale(ms, ts, openEnd: true, minEndFraction: 0.05, slack: slack)
        if let end = takeStops.cells.last?.0, end < Int(0.9 * Double(ms.count)),
           takeStops.selectionScore < closed.selectionScore * 0.8 {
            cells = takeStops.cells; cost = takeStops.meanCost; partial = true
        }
        // the model stops before the take ends (the take goes on)
        let modelStops = DTW.multiscale(ts, ms, openEnd: true, minEndFraction: 0.05, slack: slack)
        if let end = modelStops.cells.last?.0, end < Int(0.9 * Double(ts.count)),
           modelStops.selectionScore < min(closed.selectionScore, takeStops.selectionScore) * 0.8 {
            cells = modelStops.cells.map { ($0.1, $0.0) }; cost = modelStops.meanCost; partial = true
        }

        // model frame -> first take frame on the path
        let nModel = ms.count
        var firstTake = [Double](repeating: -1, count: nModel)
        var lastModelRow = 0
        for (i, j) in cells where i < nModel {
            if firstTake[i] < 0 { firstTake[i] = Double(j) }
            lastModelRow = max(lastModelRow, i)
        }
        var known = 0.0
        for i in 0..<nModel { if firstTake[i] < 0 { firstTake[i] = known } else { known = firstTake[i] } }
        let firstModelRow = cells.first?.0 ?? 0
        func dtwTake(_ t: Double) -> Double {
            let x = t * rate - Double(m0)
            let i0 = max(0, min(nModel - 1, Int(x.rounded(.down)))), i1 = min(nModel - 1, i0 + 1)
            let fr = max(0, min(1, x - Double(i0)))
            return (Double(t0) + firstTake[i0] + (firstTake[i1] - firstTake[i0]) * fr) / rate
        }
        let modelFrom = Double(m0 + firstModelRow) / rate, modelTo = Double(m0 + lastModelRow) / rate

        // anchors: the model's onsets inside the matched span, refined in both recordings with the same detector
        let mFlux = Flux(mf), tFlux = Flux(tf)
        var model: [Double] = [], take: [Double] = [], refined: [Bool] = []
        for (k, t) in mp.onsets.enumerated() where t >= modelFrom - 0.02 && t <= modelTo + 0.02 {
            let mt = refineEnabled ? (mFlux.peak(near: t, pattern: mFlux.pattern(at: t), sigma: 0.02)?.time ?? t) : t
            let guess = dtwTake(mt)
            var tt = guess, ok = false
            if refineEnabled, let p = tFlux.peak(near: guess, pattern: mFlux.pattern(at: mt), sigma: refineSigma),
               p.strength >= (instrument == .piano ? 3 : 2.5) {
                tt = p.time; ok = true
            }
            _ = k
            model.append(mt); take.append(tt); refined.append(ok)
        }
        if model.isEmpty {
            // no onsets (a held note): keep the DTW path at 0.5 s spacing
            var t = modelFrom
            while t <= modelTo { model.append(t); take.append(dtwTake(t)); refined.append(false); t += 0.5 }
        }
        // strictly increasing in both; where refinement breaks the order, fall back to the DTW estimate
        var mOut: [Double] = [], tOut: [Double] = [], rOut: [Bool] = []
        for k in model.indices {
            var tt = take[k], r = refined[k]
            if let lt = tOut.last, tt <= lt + 0.005 {
                let g = dtwTake(model[k])
                if g > lt + 0.005 { tt = g; r = false } else { continue }
            }
            if let lm = mOut.last, model[k] <= lm + 0.005 { continue }
            mOut.append(model[k]); tOut.append(tt); rOut.append(r)
        }
        var map = TimeMap(model: mOut, take: tOut, refined: rOut, meanCost: Double(cost), partial: partial, confidence: 0)
        map.confidence = confidence(map)
        return map
    }

    /// Confidence in [0, 1] from the DTW cost and how many matching instants were confirmed by an onset in the take.
    /// Calibrated on piano recording pairs of the same piece and of different pieces (docs/ACCURACY.md).
    static func confidence(_ m: TimeMap) -> Double {
        let costTerm = 1 / (1 + exp((m.meanCost - costMidpoint) / 0.05))
        let evidence = min(1, max(0, (m.refinedFraction - 0.3) / 0.4))
        return max(0, min(1, costTerm * (0.6 + 0.4 * evidence)))
    }
    nonisolated(unsafe) public static var costMidpoint = 0.64

    static func activeRange(_ f: AudioFeatures) throws -> (Int, Int) {
        let levels = f.chromaLevelDB
        guard let peak = levels.max(), peak > -90 else { throw AlignmentError.silent }
        let thr = peak - 45
        var first = 0, last = levels.count - 1
        while first < levels.count - 3 && !(levels[first] > thr && levels[first + 1] > thr && levels[first + 2] > thr) { first += 1 }
        while last > 3 && !(levels[last] > thr && levels[last - 1] > thr) { last -= 1 }
        let a0 = max(0, first - 5), a1 = min(levels.count - 1, last + 5)
        guard a1 - a0 > Int(AnalysisConfig.chromaRate) else { throw AlignmentError.tooShort }
        return (a0, a1)
    }
}

/// Per-band energy rise at 200 fps, used to find the same onset in two recordings.
struct Flux {
    let f: AudioFeatures
    let lag = 2
    init(_ f: AudioFeatures) { self.f = f }

    func value(_ frame: Int, _ band: Int) -> Float {
        guard frame - lag >= 0 else { return 0 }
        let d = sqrt(f.band(AnalysisConfig.bandLow + band, frame: frame)) - sqrt(f.band(AnalysisConfig.bandLow + band, frame: frame - lag))
        return d > 0 ? d : 0
    }

    /// Which bands rise at time t (summed over -5...+20 ms), normalised.
    func pattern(at t: Double) -> [Float] {
        let c = Int((t * AnalysisConfig.onsetRate).rounded())
        var w = [Float](repeating: 0, count: f.bandCount)
        for fr in (c - 1)...(c + 4) { for b in 0..<f.bandCount { w[b] += value(fr, b) } }
        let norm = sqrt(w.reduce(0) { $0 + $1 * $1 })
        return norm > 1e-12 ? w.map { $0 / norm } : w
    }

    /// The frame near `t` where the bands of `pattern` rise most (weighted by a Gaussian around t).
    func peak(near t: Double, pattern w: [Float], sigma: Double) -> (time: Double, strength: Double)? {
        let rate = AnalysisConfig.onsetRate
        let c = Int((t * rate).rounded()), half = Int((0.12 * rate).rounded())
        let f0 = max(lag, c - half), f1 = min(f.onsetFrames - 1, c + half)
        guard f1 > f0 + 4 else { return nil }
        let bands = w.indices.filter { w[$0] > 0.05 }
        guard !bands.isEmpty else { return nil }
        var s = [Float](repeating: 0, count: f1 - f0 + 1)
        for fr in f0...f1 {
            var v: Float = 0
            for b in bands { v += w[b] * value(fr, b) }
            s[fr - f0] = v
        }
        let sorted = s.sorted()
        let median = sorted[sorted.count / 2]
        var best = -1
        var bestV: Float = 0
        for fr in f0...f1 {
            let dt = Double(fr) / rate - t
            let g = Float(exp(-0.5 * (dt / sigma) * (dt / sigma)))
            if s[fr - f0] * g > bestV { bestV = s[fr - f0] * g; best = fr }
        }
        guard best >= 0 else { return nil }
        var delta = 0.0
        if best > f0 && best < f1 {
            let a = Double(s[best - f0 - 1]), b = Double(s[best - f0]), cc = Double(s[best - f0 + 1])
            let den = a - 2 * b + cc
            if abs(den) > 1e-12 { delta = max(-0.5, min(0.5, 0.5 * (a - cc) / den)) }
        }
        let peakV = s[best - f0]
        let strength = Double(peakV / (median + 1e-6 * (sorted.last ?? 1) + 1e-12))
        return ((Double(best) + delta - Double(lag) / 2) / rate, strength)
    }
}

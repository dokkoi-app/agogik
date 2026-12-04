import Foundation

/// Maps score positions to score-feature frames, following notated tempo marks (or uniformly).
struct ScoreClock {
    let q0: Double
    let base: Double
    let scale: Double      // frames per nominal second (or per quarter when uniform)
    let uniform: Bool
    let score: Score

    init(score: Score, q0: Double, q1: Double, scale: Double, uniform: Bool = false) {
        self.score = score
        self.q0 = q0
        self.uniform = uniform
        self.scale = scale
        base = uniform ? q0 : score.nominalSeconds(q0)
    }

    /// Clock whose total length equals `frames`.
    static func fitted(_ score: Score, q0: Double, q1: Double, frames: Int) -> ScoreClock {
        let span = max(1e-3, score.nominalSeconds(q1) - score.nominalSeconds(q0))
        return ScoreClock(score: score, q0: q0, q1: q1, scale: Double(frames) / span)
    }

    func frame(_ q: Double) -> Double {
        uniform ? (q - q0) * scale : (score.nominalSeconds(q) - base) * scale
    }
}

/// Expected alignment features synthesised from the score.
enum ScoreFeatures {
    static let harmonics: [(offset: Int, weight: Float)] = [(0, 1), (12, 0.55), (19, 0.35), (24, 0.25), (28, 0.18), (31, 0.12)]

    static func make(_ score: Score, from q0: Double, to q1: Double, framesPerQuarter fpq: Double, shift: Int = 0,
                     instrument: Instrument = .piano) -> FeatureSequence {
        make(score, from: q0, to: q1, frame: ScoreClock(score: score, q0: q0, q1: q1, scale: fpq, uniform: true), shift: shift,
             instrument: instrument)
    }

    static func make(_ score: Score, from q0: Double, to q1: Double, frame clock: ScoreClock, shift: Int = 0,
                     instrument: Instrument = .piano) -> FeatureSequence {
        let harmonics = instrument.harmonics
        let k = max(1, Int(ceil(clock.frame(q1))))
        var c = [[Float]](repeating: [Float](repeating: 0, count: 12), count: k)
        var o = [[Float]](repeating: [Float](repeating: 0, count: 12), count: k)
        var pv = [[Float]](repeating: [Float](repeating: 0, count: 88), count: k)
        for n in score.notes where !n.isGrace && n.onset >= q0 - 1e-6 && n.onset < q1 - 1e-6 {
            let p = n.pitch + shift
            let k0 = max(0, min(k - 1, Int(clock.frame(n.onset).rounded(.down))))
            let k1 = max(k0 + 1, min(k, Int(ceil(clock.frame(n.onset + n.duration)))))
            let fpq = Double(k1 - k0) / max(1e-6, n.duration)
            for f in k0..<k1 {
                let age = n.duration > 0 ? Double(f - k0) / fpq : 0   // quarters since onset
                // a piano note dies away; a bowed note keeps its level while the bow moves
                let decay: Float = instrument.sustains ? 1 : Float(max(0.3, exp(-age / 2.0)))
                for h in harmonics {
                    c[f][((p + h.offset) % 12 + 12) % 12] += h.weight * decay
                    let b = p + h.offset - 21
                    if b >= 0 && b < 88 { pv[f][b] += h.weight * decay }
                }
            }
            o[k0][(p % 12 + 12) % 12] += 1
            o[k0][((p + 7) % 12 + 12) % 12] += 0.3
            if n.trill {
                // trills sound the upper neighbour too and add many onsets
                for f in k0..<k1 {
                    c[f][((p + 1) % 12 + 12) % 12] += 0.3
                    c[f][((p + 2) % 12 + 12) % 12] += 0.3
                }
                let step = max(1, Int(fpq / 8))
                var f = k0 + step
                while f < k1 {
                    o[f][(p % 12 + 12) % 12] += 0.4
                    o[f][((p + 2) % 12 + 12) % 12] += 0.4
                    f += step
                }
            }
        }
        let chroma = c.map { v -> [Float] in
            let s = v.map { sqrt($0) }
            let silent = s.allSatisfy { $0 < 1e-6 }
            return FeatureExtractor.normalize(s, silent: silent)
        }
        let onset = FeatureExtractor.normalizeDecay(o)
        let pitch = pv.map { v -> [Float] in
            let s = v.map { sqrt($0) }
            return FeatureExtractor.normalizeVector(s, silent: s.allSatisfy { $0 < 1e-6 })
        }
        return FeatureSequence(chroma: chroma.flatMap { $0 }, onset: onset.flatMap { $0 }, pitch: pitch.flatMap { $0 })
    }
}

public struct AlignmentOptions: Sendable {
    /// nil chooses automatically between playing and skipping repeats.
    public var repeats: RepeatMode?
    /// Restrict to a range of beats of the performance score (inclusive).
    public var fromBeat: Int?
    public var toBeat: Int?
    /// Allow the recording to stop before the end of the selected range.
    public var allowPartial: Bool
    /// The instrument that plays the score: shapes the expected sound (decay, partials) and the onset search.
    public var instrument: Instrument

    public init(repeats: RepeatMode? = nil, fromBeat: Int? = nil, toBeat: Int? = nil, allowPartial: Bool = true,
                instrument: Instrument = .piano) {
        self.repeats = repeats
        self.fromBeat = fromBeat
        self.toBeat = toBeat
        self.allowPartial = allowPartial
        self.instrument = instrument
    }
}

public struct OnsetEstimate: Codable, Sendable {
    public var position: Double
    public var time: Double
    public var dtwTime: Double
    public var strength: Double
    public var refined: Bool
}

public struct Alignment: Sendable {
    public var score: Score
    public var onsets: [OnsetEstimate]
    public var beatTimes: [Double]
    public var beatInterpolated: [Bool]
    public var pathMeanCost: Double
    public var transposition: Int
    public var tuningSemitones: Double
    public var partial: Bool
    public var refinedFraction: Double
    /// Longest stretch (s) where the alignment moved along one axis only.
    public var longestStall: Double
}

public enum AlignmentError: Error, LocalizedError, Sendable {
    case silent
    case tooShort
    case failed

    public var errorDescription: String? {
        switch self {
        case .silent: return "No sound was found in the recording."
        case .tooShort: return "The recording is too short."
        case .failed: return "The recording could not be matched to the score."
        }
    }
}

public enum Aligner {
    /// Systematic offset (s) added to refined onset times; calibrated on the development split.
    nonisolated(unsafe) public static var refineBias: Double = -0.007
    nonisolated(unsafe) public static var refineSigma: Double = 0.05
    nonisolated(unsafe) public static var refineEnabled = true
    /// Violin onset refinement: offset (s) and required strength; calibrated on the violin development split.
    nonisolated(unsafe) public static var violinRefineBias: Double = -0.025
    nonisolated(unsafe) public static var violinMinOnsetStrength: Double = 2.5
    /// Seconds of unrelated sound allowed before the first and after the last note.
    nonisolated(unsafe) public static var slackSeconds: Double = 3
    /// Optional longer allowance after the last note (e.g. a second piece on the same disc side).
    nonisolated(unsafe) public static var endSlackSeconds: Double?
    /// Weight of the onset-chroma term in the DTW cost (0 = chroma only).
    public static var onsetWeight: Float {
        get { DTW.onsetWeight }
        set { DTW.onsetWeight = newValue }
    }
    /// Cost multiplier for stalls (horizontal/vertical DTW steps).
    public static var stallWeight: Float {
        get { DTW.stallWeight }
        set { DTW.stallWeight = newValue }
    }
    /// Weight of the register-aware pitch term in the DTW cost (0 = chroma and onsets only).
    public static var pitchWeight: Float {
        get { DTW.pitchWeight }
        set { DTW.pitchWeight = newValue }
    }

    public static func align(_ written: WrittenScore, features: AudioFeatures, options: AlignmentOptions = AlignmentOptions()) throws -> Alignment {
        let rate = AnalysisConfig.chromaRate
        // Active (non-silent) audio range.
        let levels = features.chromaLevelDB
        guard let peak = levels.max(), peak > -90 else { throw AlignmentError.silent }
        let thr = peak - 45
        var first = 0, last = levels.count - 1
        while first < levels.count - 3 && !(levels[first] > thr && levels[first + 1] > thr && levels[first + 2] > thr) { first += 1 }
        while last > 3 && !(levels[last] > thr && levels[last - 1] > thr) { last -= 1 }
        let a0 = max(0, first - 5), a1 = min(levels.count - 1, last + 5)
        guard a1 - a0 > Int(rate) else { throw AlignmentError.tooShort }
        let audio = FeatureSequence(chromaFrames: features.chroma[a0...a1], onsetFrames: features.onsetChroma[a0...a1],
                                    pitchFrames: features.pitch[a0...a1])

        // The recording may contain a few seconds of other sound before the first note or after the last.
        let slack = Int(slackSeconds * rate)
        let endSlack = Int((endSlackSeconds ?? slackSeconds) * rate)
        let modes: [RepeatMode] = options.repeats.map { [$0] } ?? (written.hasRepeats ? [.unfold, .none] : [.unfold])

        struct Candidate { var score: Score; var q0: Double; var q1: Double; var clock: ScoreClock; var path: DTW.Path; var partial: Bool; var shift: Int }
        var best: Candidate?
        var shift = 0
        for (mi, mode) in modes.enumerated() {
            let full = written.performanceScore(mode)
            guard !full.beats.isEmpty else { continue }
            let sc = full.restricted(fromBeat: options.fromBeat ?? 0, toBeat: options.toBeat ?? full.beats.count - 1)
            let q0 = sc.startPosition, q1 = sc.endPosition
            guard q1 > q0 else { continue }
            let clock = ScoreClock.fitted(sc, q0: q0, q1: q1, frames: audio.count)
            if mi == 0 { shift = detectTransposition(sc, q0: q0, q1: q1, clock: clock, audio: audio) }
            let seq = ScoreFeatures.make(sc, from: q0, to: q1, frame: clock, shift: shift, instrument: options.instrument)
            let closed = DTW.multiscale(seq, audio, openEnd: false, slack: slack, endSlack: endSlack)
            var cand = Candidate(score: sc, q0: q0, q1: q1, clock: clock, path: closed, partial: false, shift: shift)
            if options.allowPartial {
                // Assume the notated tempo (nominal seconds) and let the end move freely.
                let openClock = ScoreClock(score: sc, q0: q0, q1: q1, scale: rate)
                let seqOpen = ScoreFeatures.make(sc, from: q0, to: q1, frame: openClock, shift: shift, instrument: options.instrument)
                let open = DTW.multiscale(seqOpen, audio, openEnd: true, minEndFraction: 0.05, slack: slack)
                if let endRow = open.cells.last?.0 {
                    // position reached: first beat whose frame exceeds the end row
                    let reached = sc.beats.last(where: { openClock.frame($0.position) <= Double(endRow) + 1 })?.position ?? q0
                    if reached < q1 - 0.1 * (q1 - q0) && open.meanCost < closed.meanCost * 0.8 {
                        // Re-align the played portion with a fitted clock.
                        let lastBeat = sc.beats.lastIndex(where: { $0.position <= reached + 1e-6 }) ?? 0
                        let sub = full.restricted(fromBeat: sc.beats.first!.index, toBeat: max(sc.beats.first!.index, sc.beats[lastBeat].index))
                        let sq1 = sub.endPosition
                        let sclock = ScoreClock.fitted(sub, q0: q0, q1: sq1, frames: audio.count)
                        let sseq = ScoreFeatures.make(sub, from: q0, to: sq1, frame: sclock, shift: shift, instrument: options.instrument)
                        let spath = DTW.multiscale(sseq, audio, openEnd: false, slack: slack, endSlack: endSlack)
                        if spath.selectionScore < closed.selectionScore {
                            cand = Candidate(score: sub, q0: q0, q1: sq1, clock: sclock, path: spath, partial: true, shift: shift)
                        }
                    }
                }
            }
            if best == nil || cand.path.selectionScore < best!.path.selectionScore { best = cand }
        }
        guard let c = best, !c.path.cells.isEmpty else { throw AlignmentError.failed }

        // Map score frames to the first audio frame aligned to them.
        let nScore = max(1, Int(ceil(c.clock.frame(c.q1))))
        var firstAudio = [Double](repeating: -1, count: nScore)
        for (i, j) in c.path.cells where i < nScore && firstAudio[i] < 0 { firstAudio[i] = Double(j) }
        // fill gaps (rows not on the path) with the last known frame
        var lastKnown = 0.0
        for i in 0..<nScore {
            if firstAudio[i] < 0 { firstAudio[i] = lastKnown } else { lastKnown = firstAudio[i] }
        }
        func dtwTime(_ q: Double) -> Double {
            let x = c.clock.frame(q)
            let i0 = max(0, min(nScore - 1, Int(x.rounded(.down))))
            let i1 = min(nScore - 1, i0 + 1)
            let fr = x - Double(i0)
            let j = firstAudio[i0] + (firstAudio[i1] - firstAudio[i0]) * max(0, min(1, fr))
            return (Double(a0) + j) / rate
        }

        // Onset estimates
        let groups = c.score.onsetGroups().filter { $0.position >= c.q0 - 1e-6 && $0.position < c.q1 - 1e-6 }
        var onsets: [OnsetEstimate] = groups.map { g in
            let t = dtwTime(g.position)
            return OnsetEstimate(position: g.position, time: t, dtwTime: t, strength: 0, refined: false)
        }
        if refineEnabled {
            OnsetRefiner.refine(&onsets, groups: groups, features: features, shift: c.shift,
                                sigma: refineSigma, bias: options.instrument == .piano ? refineBias : options.instrument.onsetBias,
                                partials: options.instrument.partials, minStrength: options.instrument.minOnsetStrength)
        }
        let refinedFraction = onsets.isEmpty ? 0 : Double(onsets.filter { $0.refined }.count) / Double(onsets.count)

        // Beat times from onset anchors.
        var beatTimes: [Double] = []
        var interp: [Bool] = []
        let positions = onsets.map { $0.position }
        for b in c.score.beats {
            if let k = indexOf(positions, b.position) {
                beatTimes.append(onsets[k].time); interp.append(false)
            } else {
                // interpolate between neighbouring anchors
                let after = positions.firstIndex(where: { $0 > b.position }) ?? positions.count
                let before = after - 1
                if before >= 0 && after < positions.count {
                    let fr = (b.position - positions[before]) / (positions[after] - positions[before])
                    beatTimes.append(onsets[before].time + fr * (onsets[after].time - onsets[before].time))
                } else {
                    beatTimes.append(dtwTime(b.position))
                }
                interp.append(true)
            }
        }
        // enforce strictly increasing beat times
        for i in 1..<max(1, beatTimes.count) where beatTimes[i] <= beatTimes[i - 1] + 0.01 {
            beatTimes[i] = beatTimes[i - 1] + 0.01
        }
        return Alignment(score: c.score, onsets: onsets, beatTimes: beatTimes, beatInterpolated: interp,
                         pathMeanCost: Double(c.path.meanCost), transposition: c.shift,
                         tuningSemitones: features.tuningSemitones, partial: c.partial, refinedFraction: refinedFraction,
                         longestStall: Double(c.path.longestStall) / rate)
    }

    static func indexOf(_ sorted: [Double], _ x: Double) -> Int? {
        var lo = 0, hi = sorted.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if abs(sorted[mid] - x) < 1e-5 { return mid }
            if sorted[mid] < x { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }

    /// Semitone shift between score and recording (e.g. historical discs played at the wrong speed).
    static func detectTransposition(_ sc: Score, q0: Double, q1: Double, clock: ScoreClock, audio: FeatureSequence) -> Int {
        let base = ScoreFeatures.make(sc, from: q0, to: q1, frame: clock)
        var sMean = [Float](repeating: 0, count: 12), aMean = [Float](repeating: 0, count: 12)
        for i in 0..<base.count { for k in 0..<12 { sMean[k] += base.chroma[i * 12 + k] } }
        for i in 0..<audio.count { for k in 0..<12 { aMean[k] += audio.chroma[i * 12 + k] } }
        func corr(_ s: Int) -> Float {
            var d: Float = 0
            for k in 0..<12 { d += sMean[((k - s) % 12 + 12) % 12] * aMean[k] }
            return d
        }
        let scores = (0..<12).map { corr($0) }
        let bestShift = scores.indices.max { scores[$0] < scores[$1] } ?? 0
        guard bestShift != 0, scores[bestShift] > scores[0] * 1.05 else { return 0 }
        // confirm with a coarse alignment
        let shifted = ScoreFeatures.make(sc, from: q0, to: q1, frame: clock, shift: bestShift)
        let f = max(1, audio.count / 300)
        let p0 = DTW.align(base.coarsened(f), audio.coarsened(f), band: nil, openEnd: false)
        let p1 = DTW.align(shifted.coarsened(f), audio.coarsened(f), band: nil, openEnd: false)
        let s = bestShift > 6 ? bestShift - 12 : bestShift
        return p1.meanCost < p0.meanCost * 0.9 ? s : 0
    }
}

enum OnsetRefiner {
    static let partials: [(offset: Int, weight: Float)] = [(0, 1), (12, 0.8), (19, 0.6), (24, 0.5), (28, 0.4), (31, 0.3)]

    static func refine(_ onsets: inout [OnsetEstimate], groups: [(position: Double, pitches: [Int])],
                       features: AudioFeatures, shift: Int, sigma: Double, bias: Double,
                       partials: [(offset: Int, weight: Float)] = OnsetRefiner.partials, minStrength: Double = 3) {
        let rate = AnalysisConfig.onsetRate
        let half = Int((0.12 * rate).rounded())
        let lag = 2
        for (gi, g) in groups.enumerated() {
            let t0 = onsets[gi].dtwTime
            let c = Int((t0 * rate).rounded())
            let f0 = max(lag, c - half), f1 = min(features.onsetFrames - 1, c + half)
            guard f1 > f0 + 4 else { continue }
            // bands to watch: partials of the group's pitches, deduplicated, inside the band range
            var bandWeights: [Int: Float] = [:]
            for p in g.pitches {
                for h in partials {
                    let b = p + shift + h.offset
                    guard b >= AnalysisConfig.bandLow + 4, b <= AnalysisConfig.bandHigh else { continue }
                    bandWeights[b] = max(bandWeights[b] ?? 0, h.weight)
                }
            }
            guard !bandWeights.isEmpty else { continue }
            var s = [Float](repeating: 0, count: f1 - f0 + 1)
            for f in f0...f1 {
                var v: Float = 0
                for (b, w) in bandWeights {
                    let d = sqrt(features.band(b, frame: f)) - sqrt(features.band(b, frame: f - lag))
                    if d > 0 { v += w * d }
                }
                s[f - f0] = v
            }
            let sorted = s.sorted()
            let median = sorted[sorted.count / 2]
            var bestF = -1
            var bestV: Float = 0
            for f in f0...f1 {
                let dt = Double(f) / rate - t0
                let g = Float(exp(-0.5 * (dt / sigma) * (dt / sigma)))
                let v = s[f - f0] * g
                if v > bestV { bestV = v; bestF = f }
            }
            guard bestF >= 0 else { continue }
            let peak = s[bestF - f0]
            let strength = Double(peak / (median + 1e-9 * (sorted.last ?? 1) + 1e-12))
            onsets[gi].strength = strength
            if strength >= minStrength {
                // parabolic interpolation around the peak
                var delta = 0.0
                if bestF > f0 && bestF < f1 {
                    let a = Double(s[bestF - f0 - 1]), b = Double(s[bestF - f0]), cc = Double(s[bestF - f0 + 1])
                    let den = a - 2 * b + cc
                    if abs(den) > 1e-12 { delta = max(-0.5, min(0.5, 0.5 * (a - cc) / den)) }
                }
                onsets[gi].time = (Double(bestF) + delta - Double(lag) / 2) / rate + bias
                onsets[gi].refined = true
            }
        }
        // keep onset times strictly increasing; fall back to DTW times where refinement conflicts
        for i in 1..<max(1, onsets.count) where onsets[i].time <= onsets[i - 1].time + 0.005 {
            if onsets[i].refined && onsets[i].dtwTime > onsets[i - 1].time + 0.005 {
                onsets[i].time = onsets[i].dtwTime
                onsets[i].refined = false
            } else {
                onsets[i].time = onsets[i - 1].time + 0.005
                onsets[i].refined = false
            }
        }
    }
}

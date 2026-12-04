import Foundation

/// One stretch of time on the grid of a report: a beat of the score, or the time between two onsets of the model.
public struct TimingSegment: Codable, Hashable, Sendable {
    public var index: Int
    /// Beat label ("12.3") when the grid comes from a score.
    public var label: String?
    /// Seconds in this recording.
    public var start: Double
    public var end: Double
    /// Seconds in the model recording (comparison), nil for a report on the score alone.
    public var refStart: Double?
    public var refEnd: Double?
    /// Time taken relative to the surrounding pace (1 = as expected, 1.2 = 20 % longer).
    /// On the score: relative to the recording's own pace in the surrounding beats.
    /// Against a model: relative to the model, after removing the overall difference in pace.
    public var stretch: Double?
    /// Attack level relative to the recording's median (dB), and the model's.
    public var level: Double?
    public var refLevel: Double?

    public var duration: Double { end - start }
    public var refDuration: Double? { refStart.flatMap { s in refEnd.map { $0 - s } } }
}

/// A named piece of timing that a teacher would put into words.
public struct ExpressiveMark: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// ため: several beats in a row take more time, typically before an arrival.
        case tame
        /// 伸ばし: one beat or note held clearly longer than its neighbours.
        case lengthening
        /// 間: the sound stops or dies away between notes, for longer than the music around it moves.
        case pause
        /// 勢い: several beats in a row move ahead (less time), often growing louder.
        case momentum
    }
    public var kind: Kind
    public var fromSegment: Int
    public var toSegment: Int
    /// Seconds in this recording.
    public var start: Double
    public var end: Double
    /// Seconds in the model recording, when compared with one.
    public var refStart: Double?
    public var refEnd: Double?
    /// tame, lengthening: extra time as a fraction (0.18 = 18 % longer); momentum: time saved as a fraction;
    /// pause: length in seconds.
    public var amount: Double
    /// pause: length of the matching pause in the model (0 when the model has none there).
    public var refAmount: Double?
    /// momentum: the level rose by 3 dB or more across the span.
    public var crescendo: Bool

    public var id: String { "\(kind.rawValue)-\(fromSegment)-\(toSegment)-\(Int(start * 100))" }
}

/// Timing and dynamics of one recording, on the beats of its score or against a model recording.
public struct TimingReport: Codable, Hashable, Sendable {
    public enum Basis: String, Codable, Sendable {
        /// The recording's own timing, measured on the beats of its score.
        case score
        /// The recording against a model recording (or against another curve on the same score).
        case model
    }
    public var basis: Basis
    public var segments: [TimingSegment]
    public var expressions: [ExpressiveMark]
    /// score: median tempo (beats per minute); model: the recording's duration over the model's, on the matched span.
    public var pace: Double
    /// How much the timing moves: median absolute deviation of the stretch from 1, as a fraction.
    public var rubato: Double
    public var confidence: Double
}

public enum Timing {
    // Thresholds of the named expressions (see docs/EXPRESSIONS.md).
    nonisolated(unsafe) public static var tameThreshold = 0.10
    nonisolated(unsafe) public static var tameMean = 0.12
    nonisolated(unsafe) public static var lengtheningThreshold = 0.25
    nonisolated(unsafe) public static var momentumThreshold = 0.08
    nonisolated(unsafe) public static var momentumMean = 0.10
    nonisolated(unsafe) public static var pauseDifference = 0.15

    // MARK: on the score

    /// A recording's own timing on the beats of its score: where it takes time and moves ahead, relative to its own pace
    /// over the surrounding ±8 beats. `profile` adds the pauses heard in the recording.
    public static func report(_ curve: PerformanceCurve, profile: RecordingProfile? = nil) -> TimingReport {
        let beats = curve.beats
        var segs: [TimingSegment] = []
        let qpm = beats.map { $0.qpm }
        for (i, b) in beats.enumerated() {
            let end = i + 1 < beats.count ? beats[i + 1].time : b.time + (b.qpm.map { 60 / $0 } ?? 0.5)
            segs.append(TimingSegment(index: b.index, label: b.label, start: b.time, end: end, refStart: nil, refEnd: nil,
                                      stretch: nil, level: b.relLevel, refLevel: nil))
        }
        // seconds per quarter, relative to the local median
        let spq: [Double?] = qpm.map { $0.map { 60 / $0 } }
        let local = localMedian(spq, radius: 8)
        for i in segs.indices {
            if let v = spq[i], let m = local[i], m > 0 { segs[i].stretch = v / m }
        }
        var ex = detect(segs)
        if let p = profile { ex += pauses(p.pauses, in: segs) }
        ex.sort { $0.start < $1.start }
        let bpms = beats.compactMap { $0.bpm }.sorted()
        return TimingReport(basis: .score, segments: segs, expressions: ex, pace: bpms.isEmpty ? 0 : bpms[bpms.count / 2],
                            rubato: spread(segs), confidence: curve.confidence)
    }

    /// Two curves on the same score, beat by beat: where `take` takes more or less time than `model`.
    public static func compare(_ take: PerformanceCurve, with model: PerformanceCurve,
                               takeProfile: RecordingProfile? = nil, modelProfile: RecordingProfile? = nil) -> TimingReport {
        var byIndex: [Int: (Double, Double, Double)] = [:]   // time, next time, relLevel
        for (i, b) in model.beats.enumerated() where i + 1 < model.beats.count {
            byIndex[b.index] = (b.time, model.beats[i + 1].time, b.relLevel)
        }
        var segs: [TimingSegment] = []
        for (i, b) in take.beats.enumerated() where i + 1 < take.beats.count {
            guard let m = byIndex[b.index], take.beats[i + 1].index == b.index + 1 else { continue }
            segs.append(TimingSegment(index: b.index, label: b.label, start: b.time, end: take.beats[i + 1].time,
                                      refStart: m.0, refEnd: m.1, stretch: nil, level: b.relLevel, refLevel: m.2))
        }
        relativeStretch(&segs)
        var ex = detect(segs)
        if let tp = takeProfile, let mp = modelProfile {
            ex += comparePauses(take: tp.pauses, model: mp.pauses, segments: segs) { t in
                interpolateRef(t, segs)
            }
        }
        ex.sort { $0.start < $1.start }
        return TimingReport(basis: .model, segments: segs, expressions: ex, pace: paceRatio(segs),
                            rubato: spread(segs), confidence: min(take.confidence, model.confidence))
    }

    // MARK: against a model recording

    /// A take against a model recording, without a score: the grid is the model's onsets, at least `minSpacing` apart.
    public static func compare(_ map: TimeMap, take: RecordingProfile, model: RecordingProfile,
                               minSpacing: Double = 0.3) -> TimingReport {
        // grid: matching instants confirmed in the take where possible, spaced like beats
        var grid: [(Double, Double)] = []
        for k in map.model.indices {
            let m = map.model[k], t = map.take[k]
            if let last = grid.last, m - last.0 < minSpacing { continue }
            grid.append((m, t))
        }
        let medModel = median(model.onsets.map { model.attackLevel(at: $0) })
        let medTake = median(take.onsets.map { take.attackLevel(at: $0) })
        var segs: [TimingSegment] = []
        for k in 0..<max(0, grid.count - 1) {
            let (m0, t0) = grid[k], (m1, t1) = grid[k + 1]
            segs.append(TimingSegment(index: k, label: nil, start: t0, end: t1, refStart: m0, refEnd: m1, stretch: nil,
                                      level: take.attackLevel(at: t0) - medTake, refLevel: model.attackLevel(at: m0) - medModel))
        }
        relativeStretch(&segs)
        var ex = detect(segs)
        ex += comparePauses(take: take.pauses, model: model.pauses, segments: segs) { map.modelTime(atTake: $0) }
        ex.sort { $0.start < $1.start }
        return TimingReport(basis: .model, segments: segs, expressions: ex, pace: paceRatio(segs), rubato: spread(segs),
                            confidence: map.confidence)
    }

    /// How many of `others` show the same kind of expression at the same place (overlapping in the model's time,
    /// or in beats on the score). Several takes that agree point to an intended expression; a lone one, to an accident.
    public static func recurrence(_ e: ExpressiveMark, in others: [TimingReport]) -> Int {
        others.filter { r in
            r.expressions.contains { o in
                guard o.kind == e.kind else { return false }
                if let a0 = e.refStart, let a1 = e.refEnd, let b0 = o.refStart, let b1 = o.refEnd {
                    return min(a1, b1) - max(a0, b0) > -0.05
                }
                return min(e.toSegment, o.toSegment) >= max(e.fromSegment, o.fromSegment)
            }
        }.count
    }

    // MARK: detection

    static func relativeStretch(_ segs: inout [TimingSegment]) {
        let ratio: [Double?] = segs.map { s in
            guard let rd = s.refDuration, rd > 0.02, s.duration > 0.005 else { return nil }
            return s.duration / rd
        }
        let local = localMedian(ratio, radius: 12)
        for i in segs.indices {
            if let r = ratio[i], let m = local[i], m > 0 { segs[i].stretch = r / m }
        }
    }

    /// Named expressions from the stretch of each segment.
    static func detect(_ segs: [TimingSegment]) -> [ExpressiveMark] {
        var out: [ExpressiveMark] = []
        var i = 0
        while i < segs.count {
            guard let s = segs[i].stretch else { i += 1; continue }
            if s - 1 >= tameThreshold {
                var j = i
                while j + 1 < segs.count, let n = segs[j + 1].stretch, n - 1 >= tameThreshold { j += 1 }
                let vals = (i...j).compactMap { segs[$0].stretch }
                let mean = vals.reduce(0, +) / Double(vals.count)
                if j == i {
                    if s - 1 >= lengtheningThreshold { out.append(make(.lengthening, segs, i, j, amount: s - 1)) }
                } else if mean - 1 >= tameMean {
                    out.append(make(.tame, segs, i, j, amount: mean - 1))
                }
                i = j + 1
            } else if 1 - s >= momentumThreshold {
                var j = i
                while j + 1 < segs.count, let n = segs[j + 1].stretch, 1 - n >= momentumThreshold { j += 1 }
                let vals = (i...j).compactMap { segs[$0].stretch }
                let mean = vals.reduce(0, +) / Double(vals.count)
                if j - i >= 2 && 1 - mean >= momentumMean {
                    var e = make(.momentum, segs, i, j, amount: 1 - mean)
                    if let a = segs[i].level, let b = segs[j].level { e.crescendo = b - a >= 3 }
                    out.append(e)
                }
                i = j + 1
            } else {
                i += 1
            }
        }
        return out
    }

    static func make(_ kind: ExpressiveMark.Kind, _ segs: [TimingSegment], _ i: Int, _ j: Int, amount: Double) -> ExpressiveMark {
        ExpressiveMark(kind: kind, fromSegment: segs[i].index, toSegment: segs[j].index, start: segs[i].start, end: segs[j].end,
                   refStart: segs[i].refStart, refEnd: segs[j].refEnd, amount: amount, refAmount: nil, crescendo: false)
    }

    static func segmentIndex(at t: Double, _ segs: [TimingSegment]) -> Int {
        segs.last { $0.start <= t + 1e-6 }?.index ?? segs.first?.index ?? 0
    }

    static func pauses(_ ps: [Pause], in segs: [TimingSegment]) -> [ExpressiveMark] {
        ps.map { p in
            let a = segmentIndex(at: p.start, segs), b = segmentIndex(at: max(p.start, p.end - 0.01), segs)
            return ExpressiveMark(kind: .pause, fromSegment: a, toSegment: b, start: p.start, end: p.end, refStart: nil, refEnd: nil,
                              amount: p.length, refAmount: nil, crescendo: false)
        }
    }

    /// Pauses that differ from the model's at the same place by `pauseDifference` or more, or that only one of them has.
    static func comparePauses(take: [Pause], model: [Pause], segments segs: [TimingSegment],
                              modelTime: (Double) -> Double) -> [ExpressiveMark] {
        guard let first = segs.first, let last = segs.last else { return [] }
        var out: [ExpressiveMark] = []
        var used = Set<Int>()
        for p in take where p.start >= first.start - 0.05 && p.end <= last.end + 0.05 {
            let ms = modelTime(p.start), me = modelTime(p.end)
            let match = model.indices.first { k in !used.contains(k) && min(me, model[k].end) - max(ms, model[k].start) > -0.1 }
            let refLen = match.map { model[$0].length } ?? 0
            if let k = match { used.insert(k) }
            guard abs(p.length - refLen) >= pauseDifference else { continue }
            let a = segmentIndex(at: p.start, segs), b = segmentIndex(at: max(p.start, p.end - 0.01), segs)
            out.append(ExpressiveMark(kind: .pause, fromSegment: a, toSegment: b, start: p.start, end: p.end,
                                  refStart: match.map { model[$0].start } ?? ms, refEnd: match.map { model[$0].end } ?? me,
                                  amount: p.length, refAmount: refLen, crescendo: false))
        }
        // pauses in the model where the take kept going
        let firstRef = first.refStart ?? 0, lastRef = last.refEnd ?? .infinity
        for (k, p) in model.enumerated() where !used.contains(k) && p.start >= firstRef && p.end <= lastRef && p.length >= pauseDifference {
            // take time of the model pause: invert through the segments
            let ts = takeTime(p.start, segs), te = takeTime(p.end, segs)
            let a = segmentIndex(at: ts, segs), b = segmentIndex(at: max(ts, te - 0.01), segs)
            out.append(ExpressiveMark(kind: .pause, fromSegment: a, toSegment: b, start: ts, end: max(ts, te),
                                  refStart: p.start, refEnd: p.end, amount: 0, refAmount: p.length, crescendo: false))
        }
        return out
    }

    static func takeTime(_ ref: Double, _ segs: [TimingSegment]) -> Double {
        let xs = segs.compactMap { $0.refStart } + [segs.last?.refEnd].compactMap { $0 }
        let ys = segs.map { $0.start } + [segs.last?.end].compactMap { $0 }
        guard xs.count == ys.count, !xs.isEmpty else { return ref }
        return TimeMap.interpolate(ref, xs, ys)
    }

    static func interpolateRef(_ t: Double, _ segs: [TimingSegment]) -> Double {
        let xs = segs.map { $0.start } + [segs.last?.end].compactMap { $0 }
        let ys = segs.compactMap { $0.refStart } + [segs.last?.refEnd].compactMap { $0 }
        guard xs.count == ys.count, !xs.isEmpty else { return t }
        return TimeMap.interpolate(t, xs, ys)
    }

    // MARK: helpers

    static func localMedian(_ v: [Double?], radius: Int) -> [Double?] {
        v.indices.map { i in
            let w = v[max(0, i - radius)...min(v.count - 1, i + radius)].compactMap { $0 }.sorted()
            return w.isEmpty ? nil : w[w.count / 2]
        }
    }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s[s.count / 2]
    }

    static func spread(_ segs: [TimingSegment]) -> Double {
        median(segs.compactMap { $0.stretch }.map { abs($0 - 1) })
    }

    static func paceRatio(_ segs: [TimingSegment]) -> Double {
        let t = segs.reduce(0) { $0 + $1.duration }
        let r = segs.reduce(0) { $0 + ($1.refDuration ?? 0) }
        return r > 0 ? t / r : 1
    }
}

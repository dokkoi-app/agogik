import Foundation

public let agogikEngineVersion = "agogik-core 1.1.0"

/// One beat of a measured performance.
public struct BeatMeasurement: Codable, Hashable, Sendable {
    /// Index of the beat in the performance score's beat grid.
    public var index: Int
    public var measure: String
    public var beat: Int
    public var pass: Int
    /// Score position in quarter notes.
    public var position: Double
    /// Onset time in seconds from the start of the recording.
    public var time: Double
    /// Local tempo from this beat to the next, in beats per minute of the notated beat unit.
    public var bpm: Double?
    /// Same, in quarter notes per minute.
    public var qpm: Double?
    /// A-weighted attack level in dBFS.
    public var level: Double
    /// Level relative to the performance's median beat level, in dB.
    public var relLevel: Double
    /// True when no note starts on this beat and the time was interpolated.
    public var interpolated: Bool
    /// True when the time was corrected by hand (see `BeatEditing`). nil in curves measured before corrections existed.
    public var edited: Bool? = nil

    public var label: String { "\(measure)\(pass > 1 ? String(repeating: "'", count: pass - 1) : "").\(beat)" }
}

public enum CurveSource: String, Codable, Sendable {
    case selfPerformance = "self"   // the user's own playing
    case reference                   // public-domain historical recording shipped with the app
    case imported                    // a recording the user imported (not their own)
}

/// A measured performance: tempo and dynamics per beat, indexed on the score's beat grid.
public struct PerformanceCurve: Codable, Hashable, Sendable, Identifiable {
    public var format = "agogik.performance/1"
    public var id: String
    public var pieceKey: String
    public var title: String
    public var composer: String
    public var source: CurveSource
    public var performer: String?
    public var year: Int?
    public var engine: String
    public var repeatMode: RepeatMode
    /// Number of beats in the full grid of this pieceKey.
    public var gridBeats: Int
    public var medianBPM: Double
    public var tuningCents: Double
    public var transposition: Int
    public var confidence: Double
    public var flags: [String]
    public var beats: [BeatMeasurement]

    public var isLowConfidence: Bool { confidence < Quality.threshold }
}

public enum Quality {
    /// Curves below this confidence are marked and left out of distributions.
    public static let threshold = 0.5

    /// Confidence in [0, 1] from alignment cost, onset evidence, tempo plausibility and stalls.
    /// Calibrated on the development split: correctly paired recordings have mean path cost 0.5-0.9,
    /// recordings aligned to the wrong score 1.1-1.4 (see docs/ACCURACY.md).
    public static func confidence(pathCost: Double, refinedFraction: Double, outlierFraction: Double,
                                  longestStall: Double = 0) -> Double {
        let costTerm = 1 / (1 + exp((pathCost - 0.98) / 0.05))
        let evidence = min(1, max(0, (refinedFraction - 0.5) / 0.4))
        let plaus = max(0, 1 - 4 * outlierFraction)
        let stall = 1 - 0.5 * min(1, max(0, (longestStall - 6) / 14))
        return max(0, min(1, costTerm * (0.6 + 0.4 * evidence) * plaus * stall))
    }

    /// Beats whose tempo differs from the median of the neighbouring ±4 beats by more than a factor of 2.2.
    /// Returns one flag per input element (nil tempi are never outliers).
    public static func outlierMask(_ bpm: [Double?]) -> [Bool] {
        let idx = bpm.indices.filter { bpm[$0] != nil }
        var mask = [Bool](repeating: false, count: bpm.count)
        guard idx.count > 4 else { return mask }
        let v = idx.map { bpm[$0]! }
        for i in 0..<v.count {
            let w = v[max(0, i - 4)...min(v.count - 1, i + 4)].sorted()
            let med = w[w.count / 2]
            if v[i] > med * 2.2 || v[i] < med / 2.2 { mask[idx[i]] = true }
        }
        return mask
    }

    /// Fraction of beats with a tempo that are outliers (see `outlierMask`).
    public static func outlierFraction(_ bpm: [Double?]) -> Double {
        let n = bpm.compactMap { $0 }.count
        guard n > 4 else { return 0 }
        return Double(outlierMask(bpm).filter { $0 }.count) / Double(n)
    }
}

public enum Analyzer {
    /// Full pipeline: features, alignment, tempo and dynamics per beat.
    public static func analyze(_ written: WrittenScore, samples: [Float], options: AlignmentOptions = AlignmentOptions(),
                               source: CurveSource, performer: String? = nil, year: Int? = nil,
                               progress: ((Double) -> Void)? = nil) throws -> PerformanceCurve {
        let features = FeatureExtractor.extract(samples: samples) { p in progress?(0.85 * p) }
        let alignment = try Aligner.align(written, features: features, options: options)
        progress?(0.97)
        let fullGrid = written.performanceScore(alignment.score.repeatMode).beats.count
        let curve = makeCurve(alignment, features: features, gridBeats: fullGrid, source: source,
                              performer: performer, year: year)
        progress?(1)
        return curve
    }

    public static func makeCurve(_ a: Alignment, features: AudioFeatures, gridBeats: Int, source: CurveSource,
                                 performer: String?, year: Int?) -> PerformanceCurve {
        let beats = a.score.beats
        let rate = AnalysisConfig.onsetRate
        var out: [BeatMeasurement] = []
        // Beat unit length (quarters) per measure: the notated beat.
        for (i, b) in beats.enumerated() {
            let t = a.beatTimes[i]
            var bpm: Double?
            var qpm: Double?
            if i + 1 < beats.count {
                let ioi = a.beatTimes[i + 1] - t
                if ioi > 0.02 {
                    let m = a.score.measures[b.measure]
                    let compound = m.beatType >= 8 && m.beats > 3 && m.beats % 3 == 0
                    let unit = (compound ? 3.0 : 1.0) * 4.0 / Double(m.beatType)
                    let span = beats[i + 1].position - b.position
                    qpm = 60 * span / ioi
                    bpm = 60 * (span / unit) / ioi
                }
            }
            // attack level: max A-weighted level shortly after the onset
            let next = i + 1 < beats.count ? a.beatTimes[i + 1] : t + 0.5
            let w = min(0.25, max(0.05, (next - t) * 0.8))
            let f0 = max(0, Int(((t - 0.02) * rate).rounded()))
            let f1 = min(features.levelDB.count - 1, Int(((t + w) * rate).rounded()))
            var lv: Float = -120
            if f1 >= f0 { for f in f0...f1 { lv = max(lv, features.levelDB[f]) } }
            out.append(BeatMeasurement(index: b.index, measure: b.measureNumber, beat: b.beatInMeasure, pass: b.pass,
                                       position: b.position, time: t, bpm: bpm, qpm: qpm, level: Double(lv),
                                       relLevel: 0, interpolated: a.beatInterpolated[i]))
        }
        let levels = out.map { $0.level }.sorted()
        let medLevel = levels.isEmpty ? 0 : levels[levels.count / 2]
        for i in out.indices { out[i].relLevel = out[i].level - medLevel }
        let rawBPM = out.map { $0.bpm }
        let outliers = Quality.outlierFraction(rawBPM)
        // An implausible local tempo is an alignment glitch, not playing: keep the beat time, drop its tempo.
        for (i, bad) in Quality.outlierMask(rawBPM).enumerated() where bad { out[i].bpm = nil; out[i].qpm = nil }
        let bpms = out.compactMap { $0.bpm }.sorted()
        let medBPM = bpms.isEmpty ? 0 : bpms[bpms.count / 2]
        let conf = Quality.confidence(pathCost: a.pathMeanCost, refinedFraction: a.refinedFraction,
                                      outlierFraction: outliers, longestStall: a.longestStall)
        var flags: [String] = []
        if conf < Quality.threshold { flags.append("low-confidence") }
        if a.partial { flags.append("partial") }
        if a.transposition != 0 { flags.append("transposed") }
        return PerformanceCurve(id: UUID().uuidString.lowercased(), pieceKey: a.score.key, title: a.score.title,
                                composer: a.score.composer, source: source, performer: performer, year: year,
                                engine: agogikEngineVersion, repeatMode: a.score.repeatMode, gridBeats: gridBeats,
                                medianBPM: medBPM, tuningCents: a.tuningSemitones * 100, transposition: a.transposition,
                                confidence: conf, flags: flags, beats: out)
    }
}

// MARK: - Comparison

public struct Deviation: Hashable, Sendable {
    public enum Kind: String, Sendable { case rushed, heldBack, louder, softer }
    public var kind: Kind
    public var fromBeat: Int
    public var toBeat: Int
    /// Mean relative difference over the span: tempo as a ratio - 1, level in dB.
    public var amount: Double
}

public enum Compare {
    /// Tempo normalised by the performance's median (1 = its own average pace), per beat index.
    public static func relativeTempo(_ c: PerformanceCurve) -> [Int: Double] {
        var out: [Int: Double] = [:]
        guard c.medianBPM > 0 else { return out }
        for b in c.beats { if let v = b.bpm { out[b.index] = v / c.medianBPM } }
        return out
    }

    /// Smoothed values over a centred window of `radius` beats.
    public static func smooth(_ v: [Int: Double], radius: Int) -> [Int: Double] {
        guard radius > 0 else { return v }
        var out: [Int: Double] = [:]
        for (i, _) in v {
            var s = 0.0, n = 0.0
            for k in (i - radius)...(i + radius) { if let x = v[k] { s += x; n += 1 } }
            out[i] = s / n
        }
        return out
    }

    /// Spans where `a` moves faster or slower than `b` (both normalised to their own pace),
    /// or plays louder or softer (relative levels). Threshold: 8 % tempo, 3 dB level, at least 2 beats.
    public static func deviations(_ a: PerformanceCurve, against b: PerformanceCurve,
                                  tempoThreshold: Double = 0.08, levelThreshold: Double = 3) -> [Deviation] {
        let ra = smooth(relativeTempo(a), radius: 1), rb = smooth(relativeTempo(b), radius: 1)
        var tempo: [Int: Double] = [:]
        for (i, x) in ra { if let y = rb[i], y > 0 { tempo[i] = x / y - 1 } }
        var la: [Int: Double] = [:], lb: [Int: Double] = [:]
        for x in a.beats { la[x.index] = x.relLevel }
        for x in b.beats { lb[x.index] = x.relLevel }
        var level: [Int: Double] = [:]
        for (i, x) in smooth(la, radius: 1) { if let y = smooth(lb, radius: 1)[i] { level[i] = x - y } }
        var result = spans(tempo, threshold: tempoThreshold, up: .rushed, down: .heldBack)
        result += spans(level, threshold: levelThreshold, up: .louder, down: .softer)
        return result.sorted { abs($0.amount) * Double($0.toBeat - $0.fromBeat + 1) > abs($1.amount) * Double($1.toBeat - $1.fromBeat + 1) }
    }

    static func spans(_ v: [Int: Double], threshold: Double, up: Deviation.Kind, down: Deviation.Kind) -> [Deviation] {
        let keys = v.keys.sorted()
        var out: [Deviation] = []
        var cur: (kind: Deviation.Kind, from: Int, to: Int, sum: Double, n: Int)?
        func flush() {
            if let c = cur, c.to - c.from >= 1 {
                out.append(Deviation(kind: c.kind, fromBeat: c.from, toBeat: c.to, amount: c.sum / Double(c.n)))
            }
            cur = nil
        }
        for k in keys {
            let x = v[k]!
            let kind: Deviation.Kind? = x > threshold ? up : (x < -threshold ? down : nil)
            if let kd = kind {
                if let c = cur, c.kind == kd, k == c.to + 1 {
                    cur = (kd, c.from, k, c.sum + x, c.n + 1)
                } else { flush(); cur = (kd, k, k, x, 1) }
            } else { flush() }
        }
        flush()
        return out
    }

    /// Where a value lies within a sample of values: fraction of the sample below it (0...1).
    public static func percentile(_ x: Double, in sample: [Double]) -> Double {
        guard !sample.isEmpty else { return 0.5 }
        let below = sample.filter { $0 < x }.count
        let equal = sample.filter { $0 == x }.count
        return (Double(below) + 0.5 * Double(equal)) / Double(sample.count)
    }
}

// MARK: - Export

public enum CurveExport {
    public static let csvHeader = "piece_key,title,composer,source,performer,engine,beat_index,measure,beat,pass,score_position_quarters,time_s,tempo_bpm,tempo_qpm,level_dbfs,level_rel_db,interpolated,edited"

    public static func csv(_ curves: [PerformanceCurve]) -> String {
        var lines = [csvHeader]
        for c in curves {
            for b in c.beats {
                let cols: [String] = [
                    c.pieceKey, quote(c.title), quote(c.composer), c.source.rawValue, quote(c.performer ?? ""), quote(c.engine),
                    "\(b.index)", quote(b.measure), "\(b.beat)", "\(b.pass)", fmt(b.position, 4), fmt(b.time, 4),
                    b.bpm.map { fmt($0, 2) } ?? "", b.qpm.map { fmt($0, 2) } ?? "", fmt(b.level, 2), fmt(b.relLevel, 2),
                    b.interpolated ? "1" : "0", b.edited == true ? "1" : "0"
                ]
                lines.append(cols.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func quote(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") { return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return s
    }

    static func fmt(_ v: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", v) }

    public static func json(_ curve: PerformanceCurve) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(curve)
    }
}

import XCTest
#if canImport(FoundationXML)
import FoundationXML
#endif
@testable import AgogikCore

/// A small MusicXML score: 4/4, a two-measure repeated section and a closing measure, one note per beat.
private func scoreXML(pitches: [Int], measures: Int, repeatEnd: Int? = nil, tempo: Double = 100) -> Data {
    let names = ["C", "C", "D", "D", "E", "F", "F", "G", "G", "A", "A", "B"]
    let alters = [0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1, 0]
    var xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <score-partwise version="3.1"><work><work-title>Test</work-title></work>
    <identification><creator type="composer">Nobody</creator></identification>
    <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list><part id="P1">
    """
    var k = 0
    for m in 1...measures {
        xml += "<measure number=\"\(m)\">"
        if m == 1 {
            xml += "<attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>"
            xml += "<direction><sound tempo=\"\(tempo)\"/></direction>"
        }
        for _ in 0..<4 {
            let p = pitches[k % pitches.count]; k += 1
            let alter = alters[p % 12] != 0 ? "<alter>1</alter>" : ""
            xml += "<note><pitch><step>\(names[p % 12])</step>\(alter)<octave>\(p / 12 - 1)</octave></pitch><duration>1</duration><type>quarter</type></note>"
        }
        if m == repeatEnd { xml += "<barline location=\"right\"><repeat direction=\"backward\"/></barline>" }
        xml += "</measure>"
    }
    return Data((xml + "</part></score-partwise>").utf8)
}

/// Piano-like tone: decaying harmonics.
private func render(pitches: [Int], onsets: [Double], sampleRate: Double = AnalysisConfig.sampleRate) -> [Float] {
    let total = Int(((onsets.last ?? 0) + 2.5) * sampleRate)
    var out = [Float](repeating: 0, count: total)
    for (p, t0) in zip(pitches, onsets) {
        let f = 440 * pow(2, Double(p - 69) / 12)
        let start = Int(t0 * sampleRate), len = Int(1.2 * sampleRate)
        for i in 0..<len where start + i < total {
            let t = Double(i) / sampleRate
            var v = 0.0
            for h in 1...6 { v += sin(2 * .pi * f * Double(h) * t) * exp(-t * (2.5 + Double(h))) / Double(h) }
            let attack = min(1, t / 0.004)
            out[start + i] += Float(0.18 * attack * v)
        }
    }
    // a little noise floor so silence is not exactly zero
    var seed: UInt64 = 42
    for i in out.indices {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        out[i] += Float(Double(seed >> 40) / Double(1 << 24) - 0.5) * 0.0004
    }
    return out
}

final class ParserTests: XCTestCase {
    func testRepeatUnfolding() throws {
        let w = try MusicXML.parse(data: scoreXML(pitches: [60, 62, 64, 65], measures: 3, repeatEnd: 2))
        XCTAssertEqual(w.measures.count, 3)
        XCTAssertTrue(w.hasRepeats)
        XCTAssertEqual(w.performanceScore(.none).beats.count, 12)
        XCTAssertEqual(w.performanceScore(.unfold).beats.count, 20)
        XCTAssertNotEqual(w.performanceScore(.none).key, w.performanceScore(.unfold).key)
        XCTAssertEqual(w.measures[0].tempoQPM, 100)
    }

    func testFingerprintIgnoresTitle() throws {
        let a = try MusicXML.parse(data: scoreXML(pitches: [60, 64, 67], measures: 2))
        var b = a
        b.title = "Renamed"
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        let c = try MusicXML.parse(data: scoreXML(pitches: [60, 64, 68], measures: 2))
        XCTAssertNotEqual(a.fingerprint, c.fingerprint)
    }
}

final class AlignmentTests: XCTestCase {
    /// A rubato performance of a synthetic score: the measured beat times must match the rendered ones.
    func testRubatoPerformanceIsRecovered() throws {
        let melody = [60, 64, 67, 72, 71, 67, 65, 62, 64, 69, 72, 76, 74, 71, 67, 59]
        let measures = 8
        let w = try MusicXML.parse(data: scoreXML(pitches: melody, measures: measures))
        let n = measures * 4
        var t = 1.0, onsets: [Double] = []
        for i in 0..<n {
            onsets.append(t)
            // accelerate in the first half, broaden towards the end
            let ioi = 0.6 - 0.15 * sin(Double(i) / Double(n) * .pi) + (i > n - 6 ? 0.12 * Double(i - (n - 6)) : 0)
            t += ioi
        }
        let pitches = (0..<n).map { melody[$0 % melody.count] }
        let audio = render(pitches: pitches, onsets: onsets)
        let curve = try Analyzer.analyze(w, samples: audio, source: .selfPerformance)
        XCTAssertEqual(curve.beats.count, n)
        let errors = zip(curve.beats, onsets).map { abs($0.time - $1) }.sorted()
        XCTAssertLessThan(errors[errors.count / 2], 0.025, "median beat error")
        XCTAssertLessThan(errors[Int(Double(errors.count) * 0.9)], 0.06, "90th percentile beat error")
        XCTAssertGreaterThan(curve.confidence, Quality.threshold)
        // the ritardando at the end must show up as slower tempo
        let early: [Double] = curve.beats[10..<16].compactMap { $0.bpm }
        let late: [Double] = curve.beats[(n - 4)..<(n - 1)].compactMap { $0.bpm }
        let earlyMean = early.reduce(0, +) / Double(early.count)
        let lateMean = late.reduce(0, +) / Double(late.count)
        XCTAssertGreaterThan(earlyMean, 1.3 * lateMean)
    }

    /// The wrong score for a recording must be flagged.
    func testWrongScoreHasLowConfidence() throws {
        let melody = [60, 64, 67, 72, 71, 67, 65, 62]
        let other = [61, 66, 70, 63, 68, 58, 73, 66]
        let wrong = try MusicXML.parse(data: scoreXML(pitches: other, measures: 6))
        let onsets = (0..<24).map { 1.0 + Double($0) * 0.55 }
        let audio = render(pitches: (0..<24).map { melody[$0 % melody.count] }, onsets: onsets)
        let curve = try Analyzer.analyze(wrong, samples: audio, source: .imported)
        XCTAssertLessThan(curve.confidence, Quality.threshold)
        XCTAssertTrue(curve.flags.contains("low-confidence"))
    }
}

final class CurveTests: XCTestCase {
    func testOutlierMask() {
        let v: [Double?] = [100, 102, 98, 101, 400, 99, nil, 100, 103, 40, 101]
        let mask = Quality.outlierMask(v)
        XCTAssertEqual(mask.count, v.count)
        XCTAssertEqual(mask.enumerated().filter(\.element).map(\.offset), [4, 9])
        XCTAssertEqual(Quality.outlierFraction(v), 0.2, accuracy: 1e-9)
    }

    func testConfidenceIsMonotoneInCost() {
        let good = Quality.confidence(pathCost: 0.7, refinedFraction: 0.9, outlierFraction: 0)
        let bad = Quality.confidence(pathCost: 1.2, refinedFraction: 0.9, outlierFraction: 0)
        XCTAssertGreaterThan(good, 0.9)
        XCTAssertLessThan(bad, 0.05)
    }
}

/// Violin-like tone: sustained harmonics with vibrato and a soft bow attack.
private func renderBowed(pitches: [Int], onsets: [Double], sampleRate: Double = AnalysisConfig.sampleRate) -> [Float] {
    let total = Int(((onsets.last ?? 0) + 1.5) * sampleRate)
    var out = [Float](repeating: 0, count: total)
    for (k, (p, t0)) in zip(pitches, onsets).enumerated() {
        let f = 440 * pow(2, Double(p - 69) / 12)
        let end = k + 1 < onsets.count ? onsets[k + 1] : t0 + 1
        let start = Int(t0 * sampleRate), len = Int((end - t0) * sampleRate)
        var phase = 0.0
        for i in 0..<len where start + i < total {
            let t = Double(i) / sampleRate
            let vib = 1 + 0.004 * sin(2 * .pi * 5.5 * t)
            phase += 2 * .pi * f * vib / sampleRate
            var v = 0.0
            for h in 1...8 { v += sin(phase * Double(h)) / Double(h) }
            let attack = min(1, t / 0.03), release = min(1, Double(len - i) / (0.01 * sampleRate))
            out[start + i] += Float(0.1 * attack * release * v)
        }
    }
    var seed: UInt64 = 7
    for i in out.indices {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        out[i] += Float(Double(seed >> 40) / Double(1 << 24) - 0.5) * 0.0004
    }
    return out
}

final class RecordingTests: XCTestCase {
    let melody = [60, 64, 67, 72, 71, 67, 65, 62, 64, 69, 72, 76, 74, 71, 67, 59]

    /// Two performances of the same notes with different timing: the time map must carry one onto the other.
    func testTakeIsAlignedToModelWithoutScore() throws {
        let n = 32
        let pitches = (0..<n).map { melody[$0 % melody.count] }
        var a = [1.0], b = [1.4]
        for i in 1..<n {
            a.append(a[i - 1] + 0.5)
            // the take holds back around beat 12 and pushes ahead from beat 20
            b.append(b[i - 1] + (i >= 11 && i <= 13 ? 0.75 : (i >= 20 && i <= 26 ? 0.4 : 0.5)))
        }
        let mf = FeatureExtractor.extract(samples: render(pitches: pitches, onsets: a))
        let tf = FeatureExtractor.extract(samples: render(pitches: pitches, onsets: b))
        let mp = Profiler.profile(mf), tp = Profiler.profile(tf)
        XCTAssertEqual(mp.onsets.count, n, accuracy: 2, "\(zip(mp.onsets, mp.onsetStrength).map { String(format: "%.2f/%.1f", $0, $1) })")
        let map = try RecordingAligner.align(model: mf, modelProfile: mp, take: tf, takeProfile: tp)
        let errors = zip(a, b).map { abs(map.takeTime(atModel: $0) - $1) }.sorted()
        XCTAssertLessThan(errors[errors.count / 2], 0.02)
        XCTAssertGreaterThan(map.confidence, Quality.threshold)
        let report = Timing.compare(map, take: tp, model: mp)
        XCTAssertTrue(report.expressions.contains { $0.kind == .tame && $0.start < b[13] && $0.end > b[11] }, "\(report.expressions)")
        XCTAssertTrue(report.expressions.contains { $0.kind == .momentum && $0.start < b[26] && $0.end > b[20] }, "\(report.expressions)")
    }

    /// Same on a bowed, sustained tone with vibrato.
    func testViolinTakeIsAligned() throws {
        let n = 24
        let pitches = (0..<n).map { melody[$0 % melody.count] + 7 }
        var a = [0.8], b = [1.0]
        for i in 1..<n {
            a.append(a[i - 1] + 0.45)
            b.append(b[i - 1] + 0.45 * (1 + 0.25 * sin(Double(i) / 3)))
        }
        let mf = FeatureExtractor.extract(samples: renderBowed(pitches: pitches, onsets: a))
        let tf = FeatureExtractor.extract(samples: renderBowed(pitches: pitches, onsets: b))
        let map = try RecordingAligner.align(model: mf, modelProfile: Profiler.profile(mf), take: tf,
                                             takeProfile: Profiler.profile(tf), instrument: .violin)
        let errors = zip(a, b).map { abs(map.takeTime(atModel: $0) - $1) }.sorted()
        XCTAssertLessThan(errors[errors.count / 2], 0.04)
    }

    /// A different piece must not pass as the model.
    func testDifferentPieceHasLowConfidence() throws {
        let other = [61, 66, 70, 63, 68, 58, 73, 66]
        let on = (0..<24).map { 1.0 + Double($0) * 0.5 }
        let mf = FeatureExtractor.extract(samples: render(pitches: (0..<24).map { melody[$0 % melody.count] }, onsets: on))
        let tf = FeatureExtractor.extract(samples: render(pitches: (0..<24).map { other[$0 % other.count] }, onsets: on))
        let map = try RecordingAligner.align(model: mf, modelProfile: Profiler.profile(mf), take: tf, takeProfile: Profiler.profile(tf))
        XCTAssertLessThan(map.confidence, Quality.threshold)
    }

    /// A silence between two phrases is a pause; the notes around it are not.
    func testPauseIsFound() {
        let first = (0..<8).map { 1.0 + Double($0) * 0.3 }
        let second = (0..<8).map { first.last! + 1.6 + Double($0) * 0.3 }
        let pitches = (0..<16).map { melody[$0 % melody.count] }
        // short notes so the sound dies away in the gap
        var audio = render(pitches: pitches, onsets: first + second)
        let gapStart = Int((first.last! + 0.5) * AnalysisConfig.sampleRate), gapEnd = Int(second[0] * AnalysisConfig.sampleRate)
        for i in gapStart..<gapEnd { audio[i] *= 0.01 }
        let p = Profiler.profile(FeatureExtractor.extract(samples: audio))
        XCTAssertEqual(p.pauses.count, 1, "\(p.pauses)")
        if let q = p.pauses.first {
            XCTAssertEqual(q.end, second[0], accuracy: 0.03)
            XCTAssertGreaterThan(q.length, 0.8)
        }
    }
}

final class TimingTests: XCTestCase {
    func segs(_ stretch: [Double]) -> [TimingSegment] {
        var t = 0.0
        return stretch.enumerated().map { i, s in
            defer { t += 0.5 * s }
            return TimingSegment(index: i, label: nil, start: t, end: t + 0.5 * s, refStart: Double(i) * 0.5, refEnd: Double(i + 1) * 0.5,
                                 stretch: nil, level: Double(i >= 10 ? (i - 10) * 2 : 0), refLevel: 0)
        }
    }

    func testNamedExpressions() {
        var s = segs([1, 1, 1, 1.18, 1.22, 1, 1, 1.4, 1, 1, 0.85, 0.86, 0.84, 0.88, 1, 1, 1, 1, 1, 1])
        Timing.relativeStretch(&s)
        let e = Timing.detect(s)
        XCTAssertEqual(e.map(\.kind), [.tame, .lengthening, .momentum], "\(e)")
        XCTAssertEqual(e[0].fromSegment, 3); XCTAssertEqual(e[0].toSegment, 4)
        XCTAssertEqual(e[1].fromSegment, 7)
        XCTAssertTrue(e[2].crescendo)
    }

    func testRecurrenceCountsMatchingTakes() {
        let a = ExpressiveMark(kind: .tame, fromSegment: 3, toSegment: 4, start: 1.5, end: 2.6, refStart: 1.5, refEnd: 2.5,
                               amount: 0.2, refAmount: nil, crescendo: false)
        var b = a; b.refStart = 1.6; b.refEnd = 2.4
        var c = a; c.refStart = 5; c.refEnd = 6
        let r = { (x: ExpressiveMark) in TimingReport(basis: .model, segments: [], expressions: [x], pace: 1, rubato: 0, confidence: 1) }
        XCTAssertEqual(Timing.recurrence(a, in: [r(b), r(c)]), 1)
    }

    private func gridCurve(times: [Double], unitRatio: Double = 1) -> PerformanceCurve {
        var beats: [BeatMeasurement] = []
        for (i, t) in times.enumerated() {
            var bpm: Double?, qpm: Double?
            if i + 1 < times.count { qpm = 60 / (times[i + 1] - t); bpm = qpm! / unitRatio }
            beats.append(BeatMeasurement(index: i, measure: "\(i / 4 + 1)", beat: i % 4 + 1, pass: 1, position: Double(i),
                                         time: t, bpm: bpm, qpm: qpm, level: -20, relLevel: 0, interpolated: false))
        }
        return PerformanceCurve(id: "c", pieceKey: "k", title: "T", composer: "", source: .selfPerformance, performer: nil, year: nil,
                                engine: agogikEngineVersion, repeatMode: .unfold, gridBeats: times.count, medianBPM: 60,
                                tuningCents: 0, transposition: 0, confidence: 1, flags: [], beats: beats)
    }

    func testBeatCorrectionRecomputesTempo() {
        // beats every 0.5 s (120 qpm); beat 4 was found 0.2 s late, and the notated beat is a half note (ratio 2)
        var times = (0..<10).map { Double($0) * 0.5 }
        times[4] += 0.2
        let curve = gridCurve(times: times, unitRatio: 2)
        let fixed = BeatEditing.apply([4: 2.0], to: curve)
        XCTAssertEqual(fixed.beats[4].time, 2.0, accuracy: 1e-9)
        XCTAssertEqual(fixed.beats[4].edited, true)
        XCTAssertNil(fixed.beats[3].edited)
        XCTAssertEqual(fixed.beats[3].qpm!, 120, accuracy: 1e-6)
        XCTAssertEqual(fixed.beats[4].qpm!, 120, accuracy: 1e-6)
        XCTAssertEqual(fixed.beats[4].bpm!, 60, accuracy: 1e-6, "notated beat unit is kept")
        XCTAssertTrue(fixed.flags.contains("edited"))
        XCTAssertTrue(CurveExport.csv([fixed]).contains(",1\n"))
        // a time past the next beat is kept before it
        let clamped = BeatEditing.apply([4: 9.0], to: curve)
        XCTAssertLessThan(clamped.beats[4].time, clamped.beats[5].time)
    }

    func testSonicVisualiserLayersAreWellFormed() throws {
        var curve = gridCurve(times: (0..<8).map { 1 + Double($0) * 0.5 })
        curve.title = "A & B <test>"
        for svl in [SonicVisualiser.beatsLayer(curve, name: curve.title), SonicVisualiser.tempoLayer(curve)] {
            let doc = try XMLDocument(data: Data(svl.utf8))
            let points = try doc.nodes(forXPath: "//dataset/point")
            XCTAssertGreaterThanOrEqual(points.count, 7)
            let first = (points[0] as? XMLElement)?.attribute(forName: "frame")?.stringValue
            XCTAssertEqual(first, "44100")
            XCTAssertEqual(try doc.nodes(forXPath: "//display/layer").count, 1)
        }
        XCTAssertTrue(SonicVisualiser.beatsCSV(curve).hasPrefix("1.0000,1.1\n"))
    }
}

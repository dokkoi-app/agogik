import XCTest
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

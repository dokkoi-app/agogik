import Foundation
import AgogikCore

// Command-line front end of the Agogik engine (same code as the app).
//   agogik analyze --score s.musicxml --audio a.wav --out curve.json [--repeats auto|unfold|none]
//                  [--from beat --to beat] [--no-partial] [--no-refine] [--bias s] [--sigma s]
//                  [--source self|reference|imported] [--performer name] [--year yyyy] [--diag diag.json]
//   agogik grid --score s.musicxml [--repeats unfold|none]
//   agogik csv curve1.json [curve2.json ...]

var args = Array(CommandLine.arguments.dropFirst())
func value(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}
func flag(_ name: String) -> Bool { args.contains(name) }
func fail(_ msg: String) -> Never {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
    exit(1)
}

guard let command = args.first else { fail("usage: agogik analyze|grid|csv ...") }

func repeatsOption() -> RepeatMode? {
    switch value("--repeats") {
    case "unfold": return .unfold
    case "none": return RepeatMode.none
    default: return nil
    }
}

switch command {
case "grid":
    guard let s = value("--score") else { fail("--score required") }
    do {
        let w = try MusicXML.parse(url: URL(fileURLWithPath: s))
        let score = w.performanceScore(repeatsOption() ?? .unfold)
        let rows = score.beats.map { ["index": $0.index, "position": $0.position, "label": $0.label] as [String: Any] }
        let obj: [String: Any] = ["key": score.key, "title": score.title, "composer": score.composer,
                                  "beats": rows, "hasRepeats": w.hasRepeats, "notes": score.notes.count,
                                  "onsets": score.onsetGroups().map { $0.position }]
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        print(String(data: data, encoding: .utf8)!)
    } catch { fail("error: \(error)") }

case "analyze":
    guard let s = value("--score"), let a = value("--audio"), let out = value("--out") else {
        fail("--score, --audio and --out are required")
    }
    if flag("--no-refine") { Aligner.refineEnabled = false }
    if let b = value("--bias"), let v = Double(b) { Aligner.refineBias = v }
    if let b = value("--sigma"), let v = Double(b) { Aligner.refineSigma = v }
    if let b = value("--onset-weight"), let v = Float(b) { Aligner.onsetWeight = v }
    if let b = value("--pitch-weight"), let v = Float(b) { Aligner.pitchWeight = v }
    if let b = value("--stall-weight"), let v = Float(b) { Aligner.stallWeight = v }
    if let b = value("--slack"), let v = Double(b) { Aligner.slackSeconds = v }
    if let b = value("--end-slack"), let v = Double(b) { Aligner.endSlackSeconds = v }
    do {
        let start = Date()
        let w = try MusicXML.parse(url: URL(fileURLWithPath: s))
        let (raw, rate) = try WAV.read(URL(fileURLWithPath: a))
        let samples = Resampler.resample(raw, from: rate, to: AnalysisConfig.sampleRate)
        let opts = AlignmentOptions(repeats: repeatsOption(), fromBeat: value("--from").flatMap { Int($0) },
                                    toBeat: value("--to").flatMap { Int($0) }, allowPartial: !flag("--no-partial"))
        let features = FeatureExtractor.extract(samples: samples)
        let alignment = try Aligner.align(w, features: features, options: opts)
        let source = CurveSource(rawValue: value("--source") ?? "self") ?? .selfPerformance
        let curve = Analyzer.makeCurve(alignment, features: features,
                                       gridBeats: w.performanceScore(alignment.score.repeatMode).beats.count,
                                       source: source, performer: value("--performer"),
                                       year: value("--year").flatMap { Int($0) })
        try CurveExport.json(curve).write(to: URL(fileURLWithPath: out))
        if let d = value("--diag") {
            let diag: [String: Any] = [
                "pathMeanCost": alignment.pathMeanCost, "transposition": alignment.transposition,
                "tuning": alignment.tuningSemitones, "partial": alignment.partial,
                "refinedFraction": alignment.refinedFraction, "longestStall": alignment.longestStall, "repeatMode": alignment.score.repeatMode.rawValue,
                "seconds": Date().timeIntervalSince(start), "duration": features.duration,
                "onsets": alignment.onsets.map { ["q": $0.position, "t": $0.time, "dtw": $0.dtwTime,
                                                   "s": $0.strength, "r": $0.refined] as [String: Any] }
            ]
            try JSONSerialization.data(withJSONObject: diag, options: []).write(to: URL(fileURLWithPath: d))
        }
        print(String(format: "%@  beats=%d conf=%.2f cost=%.3f refined=%.2f mode=%@ %.1fs",
                     curve.title, curve.beats.count, curve.confidence, alignment.pathMeanCost,
                     alignment.refinedFraction, alignment.score.repeatMode.rawValue, Date().timeIntervalSince(start)))
    } catch { fail("error: \(error)") }

case "csv":
    let files = args.dropFirst()
    var curves: [PerformanceCurve] = []
    for f in files {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: f)),
              let c = try? JSONDecoder().decode(PerformanceCurve.self, from: d) else { fail("cannot read \(f)") }
        curves.append(c)
    }
    print(CurveExport.csv(curves), terminator: "")

default:
    fail("unknown command \(command)")
}

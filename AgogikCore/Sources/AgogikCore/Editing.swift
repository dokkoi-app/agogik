import Foundation

/// Hand corrections of beat times. Automatic alignment can miss a beat where the timing moves a lot; a researcher
/// moves it to where it belongs, and tempo (and the attack level, when the sound's profile is known) follow.
public enum BeatEditing {
    /// The smallest gap kept between two beats after a correction (s).
    public static let minimumGap = 0.02

    /// `curve` with the onset times in `times` (by position in `curve.beats`) moved by hand.
    /// A time is kept strictly between its neighbours. Tempo is recomputed on both sides of every moved beat;
    /// with `profile`, the attack level is measured again at the new time.
    public static func apply(_ times: [Int: Double], to curve: PerformanceCurve, profile: RecordingProfile? = nil) -> PerformanceCurve {
        var c = curve
        guard !times.isEmpty, !c.beats.isEmpty else { return c }
        let ratio = unitRatios(curve.beats)
        var touched = Set<Int>()
        for k in times.keys.sorted() where c.beats.indices.contains(k) {
            let lo = k > 0 ? c.beats[k - 1].time + minimumGap : 0
            let hi = k + 1 < c.beats.count ? c.beats[k + 1].time - minimumGap : .infinity
            guard hi > lo, var t = times[k] else { continue }
            t = min(max(t, lo), hi)
            let old = c.beats[k].time
            c.beats[k].time = t
            c.beats[k].edited = true
            c.beats[k].interpolated = false
            if let p = profile {
                c.beats[k].level += p.attackLevel(at: t) - p.attackLevel(at: old)
            }
            touched.insert(k)
            if k > 0 { touched.insert(k - 1) }
        }
        for i in touched where i + 1 < c.beats.count {
            let ioi = c.beats[i + 1].time - c.beats[i].time
            let span = c.beats[i + 1].position - c.beats[i].position
            guard ioi > 0.005, span > 0 else { c.beats[i].bpm = nil; c.beats[i].qpm = nil; continue }
            let qpm = 60 * span / ioi
            c.beats[i].qpm = qpm
            c.beats[i].bpm = qpm / ratio[i]
        }
        let levels = c.beats.map { $0.level }.sorted()
        let med = levels[levels.count / 2]
        for i in c.beats.indices { c.beats[i].relLevel = c.beats[i].level - med }
        let bpms = c.beats.compactMap { $0.bpm }.sorted()
        c.medianBPM = bpms.isEmpty ? 0 : bpms[bpms.count / 2]
        if c.beats.contains(where: { $0.edited == true }), !c.flags.contains("edited") { c.flags.append("edited") }
        return c
    }

    /// Quarter notes per notated beat for every beat (qpm / bpm), from the measured beats; where a beat has no tempo,
    /// from the nearest beat of the same measure, else the most common value.
    static func unitRatios(_ beats: [BeatMeasurement]) -> [Double] {
        var known: [Double?] = beats.map { b in
            guard let q = b.qpm, let v = b.bpm, v > 0 else { return nil }
            return (q / v * 1000).rounded() / 1000
        }
        let common: Double = {
            var counts: [Double: Int] = [:]
            for k in known.compactMap({ $0 }) { counts[k, default: 0] += 1 }
            return counts.max { $0.value < $1.value }?.key ?? 1
        }()
        for i in known.indices where known[i] == nil {
            let same = beats.indices.filter { beats[$0].measure == beats[i].measure && beats[$0].pass == beats[i].pass }
            known[i] = same.compactMap { known[$0] }.first ?? common
        }
        return known.map { $0 ?? common }
    }
}

/// Annotation layers for Sonic Visualiser (File > Import Annotation Layer): the beats as time instants labelled with
/// measure and beat, and the tempo as time values.
public enum SonicVisualiser {
    public static let sampleRate = 44_100

    /// Beat onsets as a time-instants layer (.svl).
    public static func beatsLayer(_ curve: PerformanceCurve, name: String? = nil) -> String {
        let points = curve.beats.map { b in
            "      <point frame=\"\(frame(b.time))\" label=\"\(escape(b.label))\" />"
        }
        return document(model: """
            <model id="1" name="\(escape(name ?? "Beats"))" sampleRate="\(sampleRate)" start="0" end="\(frame(end(curve)))" type="sparse" dimensions="1" resolution="1" notifyOnAdd="true" dataset="0" />
            <dataset id="0" dimensions="1">
        \(points.joined(separator: "\n"))
            </dataset>
        """, layer: """
            <layer id="2" type="timeinstants" name="\(escape(name ?? "Beats"))" model="1" plotStyle="0" colourName="Purple" colour="#c832ff" darkBackground="false" />
        """)
    }

    /// Local tempo (beats per minute of the notated beat) as a time-values layer (.svl).
    public static func tempoLayer(_ curve: PerformanceCurve, name: String? = nil) -> String {
        let pts = curve.beats.compactMap { b -> (Double, Double, String)? in b.bpm.map { (b.time, $0, b.label) } }
        let lo = pts.map(\.1).min() ?? 0, hi = pts.map(\.1).max() ?? 1
        let points = pts.map { p in
            "      <point frame=\"\(frame(p.0))\" value=\"\(String(format: "%.3f", p.1))\" label=\"\(escape(p.2))\" />"
        }
        return document(model: """
            <model id="1" name="\(escape(name ?? "Tempo"))" sampleRate="\(sampleRate)" start="0" end="\(frame(end(curve)))" type="sparse" dimensions="2" resolution="1" notifyOnAdd="true" dataset="0" minimum="\(String(format: "%.3f", lo))" maximum="\(String(format: "%.3f", hi))" units="bpm" />
            <dataset id="0" dimensions="2">
        \(points.joined(separator: "\n"))
            </dataset>
        """, layer: """
            <layer id="2" type="timevalues" name="\(escape(name ?? "Tempo"))" model="1" plotStyle="2" verticalScale="0" scaleMinimum="0" scaleMaximum="0" colourName="Orange" colour="#ff9632" darkBackground="false" />
        """)
    }

    /// The beats as plain "time,label" lines, which Sonic Visualiser (and most audio editors) import as instants.
    public static func beatsCSV(_ curve: PerformanceCurve) -> String {
        curve.beats.map { String(format: "%.4f", $0.time) + "," + $0.label }.joined(separator: "\n") + "\n"
    }

    static func document(model: String, layer: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE sonic-visualiser>
        <sv>
          <data>
        \(model)
          </data>
          <display>
        \(layer)
          </display>
        </sv>

        """
    }

    static func frame(_ t: Double) -> Int { max(0, Int((t * Double(sampleRate)).rounded())) }

    static func end(_ c: PerformanceCurve) -> Double { (c.beats.last?.time ?? 0) + 1 }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

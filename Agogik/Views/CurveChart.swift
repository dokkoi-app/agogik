import SwiftUI
import Charts
import AgogikCore

enum CurveMetric: String, CaseIterable, Identifiable {
    case tempo, dynamics
    var id: String { rawValue }
    var title: LocalizedStringKey { self == .tempo ? "Tempo" : "Dynamics" }
    var unit: String { self == .tempo ? "BPM" : "dB" }
}

struct ChartPoint: Identifiable {
    var x: Double
    var y: Double
    var id: Double { x }
}

/// One line on the chart.
struct CurveSeries: Identifiable {
    var id: String
    var name: String
    var color: Color
    var points: [ChartPoint]
    var isPrimary: Bool
}

struct BandPoint: Identifiable {
    var x: Double
    var low: Double
    var high: Double
    var mid: Double
    var id: Double { x }
}

enum CurveBuilder {
    static let palette: [Color] = [.orange, .purple, .teal, .brown, .pink, .indigo, .mint]

    /// Values of a curve per beat index, optionally smoothed over about one measure (the phrase shape a musician reads;
    /// beat-to-beat detail such as a waltz's lilt shows with smoothing off). With `relative`, tempo is shown as a percentage
    /// of the performance's own median pace, so that a fast and a slow performance can be compared by their rubato alone.
    static func values(_ c: PerformanceCurve, metric: CurveMetric, smooth: Bool, relative: Bool = false, strength: Int = 1) -> [Int: Double] {
        var v: [Int: Double] = [:]
        for b in c.beats {
            switch metric {
            case .tempo:
                if let x = b.bpm {
                    if relative { if c.medianBPM > 0 { v[b.index] = 100 * x / c.medianBPM } } else { v[b.index] = x }
                }
            case .dynamics: v[b.index] = b.relLevel
            }
        }
        let beatsPerMeasure = c.beats.map(\.beat).max() ?? 2
        return smooth ? Compare.smooth(v, radius: max(1, beatsPerMeasure - 1) * max(1, strength)) : v
    }

    static func points(_ v: [Int: Double]) -> [ChartPoint] {
        v.keys.sorted().map { ChartPoint(x: Double($0), y: v[$0]!) }
    }

    /// Distribution band (p25-p75) and median, in BPM around the distribution's typical tempo, or in dB.
    static func band(_ d: Distribution, metric: CurveMetric, relative: Bool = false) -> [BandPoint] {
        let center = relative ? 100 : (d.medianBPM.isEmpty ? 0 : d.medianBPM[d.medianBPM.count / 2])
        let raw: [BandPoint] = d.beats.compactMap { b in
            switch metric {
            case .tempo:
                guard b.tempo.count == 5, center > 0 else { return nil }
                return BandPoint(x: Double(b.i), low: center * pow(2, b.tempo[1]), high: center * pow(2, b.tempo[3]),
                                 mid: center * pow(2, b.tempo[2]))
            case .dynamics:
                guard b.level.count == 5 else { return nil }
                return BandPoint(x: Double(b.i), low: b.level[1], high: b.level[3], mid: b.level[2])
            }
        }
        // the quantiles of many performances are as jagged per beat as one performance: smooth them the same way (±2 beats)
        let r = 2
        return raw.indices.map { i in
            let w = raw[max(0, i - r)...min(raw.count - 1, i + r)]
            let n = Double(w.count)
            return BandPoint(x: raw[i].x, low: w.map(\.low).reduce(0, +) / n, high: w.map(\.high).reduce(0, +) / n,
                             mid: w.map(\.mid).reduce(0, +) / n)
        }
    }
}

/// Overlay of tempo or dynamics curves on the score's beat grid, with highlighted deviations.
struct CurveChart: View {
    var series: [CurveSeries]
    var band: [BandPoint]
    var deviations: [Deviation]
    var metric: CurveMetric
    var measureLabels: [Int: String]       // beat index -> measure number at downbeats
    var playhead: Double?
    var compact = false
    @Binding var selection: Double?

    private var xDomain: ClosedRange<Double> {
        let xs = series.flatMap { $0.points.map(\.x) } + band.map(\.x)
        guard let lo = xs.min(), let hi = xs.max(), hi > lo else { return 0...1 }
        return lo...hi
    }

    private var yDomain: ClosedRange<Double> {
        var ys = series.flatMap { $0.points.map(\.y) }
        ys += band.flatMap { [$0.low, $0.high] }
        guard !ys.isEmpty else { return 0...1 }
        let s = ys.sorted()
        // robust range so that a single spike does not flatten everything
        let lo = s[Int(Double(s.count - 1) * 0.01)], hi = s[Int(Double(s.count - 1) * 0.99)]
        let pad = max(1, (hi - lo) * 0.12)
        return (lo - pad)...(hi + pad)
    }

    private var axisValues: [Double] {
        let keys = measureLabels.keys.sorted()
        guard !keys.isEmpty else { return [] }
        let target = compact ? 5 : 8
        let step = max(1, keys.count / target)
        return stride(from: 0, to: keys.count, by: step).map { Double(keys[$0]) }
    }

    var body: some View {
        Chart {
            ForEach(band) { b in
                AreaMark(x: .value("Beat", b.x), yStart: .value("Low", b.low), yEnd: .value("High", b.high))
                    .foregroundStyle(Color.secondary.opacity(0.16))
                    .interpolationMethod(.monotone)
            }
            ForEach(band) { b in
                LineMark(x: .value("Beat", b.x), y: .value("Median", b.mid), series: .value("Series", "distribution-median"))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .interpolationMethod(.monotone)
            }
            ForEach(Array(deviations.enumerated()), id: \.offset) { _, d in
                RectangleMark(xStart: .value("From", Double(d.fromBeat) - 0.5), xEnd: .value("To", Double(d.toBeat) + 0.5))
                    .foregroundStyle(DeviationStyle.color(d.kind).opacity(0.14))
            }
            ForEach(series) { s in
                ForEach(s.points) { p in
                    LineMark(x: .value("Beat", p.x), y: .value(metric.unit, p.y), series: .value("Series", s.id))
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: s.isPrimary ? 2.4 : 1.5))
                        .interpolationMethod(.monotone)
                }
            }
            if let x = playhead {
                RuleMark(x: .value("Now", x)).foregroundStyle(Color.primary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
            }
            if let x = selection {
                RuleMark(x: .value("Selected", x)).foregroundStyle(Color.primary.opacity(0.35))
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartPlotStyle { $0.clipped() }   // values outside the robust y range must not draw over the rest of the screen
        .chartXAxis {
            AxisMarks(values: axisValues) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let x = value.as(Double.self), let m = measureLabels[Int(x)] { Text(m) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartXSelection(value: $selection)
        .environment(\.layoutDirection, .leftToRight)   // the musical timeline always runs left to right
    }
}

enum DeviationStyle {
    static func color(_ k: Deviation.Kind) -> Color {
        switch k {
        case .rushed: return .red
        case .heldBack: return .blue
        case .louder: return .orange
        case .softer: return .cyan
        }
    }

    static func title(_ k: Deviation.Kind) -> String {
        switch k {
        case .rushed: return String(localized: "Rushed")
        case .heldBack: return String(localized: "Held back")
        case .louder: return String(localized: "Louder")
        case .softer: return String(localized: "Softer")
        }
    }

    static func amount(_ d: Deviation) -> String {
        switch d.kind {
        case .rushed, .heldBack: return String(format: "%+.0f%%", d.amount * 100)
        case .louder, .softer: return String(format: "%+.1f dB", d.amount)
        }
    }
}

/// Measure numbers at downbeats, keyed by beat index.
func measureLabels(_ curves: [PerformanceCurve]) -> [Int: String] {
    var out: [Int: String] = [:]
    for c in curves {
        for b in c.beats where b.beat == 1 { out[b.index] = b.measure + (b.pass > 1 ? "'" : "") }
    }
    return out
}

/// "m. 12.3–13.1" style label for a span of beats.
func spanLabel(_ from: Int, _ to: Int, in curve: PerformanceCurve) -> String {
    let byIndex = Dictionary(uniqueKeysWithValues: curve.beats.map { ($0.index, $0) })
    let a = byIndex[from]?.label ?? "\(from)", b = byIndex[to]?.label ?? "\(to)"
    return from == to ? String(localized: "m. \(a)") : String(localized: "m. \(a)–\(b)")
}

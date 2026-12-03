import SwiftUI
import Charts
import AgogikCore

/// Where one performance lies among everyone who shared this piece.
struct DistributionSection: View {
    let distribution: Distribution
    let curve: PerformanceCurve

    struct Row: Identifiable {
        var id: String
        var title: LocalizedStringKey
        var sample: [Double]
        var value: Double
        var format: (Double) -> String
        var high: LocalizedStringKey   // comparative for a high value
        var low: LocalizedStringKey    // comparative for a low value
    }

    var rows: [Row] {
        [
            Row(id: "tempo", title: "Overall tempo", sample: distribution.medianBPM, value: curve.medianBPM,
                format: { String(format: "%.0f BPM", $0) }, high: "Faster", low: "Slower"),
            Row(id: "rubato", title: "Tempo variation", sample: distribution.rubato, value: Interpretation.rubato(curve),
                format: { String(format: "±%.0f%%", (pow(2, $0) - 1) * 100) }, high: "Freer", low: "Steadier"),
            Row(id: "dyn", title: "Dynamic range", sample: distribution.dynamicRange, value: Interpretation.dynamicRange(curve),
                format: { String(format: "%.1f dB", $0) }, high: "Wider", low: "Narrower")
        ]
    }

    var body: some View {
        Section {
            ForEach(rows) { r in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(r.title).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(r.format(r.value)).font(.subheadline.monospacedDigit())
                    }
                    DotStrip(sample: r.sample, value: r.value)
                        .frame(height: 28)
                    if !r.sample.isEmpty {
                        let p = Compare.percentile(r.value, in: r.sample)
                        // state the side most performances are on: "Steadier than 91%", not "Freer than 9%"
                        let (word, share) = p >= 0.5 ? (r.high, p) : (r.low, 1 - p)
                        Text("\(Text(word)) than \(Int((share * 100).rounded()))% of shared performances")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Among \(distribution.n) performances shared on Agogik")
        } footer: {
            Text("Curves that look like failed matches are marked and left out (\(distribution.flagged)). Tempo variation is the median beat-to-beat departure from each performance's own pace.")
        }
    }
}

struct DotStrip: View {
    var sample: [Double]
    var value: Double

    struct Dot: Identifiable { var id: Int; var x: Double; var y: Double }

    var dots: [Dot] {
        // deterministic jitter so the strip does not move between renders
        sample.enumerated().map { i, x in Dot(id: i, x: x, y: Double((i * 7919) % 100) / 100) }
    }

    var body: some View {
        Chart {
            ForEach(dots) { d in
                PointMark(x: .value("Value", d.x), y: .value("Jitter", d.y))
                    .symbolSize(14)
                    .foregroundStyle(Color.secondary.opacity(0.45))
            }
            RuleMark(x: .value("This", value))
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2.5))
        }
        .chartYAxis(.hidden)
        .chartYScale(domain: -0.2...1.2)
        .chartXAxis(.hidden)
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// Large comparison for lessons and classes: several performances on one screen.
struct ClassroomView: View {
    let piece: Piece
    let records: [PerformanceRecord]
    let colors: [String: Color]
    let primaryID: String?
    @Environment(\.dismiss) private var dismiss
    @State private var metric: CurveMetric = .tempo
    @State private var shown: Set<String> = []
    @State private var selection: Double?
    @State private var smooth = true

    var series: [CurveSeries] {
        records.filter { shown.contains($0.id) }.map { r in
            CurveSeries(id: r.id, name: r.label, color: colors[r.id] ?? .gray,
                        points: CurveBuilder.points(CurveBuilder.values(r.curve, metric: metric, smooth: smooth)),
                        isPrimary: r.id == primaryID)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("Metric", selection: $metric) {
                        ForEach(CurveMetric.allCases) { m in Text(m.title).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 260)
                    Toggle("Smooth", isOn: $smooth).fixedSize()
                    Spacer()
                }
                CurveChart(series: series, band: [], deviations: [], metric: metric,
                           measureLabels: measureLabels(records.map(\.curve)), playhead: nil, selection: $selection)
                if let x = selection {
                    let idx = Int(x.rounded())
                    HStack(spacing: 14) {
                        Text("m. \(records.first?.curve.beats.first { $0.index == idx }?.label ?? "")")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        ForEach(series) { s in
                            if let v = s.points.first(where: { Int($0.x) == idx })?.y {
                                Text(metric == .tempo ? String(format: "%.0f", v) : String(format: "%+.1f", v))
                                    .font(.callout.monospacedDigit().weight(.semibold)).foregroundStyle(s.color)
                            }
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(records) { r in
                            let on = shown.contains(r.id)
                            Button {
                                if on { shown.remove(r.id) } else { shown.insert(r.id) }
                            } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(colors[r.id] ?? .gray).frame(width: 10, height: 10)
                                    Text(r.student.map { "\($0) · \(r.label)" } ?? r.label).font(.callout)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(on ? Color.secondary.opacity(0.15) : .clear, in: Capsule())
                                .overlay(Capsule().stroke(Color.secondary.opacity(0.3)))
                                .opacity(on ? 1 : 0.5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding()
            .navigationTitle(piece.displayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { shown = Set(records.map(\.id)) }
        }
    }
}

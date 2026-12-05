import SwiftUI
import AgogikCore

/// Colours of the named expressions (system colours, as in the rest of iOS).
enum MarkStyle {
    static func color(_ k: ExpressiveMark.Kind) -> Color {
        switch k {
        case .tame: return .orange
        case .lengthening: return .purple
        case .pause: return .teal
        case .momentum: return .blue
        }
    }

    static func title(_ k: ExpressiveMark.Kind) -> String {
        switch k {
        case .tame: return "rit."
        case .lengthening: return "ten."
        case .pause: return String(localized: "Breath")
        case .momentum: return "accel."
        }
    }

    /// The score's own term for a mark: "accel. cresc." when the sound grows with it.
    static func title(_ e: ExpressiveMark) -> String {
        e.kind == .momentum && e.crescendo ? "accel. cresc." : title(e.kind)
    }

    /// Score terms are set in italics, as on the page; "Breath" is a word, not a term.
    static func text(_ k: ExpressiveMark.Kind, _ s: String) -> Text {
        k == .pause ? Text(s) : Text(s).italic()
    }

    static func symbol(_ k: ExpressiveMark.Kind) -> String {
        switch k {
        case .tame: return "arrow.left.and.right"
        case .lengthening: return "minus"
        case .pause: return "pause"
        case .momentum: return "arrow.forward"
        }
    }

    /// "+18%", "−12%", "0.8 s".
    static func amount(_ e: ExpressiveMark) -> String {
        switch e.kind {
        case .tame, .lengthening: return String(format: "+%.0f%%", e.amount * 100)
        case .momentum: return String(format: "−%.0f%%", e.amount * 100)
        case .pause: return seconds(e.amount)
        }
    }

    static func seconds(_ s: Double) -> String {
        String(localized: "\(String(format: "%.1f", s)) s")
    }

    /// One line on what was measured, relative to what.
    static func detail(_ e: ExpressiveMark, basis: TimingReport.Basis) -> String {
        let p = Int((e.amount * 100).rounded())
        switch (e.kind, basis) {
        case (.tame, .score): return String(localized: "\(p)% more time than the beats around it")
        case (.tame, .model): return String(localized: "\(p)% more time than the model here")
        case (.lengthening, .score): return String(localized: "Held \(p)% longer than its neighbours")
        case (.lengthening, .model): return String(localized: "Held \(p)% longer than in the model")
        case (.momentum, .score): return String(localized: "\(p)% less time than the beats around it")
        case (.momentum, .model): return String(localized: "\(p)% less time than the model here")
        case (.pause, .score): return String(localized: "The sound stops for \(seconds(e.amount))")
        case (.pause, .model):
            let r = e.refAmount ?? 0
            if e.amount < 0.05 { return String(localized: "No breath here (model: \(seconds(r)))") }
            if r < 0.05 { return String(localized: "A breath the model does not have") }
            return String(localized: "Model: \(seconds(r))")
        }
    }
}

func timeLabel(_ t: Double) -> String {
    let s = max(0, Int(t.rounded()))
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// What a report says, in one or two lines.
struct ReportSummary: View {
    let report: TimingReport
    let targetName: String?

    var paceText: String {
        switch report.basis {
        case .score:
            return String(localized: "Tempo \(Int(report.pace.rounded())) BPM")
        case .model:
            let d = report.pace - 1
            if abs(d) < 0.03 { return String(localized: "About the same pace as the model") }
            let p = Int((abs(d) * 100).rounded())
            return d > 0 ? String(localized: "\(p)% slower than the model overall") : String(localized: "\(p)% faster than the model overall")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(paceText).font(.subheadline.weight(.semibold))
                Spacer()
                Text("Rubato \(Int((report.rubato * 100).rounded()))%")
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                ForEach(ExpressiveMark.Kind.allCases, id: \.self) { k in
                    let n = report.expressions.filter { $0.kind == k }.count
                    if n > 0 {
                        Label { MarkStyle.text(k, MarkStyle.title(k)) + Text(" \(n)") } icon: { Image(systemName: MarkStyle.symbol(k)) }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(MarkStyle.color(k))
                    }
                }
            }
            if report.confidence < Quality.threshold {
                Label("The match is uncertain: the recordings may not be the same music or the same passage.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// Two rows of time: above, the model (or the score's even beats); below, this recording. Each block is as wide as the
/// time it took, both rows scaled to the same overall length, with lines joining the matching moments.
/// Where a line leans, this recording spent its time differently; coloured spans name what happened.
struct TimingLadder: View {
    let report: TimingReport
    var modelNotes: [LessonNote] = []
    var takeNotes: [LessonNote] = []
    var topLabel: String
    var bottomLabel: String
    @Binding var selected: Int?
    var playhead: (model: Double?, take: Double?) = (nil, nil)

    static let rowHeight: CGFloat = 30
    static let topY: CGFloat = 26
    static let bottomY: CGFloat = 118
    static let height: CGFloat = 176

    var segs: [TimingSegment] { report.segments }

    func width(_ available: CGFloat) -> CGFloat { max(available, CGFloat(segs.count) * 14) }

    /// x of the start of each segment (and the end of the last) in the top and bottom rows.
    func edges(_ w: CGFloat) -> (top: [CGFloat], bottom: [CGFloat]) {
        guard !segs.isEmpty else { return ([], []) }
        let inset: CGFloat = 8
        let span = w - 2 * inset
        var top: [CGFloat] = [], bottom: [CGFloat] = []
        let tTotal = segs.reduce(0) { $0 + max(0.001, $1.duration) }
        let rTotal = segs.reduce(0) { $0 + max(0.001, $1.refDuration ?? 1) }
        var a = 0.0, b = 0.0
        for s in segs {
            top.append(inset + CGFloat(b / rTotal) * span)
            bottom.append(inset + CGFloat(a / tTotal) * span)
            b += max(0.001, s.refDuration ?? 1)
            a += max(0.001, s.duration)
        }
        top.append(inset + span)
        bottom.append(inset + span)
        return (top, bottom)
    }

    func xPos(time t: Double, in e: [CGFloat], bottom: Bool) -> CGFloat? {
        guard let k = segs.lastIndex(where: { (bottom ? $0.start : ($0.refStart ?? 0)) <= t }) else { return nil }
        let s = segs[k]
        let a = bottom ? s.start : (s.refStart ?? 0), d = bottom ? s.duration : (s.refDuration ?? 1)
        guard t <= a + d * 1.5 else { return nil }
        let f = min(1, max(0, (t - a) / max(0.001, d)))
        return e[k] + CGFloat(f) * (e[k + 1] - e[k])
    }

    func fill(_ s: TimingSegment) -> Color {
        guard let st = s.stretch else { return Color.secondary.opacity(0.15) }
        if st >= 1.10 { return Color.orange.opacity(min(0.85, 0.3 + (st - 1.1) * 2.5)) }
        if st <= 0.92 { return Color.blue.opacity(min(0.8, 0.3 + (0.92 - st) * 3)) }
        return Color.secondary.opacity(0.18)
    }

    var body: some View {
        GeometryReader { g in
            ScrollView(.horizontal, showsIndicators: false) {
                let w = width(g.size.width)
                let e = edges(w)
                Canvas { ctx, size in
                    draw(&ctx, w: w, e: e)
                }
                .frame(width: w, height: Self.height)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { p in
                    let row = p.y < (Self.topY + Self.bottomY) / 2 + 10 ? e.top : e.bottom
                    if let k = (0..<segs.count).first(where: { p.x >= row[$0] && p.x < row[$0 + 1] }) {
                        selected = selected == k ? nil : k
                    }
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
    }

    var accessibilitySummary: String {
        report.expressions.map { "\(MarkStyle.title($0)) \(MarkStyle.amount($0))" }.joined(separator: ", ")
    }

    func draw(_ ctx: inout GraphicsContext, w: CGFloat, e: (top: [CGFloat], bottom: [CGFloat])) {
        guard !segs.isEmpty else { return }
        let h = Self.rowHeight
        // row labels
        ctx.draw(Text(topLabel).font(.caption2.weight(.semibold)).foregroundColor(.secondary),
                 at: CGPoint(x: 8, y: Self.topY - 12), anchor: .leading)
        ctx.draw(Text(bottomLabel).font(.caption2.weight(.semibold)).foregroundColor(.secondary),
                 at: CGPoint(x: 8, y: Self.bottomY + h + 12), anchor: .leading)
        // expression spans behind the lines
        for ex in report.expressions {
            guard let i = segs.firstIndex(where: { $0.index == ex.fromSegment }),
                  let j = segs.lastIndex(where: { $0.index == ex.toSegment }) else { continue }
            let x0 = e.bottom[i], x1 = e.bottom[min(j + 1, e.bottom.count - 1)]
            let c = MarkStyle.color(ex.kind)
            let r = CGRect(x: x0, y: Self.bottomY - 6, width: max(3, x1 - x0), height: h + 12)
            ctx.fill(Path(roundedRect: r, cornerRadius: 5), with: .color(c.opacity(0.14)))
            ctx.stroke(Path(roundedRect: r, cornerRadius: 5), with: .color(c.opacity(0.9)), lineWidth: 1.5)
        }
        // joining lines
        var lines = Path()
        for k in e.top.indices {
            lines.move(to: CGPoint(x: e.top[k], y: Self.topY + h))
            lines.addLine(to: CGPoint(x: e.bottom[k], y: Self.bottomY))
        }
        ctx.stroke(lines, with: .color(.secondary.opacity(0.35)), lineWidth: 0.6)
        // blocks: the model plain, this recording tinted by how much time it took; height follows the attack level
        for (k, s) in segs.enumerated() {
            let lv = { (v: Double?) -> CGFloat in CGFloat(min(1, max(0.35, 0.7 + (v ?? 0) / 20))) }
            let tr = CGRect(x: e.top[k] + 0.5, y: Self.topY + h * (1 - lv(s.refLevel)), width: max(0.5, e.top[k + 1] - e.top[k] - 1),
                            height: h * lv(s.refLevel))
            ctx.fill(Path(roundedRect: tr, cornerRadius: 2), with: .color(Color.secondary.opacity(0.28)))
            let br = CGRect(x: e.bottom[k] + 0.5, y: Self.bottomY, width: max(0.5, e.bottom[k + 1] - e.bottom[k] - 1),
                            height: h * lv(s.level))
            ctx.fill(Path(roundedRect: br, cornerRadius: 2), with: .color(fill(s)))
            if selected == k {
                ctx.stroke(Path(roundedRect: tr.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 3), with: .color(.accentColor), lineWidth: 2)
                ctx.stroke(Path(roundedRect: br.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 3), with: .color(.accentColor), lineWidth: 2)
            }
        }
        // labels of the spans
        for ex in report.expressions {
            guard let i = segs.firstIndex(where: { $0.index == ex.fromSegment }) else { continue }
            let text = (MarkStyle.text(ex.kind, MarkStyle.title(ex)) + Text(" \(MarkStyle.amount(ex))")).font(.caption2.weight(.semibold))
                .foregroundColor(MarkStyle.color(ex.kind))
            ctx.draw(text, at: CGPoint(x: e.bottom[i] + 2, y: Self.bottomY - 14), anchor: .leading)
        }
        // notes: pins on the row they belong to
        for n in modelNotes {
            if let x = xPos(time: n.time, in: e.top, bottom: false) { pin(&ctx, x: x, y: Self.topY - 2) }
        }
        for n in takeNotes {
            if let x = xPos(time: n.time, in: e.bottom, bottom: true) { pin(&ctx, x: x, y: Self.bottomY + h + 2) }
        }
        // playheads
        if let t = playhead.model, let x = xPos(time: t, in: e.top, bottom: false) {
            ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: Self.topY - 4)); p.addLine(to: CGPoint(x: x, y: Self.topY + h + 4)) },
                       with: .color(.red), lineWidth: 2)
        }
        if let t = playhead.take, let x = xPos(time: t, in: e.bottom, bottom: true) {
            ctx.stroke(Path { p in p.move(to: CGPoint(x: x, y: Self.bottomY - 4)); p.addLine(to: CGPoint(x: x, y: Self.bottomY + h + 4)) },
                       with: .color(.red), lineWidth: 2)
        }
    }

    func pin(_ ctx: inout GraphicsContext, x: CGFloat, y: CGFloat) {
        let r = CGRect(x: x - 5, y: y - 5, width: 10, height: 10)
        ctx.fill(Path(ellipseIn: r), with: .color(.accentColor))
        ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 1.5)
    }
}

/// The sound of one recording when there is nothing to compare it with: level over time, onsets and pauses.
struct ProfileStrip: View {
    let profile: RecordingProfile
    var notes: [LessonNote] = []
    var playhead: Double?

    var body: some View {
        GeometryReader { g in
            ScrollView(.horizontal, showsIndicators: false) {
                let dur = max(1, profile.soundEnd - profile.soundStart + 1)
                let w = max(g.size.width, CGFloat(dur) * 24)
                Canvas { ctx, size in
                    let t0 = max(0, profile.soundStart - 0.5)
                    func x(_ t: Double) -> CGFloat { 8 + CGFloat((t - t0) / dur) * (w - 16) }
                    let env = profile.envelope
                    let peak = Double(env.max() ?? 0)
                    func y(_ v: Float) -> CGFloat { size.height - 16 - CGFloat(max(0, min(1, (Double(v) - (peak - 45)) / 45))) * (size.height - 34) }
                    for p in profile.pauses {
                        let r = CGRect(x: x(p.start), y: 4, width: max(2, x(p.end) - x(p.start)), height: size.height - 20)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(Color.teal.opacity(0.18)))
                        ctx.draw(Text(MarkStyle.seconds(p.length)).font(.caption2.weight(.semibold)).foregroundColor(.teal),
                                 at: CGPoint(x: r.midX, y: 12), anchor: .center)
                    }
                    var line = Path()
                    var started = false
                    for (i, v) in env.enumerated() {
                        let t = Double(i) / RecordingProfile.envelopeRate
                        guard t >= t0, t <= profile.soundEnd + 0.5 else { continue }
                        let pt = CGPoint(x: x(t), y: y(v))
                        if started { line.addLine(to: pt) } else { line.move(to: pt); started = true }
                    }
                    ctx.stroke(line, with: .color(.accentColor), lineWidth: 1.5)
                    var ticks = Path()
                    for o in profile.onsets {
                        ticks.move(to: CGPoint(x: x(o), y: size.height - 12))
                        ticks.addLine(to: CGPoint(x: x(o), y: size.height - 4))
                    }
                    ctx.stroke(ticks, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
                    for n in notes {
                        let r = CGRect(x: x(n.time) - 5, y: size.height - 30, width: 10, height: 10)
                        ctx.fill(Path(ellipseIn: r), with: .color(.accentColor))
                    }
                    if let t = playhead {
                        ctx.stroke(Path { p in p.move(to: CGPoint(x: x(t), y: 0)); p.addLine(to: CGPoint(x: x(t), y: size.height)) },
                                   with: .color(.red), lineWidth: 2)
                    }
                }
                .frame(width: w, height: 150)
            }
        }
        .frame(height: 150)
    }
}

/// One named expression in the list under the ladder.
struct MarkRow: View {
    let mark: ExpressiveMark
    let basis: TimingReport.Basis
    let place: String
    var recurrence: (count: Int, of: Int)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(MarkStyle.color(mark.kind)).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    MarkStyle.text(mark.kind, MarkStyle.title(mark)).font(.subheadline.weight(.semibold))
                }
                Text(MarkStyle.detail(mark, basis: basis)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(MarkStyle.amount(mark)).font(.body.monospacedDigit())
                HStack(spacing: 6) {
                    if let r = recurrence {
                        Text("\(r.count + 1) of \(r.of + 1) takes").font(.caption2).foregroundStyle(r.count == r.of ? Color.green : Color.secondary)
                    }
                    Text(place).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
}

import SwiftUI
import AgogikCore

/// Moving beats by hand, for research: where the timing moves a lot, the automatic alignment can miss a beat.
/// The sound's level and onsets are drawn around the chosen beat; the beat is moved by 10 ms steps, dragged,
/// or set on the nearest onset. Tempo follows.
struct BeatEditView: View {
    let takeID: String
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = Player()
    @State private var index = 0
    @State private var edits: [Int: Double] = [:]
    @State private var dragStart: Double?

    static let window = 2.0   // seconds shown on each side of the beat

    var take: Take? { library.take(takeID) }
    var curve: PerformanceCurve? { take?.curve }

    func time(_ i: Int) -> Double? {
        guard let c = curve, c.beats.indices.contains(i) else { return nil }
        return edits[i] ?? c.beats[i].time
    }

    var body: some View {
        NavigationStack {
            Group {
                if let c = curve, !c.beats.isEmpty {
                    editor(c)
                } else {
                    ContentUnavailableView("Nothing to show for this recording yet.", systemImage: "waveform")
                }
            }
            .navigationTitle("Adjust beats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let t = take, !edits.isEmpty { library.correctBeats(of: t, times: edits) }
                        dismiss()
                    }
                    .disabled(edits.isEmpty)
                }
            }
            .onDisappear { player.stop() }
        }
    }

    func editor(_ c: PerformanceCurve) -> some View {
        let b = c.beats[index]
        let t = time(index) ?? b.time
        return Form {
            Section {
                HStack {
                    Button { step(-1, c) } label: { Image(systemName: "chevron.left") }
                        .disabled(index == 0)
                        .accessibilityLabel(Text("Previous beat"))
                    Spacer()
                    VStack(spacing: 2) {
                        Text("m. \(b.label)").font(.title3.weight(.semibold).monospacedDigit())
                        Text(String(format: "%.3f s", t)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { step(1, c) } label: { Image(systemName: "chevron.right") }
                        .disabled(index + 1 >= c.beats.count)
                        .accessibilityLabel(Text("Next beat"))
                }
                .buttonStyle(.borderless)
                .font(.title3)
                GeometryReader { g in
                    BeatWindow(profile: take?.profile, beats: c.beats.indices.compactMap { i in time(i).map { (i, $0) } },
                               selected: index, center: t, window: Self.window, playhead: player.playingID == takeID ? player.time : nil)
                        .gesture(drag(c, width: g.size.width))
                }
                .frame(height: 140)
                HStack {
                    nudge(-0.05, "−50 ms", c)
                    nudge(-0.01, "−10 ms", c)
                    Spacer()
                    nudge(0.01, "+10 ms", c)
                    nudge(0.05, "+50 ms", c)
                }
                .buttonStyle(.bordered)
                .font(.footnote.monospacedDigit())
                Button { snap(c) } label: { Label("Set on the nearest onset", systemImage: "scope") }
                    .disabled(take?.profile == nil)
                Button {
                    if let t0 = time(index), let u = take.flatMap({ library.audioURL(for: $0) }) {
                        player.play(id: takeID, url: u, from: max(0, t0 - 1.5))
                    }
                } label: { Label("Listen from just before this beat", systemImage: "play.fill") }
            } footer: {
                Text("Drag the beat or move it in 10 ms steps. Tempo is measured again from the corrected beats; the original measurement is kept and can be restored.")
            }
            if !edits.isEmpty {
                Section {
                    Text("\(edits.count) beats moved").foregroundStyle(.secondary)
                    Button("Revert", role: .destructive) { edits = [:] }
                }
            }
        }
    }

    func step(_ d: Int, _ c: PerformanceCurve) {
        index = max(0, min(c.beats.count - 1, index + d))
    }

    func bounds(_ c: PerformanceCurve) -> ClosedRange<Double> {
        let lo = index > 0 ? (time(index - 1) ?? 0) + BeatEditing.minimumGap : 0
        let hi = index + 1 < c.beats.count ? (time(index + 1) ?? .infinity) - BeatEditing.minimumGap : .greatestFiniteMagnitude
        return lo...max(lo, hi)
    }

    func set(_ t: Double, _ c: PerformanceCurve) {
        let r = bounds(c)
        let v = min(max(t, r.lowerBound), r.upperBound)
        if abs(v - c.beats[index].time) < 0.0005 { edits[index] = nil } else { edits[index] = v }
    }

    func nudge(_ d: Double, _ title: String, _ c: PerformanceCurve) -> some View {
        Button(title) { if let t = time(index) { set(t + d, c) } }
    }

    func snap(_ c: PerformanceCurve) {
        guard let p = take?.profile, let t = time(index) else { return }
        let r = bounds(c)
        if let o = p.onsets.filter({ r.contains($0) && abs($0 - t) < 0.3 }).min(by: { abs($0 - t) < abs($1 - t) }) { set(o, c) }
    }

    func drag(_ c: PerformanceCurve, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                if dragStart == nil { dragStart = time(index) }
                // the drawing spans 2 × `window` seconds
                let dt = Double(v.translation.width / max(1, width)) * 2 * Self.window
                if let s = dragStart { set(s + dt, c) }
            }
            .onEnded { _ in dragStart = nil }
    }
}

/// Level envelope and onsets of a few seconds around a beat, with the beats as vertical lines.
struct BeatWindow: View {
    let profile: RecordingProfile?
    let beats: [(Int, Double)]
    let selected: Int
    let center: Double
    let window: Double
    var playhead: Double?

    var body: some View {
        Canvas { ctx, size in
            let t0 = center - window, t1 = center + window
            func x(_ t: Double) -> CGFloat { CGFloat((t - t0) / (t1 - t0)) * size.width }
            if let p = profile, !p.envelope.isEmpty {
                var path = Path()
                let i0 = max(0, Int(t0 * RecordingProfile.envelopeRate)), i1 = min(p.envelope.count - 1, Int(t1 * RecordingProfile.envelopeRate) + 1)
                if i1 > i0 {
                    for i in i0...i1 {
                        let t = Double(i) / RecordingProfile.envelopeRate
                        let v = CGFloat(max(0, min(1, (Double(p.envelope[i]) + 70) / 70)))
                        let pt = CGPoint(x: x(t), y: size.height * (1 - v * 0.9))
                        if i == i0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    ctx.stroke(path, with: .color(Color.secondary), lineWidth: 1.5)
                }
                for o in p.onsets where o >= t0 && o <= t1 {
                    var tick = Path()
                    tick.move(to: CGPoint(x: x(o), y: size.height - 10))
                    tick.addLine(to: CGPoint(x: x(o), y: size.height))
                    ctx.stroke(tick, with: .color(Color.secondary.opacity(0.7)), lineWidth: 1)
                }
            }
            for (i, t) in beats where t >= t0 && t <= t1 {
                var line = Path()
                line.move(to: CGPoint(x: x(t), y: 0))
                line.addLine(to: CGPoint(x: x(t), y: size.height - 12))
                ctx.stroke(line, with: .color(i == selected ? Color.accentColor : Color.primary.opacity(0.25)), lineWidth: i == selected ? 2.5 : 1)
            }
            if let ph = playhead, ph >= t0, ph <= t1 {
                var line = Path()
                line.move(to: CGPoint(x: x(ph), y: 0))
                line.addLine(to: CGPoint(x: x(ph), y: size.height))
                ctx.stroke(line, with: .color(.red), lineWidth: 1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityHidden(true)
    }
}

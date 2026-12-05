import SwiftUI
import AgogikCore

/// App Store screenshot compositions (large headline, enlarged device frame, callouts outside the frame).
/// Built from the app's own components and sample data; shown only when launched with -AgogikScreenshot.
struct MarketingView: View {
    let scene: Int
    @EnvironmentObject var library: Library

    var piece: Piece? { library.piece("chopin-op64-1") }

    var headline: LocalizedStringKey {
        switch scene {
        case 1: return "See the held-back beats, the pauses, the push."
        case 2: return "Teacher's notes, pinned to the music."
        case 3: return "Every time, or just once?"
        case 4: return "Every student, week by week."
        case 5: return "No score needed. Piano and violin."
        default: return "Send the model. Compare at home."
        }
    }

    var subline: LocalizedStringKey {
        switch scene {
        case 1: return "Each take is lined up with the model recording, beat by beat."
        case 2: return "A note left on the model shows on every take."
        case 3: return "Takes that agree point to an intention, not an accident."
        case 4: return "How close each week's takes came to the model."
        case 5: return "Record the teacher's demonstration: it becomes the measure."
        default: return "By AirDrop or Messages. Nothing goes through a server."
        }
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let isPad = w > 700
            // iPad screenshots show an iPad, iPhone screenshots an iPhone
            let frameW = isPad ? w * 0.74 : w * 0.80
            let frameH = DeviceFrame<EmptyView>.height(forWidth: frameW, pad: isPad)
            ZStack(alignment: .top) {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                VStack(spacing: 10) {
                    Text(headline)
                        .font(.system(size: isPad ? 56 : 34, weight: .bold))
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.6)
                        .lineLimit(2)
                    Text(subline)
                        .font(.system(size: isPad ? 24 : 16))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    // the screens use illustrative performances, never presented as real usage
                    Text("Screens show sample data.")
                        .font(.system(size: isPad ? 15 : 11))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, w * 0.07)
                .padding(.top, h * 0.085)   // clear of the Dynamic Island area

                DeviceFrame(width: frameW, pad: isPad) {
                    DemoScreen(scene: scene, pad: isPad)
                }
                .frame(width: frameW, height: frameH)
                .position(x: w / 2, y: h * 0.30 + frameH / 2)

                if let callout = callout {
                    callout
                        .scaleEffect(isPad ? 1.5 : 1.0)
                        .position(x: w / 2, y: h * 0.935)   // centred below the screen content: never over it, never cut by the edge
                        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
    }

    var callout: AnyView? {
        guard let d = Demo(library: library), let e = d.focus else { return nil }
        switch scene {
        case 1:
            return AnyView(CalloutCard(color: MarkStyle.color(e.kind), title: MarkStyle.title(e.kind) + "  " + MarkStyle.amount(e),
                                       detail: d.place(e) + " · " + String(localized: "compared with the model")))
        case 2:
            return AnyView(CalloutCard(color: .accentColor, title: String(localized: "Notes on the model"),
                                       detail: String(localized: "Shown on every take")))
        case 3:
            let n = d.recurrence.counts[e.id] ?? 0
            let every = n == d.recurrence.takes
            return AnyView(CalloutCard(color: every ? .green : .orange, title: String(localized: "\(n + 1) of \(d.recurrence.takes + 1) takes"),
                                       detail: every ? String(localized: "The same place every time") : String(localized: "The same place, more than once")))
        case 4:
            let w = d.weeks.compactMap(\.difference)
            guard let a = w.first, let b = w.last, w.count > 1 else { return nil }
            return AnyView(CalloutCard(color: .green, title: String(localized: "Difference \(Int((a * 100).rounded()))% → \(Int((b * 100).rounded()))%"),
                                       detail: String(localized: "Week by week")))
        case 5:
            return AnyView(CalloutCard(color: .red, title: String(localized: "Record first"),
                                       detail: String(localized: "Choose the piece after playing")))
        default:
            return AnyView(CalloutCard(color: .accentColor, title: String(localized: "Device to device"),
                                       detail: String(localized: "No account, no server")))
        }
    }
}

/// Sample comparison: a student's take against the teacher's model, from the demo data.
@MainActor
struct Demo {
    let piece: Piece
    let model: Take
    let take: Take
    let report: TimingReport
    let focus: ExpressiveMark?
    let recurrence: (counts: [String: Int], takes: Int)
    let student: Student?
    let weeks: [WeekSummary]

    init?(library: Library) {
        guard let p = library.piece("chopin-op64-1"), let m = library.model(for: p),
              let t = library.take("demo-own"), let r = TakeComparison.report(t, against: m) else { return nil }
        piece = p; model = m; take = t; report = r
        focus = r.expressions.filter { $0.kind == .tame }.max { $0.amount < $1.amount } ?? r.expressions.first
        recurrence = TakeComparison.recurrence(of: r, take: t, target: m, others: library.takes(for: p))
        student = library.students.first
        weeks = student.map { StudentProgress.weeks(of: $0, piece: p, library: library) } ?? []
    }

    func place(_ e: ExpressiveMark) -> String {
        if let l = report.segments.first(where: { $0.index == e.fromSegment })?.label { return String(localized: "m. \(l)") }
        return timeLabel(e.start)
    }

    /// The report cut to `beats` beats around the focus, so the ladder fits the screen.
    func window(beats: Int) -> TimingReport {
        guard let f = focus, let c = report.segments.firstIndex(where: { $0.index == f.fromSegment }) else { return report }
        let lo = max(0, c - beats / 3), hi = min(report.segments.count - 1, lo + beats - 1)
        var r = report
        r.segments = Array(report.segments[lo...hi])
        let a = r.segments.first!.index, b = r.segments.last!.index
        r.expressions = report.expressions.filter { $0.fromSegment >= a && $0.toSegment <= b }
        return r
    }
}

struct CalloutCard: View {
    var color: Color
    var title: String
    var detail: String
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 6, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 20, weight: .bold))
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// A plain bezel around app content rendered at the device's own point size and scaled to fit:
/// an iPhone with its Dynamic Island, or an iPad (no island, thin even bezel, 4:3-ish screen).
struct DeviceFrame<Content: View>: View {
    var width: CGFloat
    var pad: Bool = false
    @ViewBuilder var content: Content

    /// The iPad screen is laid out at a smaller point size than a real 13-inch iPad (same 820:1180 shape), so the
    /// app's text and charts read large on the page instead of leaving most of the screen empty.
    static func inner(pad: Bool) -> CGSize { pad ? CGSize(width: 560, height: 806) : CGSize(width: 393, height: 852) }
    static func bezel(_ width: CGFloat, pad: Bool) -> CGFloat { width * (pad ? 0.022 : 0.035) }
    static func height(forWidth width: CGFloat, pad: Bool) -> CGFloat {
        let i = inner(pad: pad), b = bezel(width, pad: pad)
        return i.height * (width - b * 2) / i.width + b * 2
    }

    var body: some View {
        let inner = Self.inner(pad: pad)
        let bezel = Self.bezel(width, pad: pad)
        let scale = (width - bezel * 2) / inner.width
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: pad ? width * 0.045 : width * 0.13).fill(Color.black)
            content
                .frame(width: inner.width, height: inner.height)
                .background(Color(uiColor: .systemGroupedBackground))
                .overlay(alignment: .top) {
                    // the Dynamic Island belongs to the drawn iPhone, not to the page behind it
                    if !pad { Capsule().fill(Color.black).frame(width: 126, height: 37).padding(.top, 11) }
                }
                .clipShape(RoundedRectangle(cornerRadius: pad ? 18 : 48))
                .scaleEffect(scale, anchor: .top)
                .frame(width: inner.width * scale, height: inner.height * scale, alignment: .top)
                .padding(.top, bezel)
        }
    }
}

/// The app screen shown inside the frame.
struct DemoScreen: View {
    let scene: Int
    var pad: Bool = false
    @EnvironmentObject var library: Library
    @State private var selected: Int?

    var body: some View {
        VStack(spacing: 0) {
            if pad {
                // iPad status bar: time and date on the left, no island
                HStack {
                    Text("9:41  Tue Jan 9").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "wifi")
                        Image(systemName: "battery.100")
                    }
                    .font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 14)
            } else {
                HStack {
                    Text("9:41").font(.system(size: 16, weight: .semibold)).frame(width: 96)
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "cellularbars")
                        Image(systemName: "wifi")
                        Image(systemName: "battery.100")
                    }
                    .font(.system(size: 14, weight: .semibold)).frame(width: 96)
                }
                .frame(height: 37).padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 6)
            }
            if let d = Demo(library: library) {
                switch scene {
                case 4: studentScreen(d)
                case 5: homeScreen
                case 6: lessonScreen(d)
                default: pieceScreen(d)
                }
            }
            Spacer(minLength: 0)
        }
    }

    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 14)
    }

    func pieceScreen(_ d: Demo) -> some View {
        let r = d.window(beats: 26)
        return VStack(alignment: .leading, spacing: 12) {
            Text(d.piece.displayTitle).font(.system(size: 22, weight: .bold)).padding(.horizontal, 18)
            Text("Compared with \(d.model.displayName)").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 18)
            ladderCard(d, r)
            if scene == 1 { segmentCard(d, r) }
            if scene == 2 {
                notesCard(d)
            } else {
                marksCard(d)
            }
        }
        .onAppear { focusSegment(d, r) }
    }

    func focusSegment(_ d: Demo, _ r: TimingReport) {
        guard scene == 1, let f = d.focus else { return }
        selected = r.segments.firstIndex { $0.index == f.fromSegment }
    }

    func ladderCard(_ d: Demo, _ r: TimingReport) -> some View {
        let notes: [LessonNote] = scene == 2 ? d.model.lessonNotes : []
        return card {
            VStack(alignment: .leading, spacing: 10) {
                ReportSummary(report: d.report, targetName: d.model.displayName)
                TimingLadder(report: r, modelNotes: notes, takeNotes: [],
                             topLabel: String(localized: "Model"), bottomLabel: String(localized: "This take"), selected: $selected)
            }
        }
    }

    func segmentCard(_ d: Demo, _ r: TimingReport) -> some View {
        let label = d.focus.map { d.place($0) } ?? ""
        return card {
            VStack(alignment: .leading, spacing: 10) {
                Text(label).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Label("Model from here", systemImage: "play.fill")
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                    Label("This take from here", systemImage: "play.fill")
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                }
                .font(.footnote)
                .foregroundStyle(Color.accentColor)
                Label("Add a note here", systemImage: "text.bubble").font(.footnote).foregroundStyle(Color.accentColor)
            }
        }
    }

    func notesCard(_ d: Demo) -> some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(d.model.lessonNotes) { (n: LessonNote) in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: "text.bubble.fill").foregroundStyle(Color.accentColor)
                        Text(n.text).font(.subheadline)
                        Spacer()
                        Text(timeLabel(n.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    func topMarks(_ d: Demo) -> [ExpressiveMark] {
        let sorted = d.report.expressions.sorted { $0.amount > $1.amount }
        return Array(sorted.prefix(scene == 3 ? 4 : 3))
    }

    func marksCard(_ d: Demo) -> some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(topMarks(d)) { (e: ExpressiveMark) in
                    MarkRow(mark: e, basis: d.report.basis, place: d.place(e), recurrence: recurrence(e, d))
                }
            }
        }
    }

    func recurrence(_ e: ExpressiveMark, _ d: Demo) -> (count: Int, of: Int)? {
        guard scene == 3 else { return nil }
        return (count: d.recurrence.counts[e.id] ?? 0, of: d.recurrence.takes)
    }

    var homeScreen: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Agogik").font(.system(size: 32, weight: .bold)).padding(.horizontal, 18)
            card {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Color.red).frame(width: 44, height: 44)
                        Image(systemName: "mic.fill").foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Record").font(.headline)
                        Text("Choose the piece after playing").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text("Pieces").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 28)
            card {
                VStack(spacing: 0) {
                    ForEach(Array(library.recentPieces.prefix(4).enumerated()), id: \.offset) { i, p in
                        HStack(spacing: 12) {
                            Image(systemName: p.instrument.symbol).foregroundStyle(.secondary).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.displayTitle).font(.body)
                                HStack(spacing: 6) {
                                    Text(p.instrument.title)
                                    Text("·")
                                    Text(p.hasScore ? "With a score" : "No score")
                                    if library.model(for: p) != nil { Image(systemName: "star.fill").foregroundStyle(.orange) }
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 9)
                        if i < min(4, library.recentPieces.count) - 1 { Divider().padding(.leading, 36) }
                    }
                }
            }
        }
    }

    func studentScreen(_ d: Demo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(d.student?.displayName ?? "").font(.system(size: 28, weight: .bold)).padding(.horizontal, 18)
            Text(d.piece.displayTitle).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 18)
            Text("Week by week").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 28)
            card {
                WeekChart(weeks: d.weeks).frame(height: pad ? 260 : 170)
            }
            card {
                VStack(spacing: 0) {
                    ForEach(Array(d.weeks.reversed().enumerated()), id: \.offset) { i, w in
                        HStack {
                            Text("Week of \(w.start.formatted(.dateTime.month().day()))")
                            Spacer()
                            Text("\(w.takes.count) recordings").foregroundStyle(.secondary)
                            if let x = w.difference {
                                Text("Difference \(Int((x * 100).rounded()))%").monospacedDigit()
                            }
                        }
                        .font(.subheadline)
                        .padding(.vertical, 9)
                        if i < d.weeks.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    func lessonScreen(_ d: Demo) -> some View {
        VStack(spacing: 18) {
            Text(d.piece.displayTitle).font(.system(size: 22, weight: .bold)).padding(.top, 6)
            card {
                VStack(alignment: .leading, spacing: 10) {
                    Label(d.model.displayName, systemImage: "star.fill").foregroundStyle(.primary)
                    ForEach(d.model.lessonNotes) { n in
                        Label(n.text, systemImage: "text.bubble").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Image(systemName: "doc.richtext").font(.system(size: 44)).foregroundStyle(Color.accentColor).padding(.top, 8)
            Text("Send it with AirDrop, Messages, LINE or Mail. Opening it in Agogik adds the recordings and the notes. Nothing goes through a server.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 30)
            Label("Send", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.white)
                .padding(.horizontal, 24)
        }
    }
}

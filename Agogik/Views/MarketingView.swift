import SwiftUI
import AgogikCore

/// App Store screenshot compositions (large headline, enlarged device frame, callouts outside the frame).
/// Built from the app's own components and sample data; shown only when launched with -AgogikScreenshot.
struct MarketingView: View {
    let scene: Int
    @EnvironmentObject var library: Library

    var piece: Piece? { library.pieces.first { $0.id == "chopin-op64-1" } ?? library.pieces.first { !$0.references.isEmpty } }

    var headline: LocalizedStringKey {
        switch scene {
        case 1: return "Your rubato, measured beat by beat."
        case 2: return "Side by side with the masters."
        case 3: return "Where you stand among pianists."
        case 4: return "Teacher and students, on one screen."
        default: return "Share the curve, not just the sound."
        }
    }

    var subline: LocalizedStringKey {
        switch scene {
        case 1: return "The score sets every beat. Tempo and dynamics, measured on the device."
        case 2: return "Rachmaninoff, Cortot. Public-domain recordings included."
        case 3: return "Shared curves form each piece's distribution of interpretations."
        case 4: return "Invite a class for free. Students send curves, not recordings."
        default: return "Image and short video for social media. CSV for research."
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
                    // the screens use illustrative performances and an illustrative distribution, never presented as real usage
                    Text("Screens show sample data.")
                        .font(.system(size: isPad ? 15 : 11))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, w * 0.07)
                .padding(.top, h * 0.085)   // clear of the Dynamic Island area

                DeviceFrame(width: frameW, pad: isPad) {
                    PhoneScreen(scene: scene, piece: piece, pad: isPad)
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
        guard let p = piece else { return nil }
        let own = library.performances(for: p).first { $0.student == nil }
        let ref = library.references(for: p).first
        switch scene {
        case 2:
            return AnyView(CalloutCard(color: .accentColor, title: String(localized: "Hear that bar in both"),
                                       detail: String(localized: "Tap a beat to play from it")))
        case 1:
            guard let o = own, let r = ref else { return nil }
            let d = Compare.deviations(o.curve, against: r.curve).first { $0.kind == .heldBack || $0.kind == .rushed }
            guard let dev = d else { return nil }
            return AnyView(CalloutCard(color: DeviationStyle.color(dev.kind), title: DeviationStyle.title(dev.kind) + "  " + DeviationStyle.amount(dev),
                                       detail: spanLabel(dev.fromBeat, dev.toBeat, in: o.curve) + " · vs " + r.label))
        case 3:
            guard let o = own, let d = MarketingData.distribution else { return nil }
            let p = Compare.percentile(Interpretation.rubato(o.curve), in: d.rubato)
            let title = p >= 0.5 ? String(localized: "Freer than \(Int((p * 100).rounded()))%")
                                 : String(localized: "Steadier than \(Int(((1 - p) * 100).rounded()))%")
            return AnyView(CalloutCard(color: .accentColor, title: title,
                                       detail: String(localized: "of \(d.n) shared performances")))
        case 4:
            return AnyView(CalloutCard(color: .green, title: String(localized: "3 students"),
                                       detail: String(localized: "Curves arrive as files")))
        default:
            return nil
        }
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

    static func inner(pad: Bool) -> CGSize { pad ? CGSize(width: 820, height: 1180) : CGSize(width: 393, height: 852) }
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

/// Sample data used only for screenshots.
enum MarketingData {
    static let distribution: Distribution? = {
        guard let url = Bundle.main.url(forResource: "demo-distribution", withExtension: "json", subdirectory: "Catalog") ??
                Bundle.main.url(forResource: "demo-distribution", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Distribution.self, from: data)
    }()
}

/// The app screen shown inside the frame.
struct PhoneScreen: View {
    let scene: Int
    let piece: Piece?
    var pad: Bool = false
    @EnvironmentObject var library: Library
    @State private var selection: Double?

    /// iPad screens have room for a taller chart and list.
    var block: CGFloat { pad ? 380 : 230 }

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
            if let p = piece {
                content(p)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder func content(_ p: Piece) -> some View {
        let own = library.performances(for: p).filter { $0.student == nil }
        let refs = library.references(for: p)
        let records = Array(own.prefix(1)) + refs
        switch scene {
        case 4:
            classScreen(p, refs: refs)
        case 5:
            shareScreen(p, own: own.first, ref: refs.first)
        default:
            VStack(alignment: .leading, spacing: 12) {
                Text(p.displayTitle).font(.system(size: 22, weight: .bold)).padding(.horizontal, 18)
                Text(p.composer).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 18)
                card {
                    chart(records: records, primary: own.first, against: refs.first, band: scene == 3)
                        .frame(height: block)
                }
                if scene == 3, let d = MarketingData.distribution, let o = own.first {
                    List { DistributionSection(distribution: d, curve: o.curve) }
                        .scrollDisabled(true)
                        .frame(height: block)
                } else if scene == 2, let o = own.first, let r = refs.first {
                    listen(o, r)
                } else if let o = own.first, let r = refs.first {
                    insights(o, r)
                }
            }
        }
    }

    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(12)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 14)
    }

    func chart(records: [PerformanceRecord], primary: PerformanceRecord?, against: PerformanceRecord?, band: Bool) -> some View {
        let series = records.enumerated().map { i, r in
            CurveSeries(id: r.id, name: r.student ?? r.label, color: r.id == primary?.id ? .accentColor : CurveBuilder.palette[i % CurveBuilder.palette.count],
                        points: CurveBuilder.points(CurveBuilder.values(r.curve, metric: .tempo, smooth: true, strength: 2)), isPrimary: r.id == primary?.id)
        }
        let devs = (primary != nil && against != nil) ? Compare.deviations(primary!.curve, against: against!.curve).filter { $0.kind == .rushed || $0.kind == .heldBack } : []
        let b = band ? MarketingData.distribution.map { CurveBuilder.band($0, metric: .tempo) } ?? [] : []
        return VStack(alignment: .leading, spacing: 8) {
            Text("Tempo").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            CurveChart(series: series.sorted { !$0.isPrimary && $1.isPrimary }, band: b, deviations: devs, metric: .tempo,
                       measureLabels: measureLabels(records.map(\.curve)), playhead: nil, compact: true, selection: $selection)
            HStack(spacing: 10) {
                ForEach(series) { s in
                    HStack(spacing: 4) {
                        Circle().fill(s.color).frame(width: 7, height: 7)
                        Text(s.name).font(.caption2)
                    }
                }
            }
        }
    }

    func insights(_ o: PerformanceRecord, _ r: PerformanceRecord) -> some View {
        let devs = Compare.deviations(o.curve, against: r.curve).filter { $0.kind == .rushed || $0.kind == .heldBack }.prefix(2)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Where it rushed or held back").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 18)
            VStack(spacing: 0) {
                ForEach(Array(devs.enumerated()), id: \.offset) { i, d in
                    HStack {
                        RoundedRectangle(cornerRadius: 2).fill(DeviationStyle.color(d.kind)).frame(width: 4, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(DeviationStyle.title(d.kind)).font(.subheadline.weight(.semibold))
                            Text(spanLabel(d.fromBeat, d.toBeat, in: o.curve)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(DeviationStyle.amount(d)).font(.body.monospacedDigit())
                    }
                    .padding(.vertical, 8).padding(.horizontal, 14)
                    if i < devs.count - 1 { Divider().padding(.leading, 14) }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 14)
        }
    }

    /// Scene 2: a beat selected in the chart, with both recordings ready to play from that bar.
    func listen(_ o: PerformanceRecord, _ r: PerformanceRecord) -> some View {
        let dev = Compare.deviations(o.curve, against: r.curve).first { $0.kind == .heldBack || $0.kind == .rushed }
        let beat = dev.map { ($0.fromBeat + $0.toBeat) / 2 } ?? o.curve.beats.count / 2
        let b = o.curve.beats.first { $0.index == beat }
        return VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: b.map { "m. \($0.measure) · \($0.beat)" } ?? "").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 18)
            VStack(spacing: 0) {
                ForEach(Array([o, r].enumerated()), id: \.offset) { i, rec in
                    HStack(spacing: 12) {
                        Image(systemName: i == 0 ? "speaker.wave.2.fill" : "play.fill")
                            .font(.subheadline).foregroundStyle(i == 0 ? Color.accentColor : CurveBuilder.palette[1])
                            .frame(width: 22)
                        Text(rec.label).font(.subheadline.weight(.semibold))
                        Spacer()
                        let v = rec.curve.beats.first { $0.index == beat }?.bpm
                        Text(verbatim: v.map { String(format: "%.0f BPM", $0) } ?? "").font(.body.monospacedDigit())
                    }
                    .padding(.vertical, 11).padding(.horizontal, 14)
                    if i == 0 { Divider().padding(.leading, 48) }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 14)
        }
        .onAppear { selection = Double(beat) }
    }

    func classScreen(_ p: Piece, refs: [PerformanceRecord]) -> some View {
        let students = library.performances.filter { $0.student != nil && $0.pieceID == p.id }
        return VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Thursday lessons")).font(.system(size: 22, weight: .bold)).padding(.horizontal, 18)
            card {
                chart(records: Array(students.prefix(2)) + Array(refs.prefix(1)), primary: students.first, against: refs.first, band: false)
                    .frame(height: block)
            }
            VStack(spacing: 0) {
                ForEach(Array(students.enumerated()), id: \.offset) { i, r in
                    HStack {
                        Image(systemName: "person.crop.circle").font(.title2).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.student ?? "").font(.subheadline.weight(.semibold))
                            Text(verbatim: "\(Int(r.curve.medianBPM)) BPM").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 9).padding(.horizontal, 14)
                    if i < students.count - 1 { Divider().padding(.leading, 50) }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 14)
        }
    }

    @ViewBuilder func shareScreen(_ p: Piece, own: PerformanceRecord?, ref: PerformanceRecord?) -> some View {
        if let o = own {
            let devs = ref.map { Compare.deviations(o.curve, against: $0.curve).filter { $0.kind == .rushed || $0.kind == .heldBack } } ?? []
            let data = CardData.make(piece: p, primary: o, other: ref, deviations: devs)
            VStack(spacing: 18) {
                Text("Share").font(.headline).padding(.top, 8)
                ShareCardView(data: data, size: CGSize(width: 360, height: 450))
                    .scaleEffect(0.95)
                    .frame(width: 342, height: 428)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                Label("Share image", systemImage: "photo")
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.white)
                    .padding(.horizontal, 24)
                Label("Make a 20-second video", systemImage: "video.badge.plus")
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 24)
            }
        }
    }
}

import SwiftUI
import UniformTypeIdentifiers
import AgogikCore

/// What the primary curve is compared with when finding where it rushed or held back.
enum ComparisonTarget: Hashable {
    case record(String)
    case distribution
}

struct PieceView: View {
    let piece: Piece
    @EnvironmentObject var library: Library
    @EnvironmentObject var share: ShareService
    @EnvironmentObject var classes: ClassStore
    @EnvironmentObject var analysis: AnalysisService
    @StateObject private var player = Player()

    @State private var metric: CurveMetric = .tempo
    @State private var smooth = true
    @State private var visible: Set<String> = []
    @State private var primaryID: String?
    @State private var comparison: ComparisonTarget?
    @State private var showBand = true
    @State private var relativeTempo = false
    @State private var selection: Double?
    @State private var showRecorder = false
    @State private var showAudioImporter = false
    @State private var pendingImport: URL?
    @State private var showClassroom = false
    @State private var errorMessage: String?
    @State private var csvURL: URL?
    @State private var renaming: PerformanceRecord?
    @State private var renameText = ""
    @State private var showConsentFor: PerformanceRecord?
    @State private var shareTarget: PerformanceRecord?
    @State private var initialized = false

    var own: [PerformanceRecord] { library.performances(for: piece).filter { $0.student == nil } }
    var received: [PerformanceRecord] { library.performances(for: piece).filter { $0.student != nil } }
    var references: [PerformanceRecord] { library.references(for: piece) }
    var all: [PerformanceRecord] { own + received + references }

    var primary: PerformanceRecord? { all.first { $0.id == primaryID } ?? own.first ?? received.first ?? references.first }

    var pieceKey: String? { primary?.curve.pieceKey }
    var distribution: Distribution? { pieceKey.flatMap { share.distributions[$0] } }

    var comparisonRecord: PerformanceRecord? {
        if case .record(let id) = comparison { return all.first { $0.id == id } }
        return nil
    }

    /// The curve the primary is measured against.
    var comparisonCurve: PerformanceCurve? {
        switch comparison {
        case .record: return comparisonRecord?.curve
        case .distribution: return distributionCurve
        case nil: return nil
        }
    }

    /// The distribution's median as a pseudo-curve on the primary's grid.
    var distributionCurve: PerformanceCurve? {
        guard let d = distribution, d.n >= 3, var c = primary?.curve else { return nil }
        let med = d.medianCurve()
        let lev = Dictionary(uniqueKeysWithValues: d.beats.filter { $0.level.count == 5 }.map { ($0.i, $0.level[2]) })
        c.beats = c.beats.compactMap { b in
            guard let t = med[b.index] else { return nil }
            var x = b
            x.bpm = t
            x.relLevel = lev[b.index] ?? 0
            return x
        }
        let s = c.beats.compactMap { $0.bpm }.sorted()
        c.medianBPM = s.isEmpty ? 0 : s[s.count / 2]
        return c
    }

    var deviations: [Deviation] {
        guard let p = primary?.curve, let c = comparisonCurve, p.id != c.id || comparison == .distribution else { return [] }
        let devs = Compare.deviations(p, against: c)
        return devs.filter { metric == .tempo ? ($0.kind == .rushed || $0.kind == .heldBack) : ($0.kind == .louder || $0.kind == .softer) }
    }

    var color: [String: Color] {
        var map: [String: Color] = [:]
        var k = 0
        for r in all {
            if r.id == primary?.id { map[r.id] = .accentColor; continue }
            map[r.id] = CurveBuilder.palette[k % CurveBuilder.palette.count]
            k += 1
        }
        return map
    }

    var chartSeries: [CurveSeries] {
        let colors = color
        return all.filter { visible.contains($0.id) || $0.id == primary?.id }.map { r in
            CurveSeries(id: r.id, name: r.label, color: colors[r.id] ?? .gray,
                        points: CurveBuilder.points(CurveBuilder.values(r.curve, metric: metric, smooth: smooth, relative: relativeTempo)),
                        isPrimary: r.id == primary?.id)
        }.sorted { !$0.isPrimary && $1.isPrimary }
    }

    var playheadBeat: Double? {
        guard let id = player.playingID, let r = all.first(where: { $0.id == id }) else { return nil }
        let t = player.time
        let beats = r.curve.beats
        guard let k = beats.lastIndex(where: { $0.time <= t }) else { return nil }
        if k + 1 < beats.count {
            let a = beats[k], b = beats[k + 1]
            let f = (t - a.time) / max(0.001, b.time - a.time)
            return Double(a.index) + min(1, max(0, f)) * Double(b.index - a.index)
        }
        return Double(beats[k].index)
    }

    var body: some View {
        List {
            Section {
                chartCard
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            }
            Section {
                actionButtons
            }
            if primary != nil {
                insightsSection
            }
            if let d = distribution, let p = primary, d.n > 0 {
                DistributionSection(distribution: d, curve: p.curve)
            } else if Server.isAvailable, primary != nil {
                Section("Interpretations of this piece") {
                    if let key = pieceKey, share.loading.contains(key) {
                        ProgressView()
                    } else {
                        Text("No shared performances of this edition yet. Shared curves build the distribution over time.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if !own.isEmpty {
                Section("Measured on this device") {
                    ForEach(own) { r in row(r) }
                }
            }
            if !received.isEmpty {
                Section("From students") {
                    ForEach(received) { r in row(r) }
                }
            }
            if !references.isEmpty {
                Section {
                    ForEach(references) { r in row(r) }
                } header: {
                    Text("Historical recordings")
                } footer: {
                    Text("Recordings released in 1925 or earlier, in the public domain. Measured with the same engine.")
                }
            }
            if piece.scoreURL == nil {
                Section {
                    Text("This piece came with a student's curve. Import the same MusicXML score to record it here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(piece.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .onAppear(perform: setup)
        .task(id: pieceKey) {
            if let k = pieceKey { await share.loadDistribution(k) }
        }
        .sheet(isPresented: $showRecorder) {
            RecordSheet(piece: piece) { file, options in
                Task { await analyzeRecording(fileName: file, source: .selfPerformance, performer: nil, options: options) }
            }
        }
        .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: [.audio, .movie, .mpeg4Audio, .wav, .mp3, .aiff]) { result in
            if case .success(let url) = result { pendingImport = url }
        }
        .sheet(item: Binding(get: { pendingImport.map { ImportRequest(url: $0) } }, set: { pendingImport = $0?.url })) { req in
            ImportSourceSheet(url: req.url) { source, performer in
                pendingImport = nil
                Task { await importRecording(req.url, source: source, performer: performer) }
            }
        }
        .fullScreenCover(isPresented: $showClassroom) {
            ClassroomView(piece: piece, records: all, colors: color, primaryID: primary?.id)
        }
        .sheet(item: $showConsentFor) { r in
            ConsentSheet {
                share.consentGiven = true
                showConsentFor = nil
                Task { await doShare(r) }
            }
        }
        .sheet(item: $shareTarget) { r in
            ShareCardSheet(piece: piece, primary: r, comparison: comparisonRecord ?? references.first(where: { $0.id != r.id }),
                           deviations: deviationsFor(r), metric: metric,
                           audioURL: library.audioURL(for: r, piece: piece))
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") { if let r = renaming { library.rename(r, to: renameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Could not complete", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .overlay {
            if analysis.isRunning { AnalysisOverlay(progress: analysis.progress) }
        }
        .onDisappear { player.stop() }
    }

    struct ImportRequest: Identifiable { var url: URL; var id: String { url.absoluteString } }

    // MARK: sections

    var chartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Metric", selection: $metric) {
                    ForEach(CurveMetric.allCases) { m in Text(m.title).tag(m) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
                Spacer()
                Menu {
                    Toggle("Smooth (about one measure)", isOn: $smooth)
                    if metric == .tempo { Toggle("Tempo relative to each performance's pace", isOn: $relativeTempo) }
                    if distribution != nil { Toggle("Show distribution", isOn: $showBand) }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
            }
            if all.isEmpty {
                EmptyChartHint()
                    .frame(height: 220)
            } else {
                CurveChart(series: chartSeries, band: showBand ? distribution.map { CurveBuilder.band($0, metric: metric, relative: relativeTempo) } ?? [] : [],
                           deviations: deviations, metric: metric, measureLabels: measureLabels(all.map(\.curve)),
                           playhead: playheadBeat, selection: $selection)
                    .frame(height: 240)
                selectionReadout
                legend
                if metric == .dynamics {
                    Text("Loudness relative to each recording's median. The room and the microphone change absolute levels, so the curves are compared by their shape.")
                        .font(.caption2).foregroundStyle(.secondary)
                } else if relativeTempo {
                    Text("100% is each performance's own median pace.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder var selectionReadout: some View {
        if let x = selection, let p = primary {
            let idx = Int(x.rounded())
            let label = p.curve.beats.first { $0.index == idx }?.label ?? "\(idx)"
            HStack(spacing: 12) {
                Text("m. \(label)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                ForEach(chartSeries.prefix(4)) { s in
                    if let v = s.points.first(where: { Int($0.x) == idx })?.y {
                        let text = Text(metric == .tempo ? String(format: relativeTempo ? "%.0f%%" : "%.0f", v) : String(format: "%+.1f", v))
                            .font(.caption.monospacedDigit().weight(.semibold))
                        if let r = all.first(where: { $0.id == s.id }), let url = library.audioURL(for: r, piece: piece),
                           let t = r.curve.beats.first(where: { $0.index == idx })?.time {
                            // hear this measure in this recording; tap another value to switch recordings at the same place
                            Button {
                                player.play(id: r.id, url: url, from: t - 0.3)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: player.playingID == r.id ? "speaker.wave.2.fill" : "play.fill").font(.caption2)
                                    text
                                }
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(s.color)
                            .accessibilityLabel(Text("Play from here"))
                        } else {
                            text.foregroundStyle(s.color)
                        }
                    }
                }
            }
        }
    }

    var legend: some View {
        let colors = color
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(all) { r in
                    let on = visible.contains(r.id) || r.id == primary?.id
                    Button {
                        if r.id == primary?.id { return }
                        if on { visible.remove(r.id) } else { visible.insert(r.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(colors[r.id] ?? .gray).frame(width: 8, height: 8)
                            Text(r.label).font(.caption).lineLimit(1)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(on ? Color.secondary.opacity(0.14) : Color.clear, in: Capsule())
                        .overlay(Capsule().stroke(Color.secondary.opacity(0.25)))
                        .opacity(on ? 1 : 0.5)
                    }
                    .buttonStyle(.plain)
                }
                if showBand, distribution != nil {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.25)).frame(width: 12, height: 8)
                        Text("Middle 50% of shared performances").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                showRecorder = true
            } label: {
                Label("Record", systemImage: "record.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(piece.scoreURL == nil || analysis.isRunning)
            Button {
                showAudioImporter = true
            } label: {
                Label("Import a recording", systemImage: "waveform")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(piece.scoreURL == nil || analysis.isRunning)
            if let ref = piece.references.first, own.isEmpty {
                Button {
                    Task { await tryWithReference(ref) }
                } label: {
                    Text("Try with the historical recording")
                        .font(.footnote)
                }
                .buttonStyle(.borderless)
                .disabled(analysis.isRunning)
                .padding(.top, 2)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    @ViewBuilder var insightsSection: some View {
        Section {
            Picker("Compare with", selection: Binding(get: { comparison }, set: { comparison = $0 })) {
                Text("—").tag(ComparisonTarget?.none)
                if distributionCurve != nil {
                    Text("Median of shared performances").tag(ComparisonTarget?.some(.distribution))
                }
                ForEach(all.filter { $0.id != primary?.id }) { r in
                    Text(r.label).tag(ComparisonTarget?.some(.record(r.id)))
                }
            }
            if comparisonCurve == nil {
                Text("Choose a performance to compare with. Agogik shows where this performance moves ahead or takes time, relative to each one's own pace.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if deviations.isEmpty {
                Text("No clear differences at this threshold (8% tempo, 3 dB).")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let p = primary {
                ForEach(Array(deviations.prefix(6).enumerated()), id: \.offset) { _, d in
                    HStack {
                        RoundedRectangle(cornerRadius: 2).fill(DeviationStyle.color(d.kind)).frame(width: 4, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(DeviationStyle.title(d.kind)).font(.subheadline.weight(.semibold))
                            Text(spanLabel(d.fromBeat, d.toBeat, in: p.curve)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(DeviationStyle.amount(d)).font(.body.monospacedDigit())
                    }
                }
            }
        } header: {
            Text(metric == .tempo ? "Where it rushed or held back" : "Where it was louder or softer")
        } footer: {
            if let p = primary { Text("Measured: \(p.label)") }
        }
    }

    // MARK: rows

    func row(_ r: PerformanceRecord) -> some View {
        let isPrimary = r.id == primary?.id
        return HStack(spacing: 12) {
            Circle().fill(color[r.id] ?? .gray).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(r.student.map { "\($0) · \(r.label)" } ?? r.label).font(.body).lineLimit(1)
                    if isPrimary { Image(systemName: "star.fill").font(.caption2).foregroundStyle(Color.accentColor) }
                }
                HStack(spacing: 8) {
                    Text(String(format: "%.0f BPM", r.curve.medianBPM))
                    if let last = r.curve.beats.last, let first = r.curve.beats.first {
                        Text(Duration.seconds(last.time - first.time).formatted(.time(pattern: .minuteSecond)))
                    }
                    if r.curve.isLowConfidence {
                        Label("Uncertain match", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    } else if r.shared != nil {
                        Label("Shared", systemImage: "person.3").foregroundStyle(.secondary)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let url = library.audioURL(for: r, piece: piece) {
                Button {
                    player.toggle(id: r.id, url: url)
                } label: {
                    Image(systemName: player.playingID == r.id ? "stop.circle.fill" : "play.circle")
                        .font(.title2)
                }
                .buttonStyle(.borderless)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            primaryID = r.id
            visible.insert(r.id)
            if case .record(let id) = comparison, id == r.id { comparison = nil }
        }
        .contextMenu { menu(for: r) }
        .swipeActions(edge: .trailing) {
            if r.source != .reference || r.audioFile != nil {
                Button(role: .destructive) { delete(r) } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    @ViewBuilder func menu(for r: PerformanceRecord) -> some View {
        Button { primaryID = r.id; visible.insert(r.id) } label: { Label("Measure this one", systemImage: "star") }
        Button { comparison = .record(r.id); visible.insert(r.id) } label: { Label("Compare with this", systemImage: "arrow.left.arrow.right") }
        Button { shareTarget = r } label: { Label("Image or video for social media", systemImage: "square.and.arrow.up") }
        if r.isOwn {
            if r.shared == nil {
                Button { requestShare(r) } label: { Label("Add to the distribution", systemImage: "person.3") }
                    .disabled(!Server.isAvailable || r.curve.isLowConfidence)
            } else {
                Button { Task { await unshare(r) } } label: { Label("Withdraw from the distribution", systemImage: "person.3.sequence") }
            }
            ForEach(classes.memberships) { m in
                if let url = try? classes.submissionFile(r, membership: m, catalogID: piece.catalogID) {
                    ShareLink(item: url) { Label("Send to \(m.className)", systemImage: "paperplane") }
                }
            }
            Button { renaming = r; renameText = r.label } label: { Label("Rename", systemImage: "pencil") }
        }
        if let url = try? csvFile([r]) {
            ShareLink(item: url) { Label("Export CSV", systemImage: "tablecells") }
        }
        if r.source != .reference {
            Button(role: .destructive) { delete(r) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button { showClassroom = true } label: { Label("Full-screen comparison", systemImage: "rectangle.expand.vertical") }
                    .disabled(all.isEmpty)
                if let ref = piece.references.first {
                    Button { Task { await tryWithReference(ref) } } label: {
                        Label("Try with the historical recording", systemImage: "waveform.badge.magnifyingglass")
                    }
                    .disabled(analysis.isRunning)
                }
                if let url = try? csvFile(all) {
                    ShareLink(item: url) { Label("Export all curves (CSV)", systemImage: "tablecells") }
                }
                if let src = piece.scoreSource {
                    Text(src)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: actions

    func setup() {
        guard !initialized else { return }
        initialized = true
        visible = Set(own.prefix(1).map(\.id) + references.prefix(1).map(\.id))
        if comparison == nil, let ref = references.first, own.first != nil { comparison = .record(ref.id) }
    }

    func deviationsFor(_ r: PerformanceRecord) -> [Deviation] {
        let target = comparisonRecord ?? references.first(where: { $0.id != r.id })
        guard let t = target else { return [] }
        return Compare.deviations(r.curve, against: t.curve).filter { $0.kind == .rushed || $0.kind == .heldBack }
    }

    func csvFile(_ records: [PerformanceRecord]) throws -> URL {
        let name = (piece.displayTitle + " - Agogik").components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".csv")
        try CurveExport.csv(records.map(\.curve)).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func delete(_ r: PerformanceRecord) {
        if let s = r.shared { Task { _ = await share.unshare(s) } }
        if player.playingID == r.id { player.stop() }
        library.deletePerformance(r)
        if primaryID == r.id { primaryID = nil }
        visible.remove(r.id)
    }

    func requestShare(_ r: PerformanceRecord) {
        if share.consentGiven { Task { await doShare(r) } } else { showConsentFor = r }
    }

    func doShare(_ r: PerformanceRecord) async {
        do {
            var x = r
            x.shared = try await shareLatest(r)
            library.save(x)
            if let k = pieceKey { await share.loadDistribution(k, force: true) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Shares `r` and withdraws earlier shared performances of the same piece from this device, so that each device
    /// counts once per piece in the distribution and one pianist practising often does not outweigh the others.
    func shareLatest(_ r: PerformanceRecord) async throws -> SharedState {
        let s = try await share.share(r, catalogID: piece.catalogID)
        for old in own where old.id != r.id && old.curve.pieceKey == r.curve.pieceKey {
            if let os = old.shared, await share.unshare(os) {
                var x = old
                x.shared = nil
                library.save(x)
            }
        }
        return s
    }

    func unshare(_ r: PerformanceRecord) async {
        guard let s = r.shared else { return }
        if await share.unshare(s) {
            var x = r
            x.shared = nil
            library.save(x)
            if let k = pieceKey { await share.loadDistribution(k, force: true) }
        } else {
            errorMessage = ShareService.ShareError.server.localizedDescription
        }
    }

    /// Runs the full on-device analysis on a bundled historical recording (no piano needed).
    func tryWithReference(_ ref: CatalogReference) async {
        guard let src = Catalog.resource(ref.audioFile, in: "references") else { return }
        let name = UUID().uuidString.lowercased() + ".m4a"
        do {
            try FileManager.default.copyItem(at: src, to: Library.audioDir.appendingPathComponent(name))
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        await analyzeRecording(fileName: name, source: .imported, performer: "\(ref.performer) \(ref.year)", options: AgogikCore.AlignmentOptions())
    }

    func importRecording(_ url: URL, source: CurveSource, performer: String?) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = UUID().uuidString.lowercased() + "." + (url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased())
        do {
            try FileManager.default.copyItem(at: url, to: Library.audioDir.appendingPathComponent(name))
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        await analyzeRecording(fileName: name, source: source, performer: performer, options: AgogikCore.AlignmentOptions())
    }

    func analyzeRecording(fileName: String, source: CurveSource, performer: String?, options: AgogikCore.AlignmentOptions) async {
        do {
            let written = try library.writtenScore(for: piece)
            let url = Library.audioDir.appendingPathComponent(fileName)
            let curve = try await analysis.analyze(score: written, audioURL: url, source: source, performer: performer, options: options)
            let date = Date()
            let label = performer ?? date.formatted(date: .abbreviated, time: .shortened)
            var record = PerformanceRecord(id: curve.id, pieceID: piece.id, createdAt: date, label: label, audioFile: fileName,
                                           curve: curve, shared: nil, student: nil, classCode: nil)
            library.save(record)
            primaryID = record.id
            visible.insert(record.id)
            if comparison == nil, let ref = references.first { comparison = .record(ref.id) }
            if source == .selfPerformance, share.shareByDefault, share.consentGiven, !curve.isLowConfidence, Server.isAvailable {
                if let s = try? await shareLatest(record) {
                    record.shared = s
                    library.save(record)
                }
            }
            if curve.isLowConfidence {
                errorMessage = String(localized: "The recording did not match the score well. Check that the right score is selected and that the recording contains only this piece. The curve was kept but is marked as uncertain.")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct EmptyChartHint: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.xyaxis.line").font(.largeTitle).foregroundStyle(.secondary)
            Text("Record or import a performance to see its tempo and dynamics, beat by beat.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

struct AnalysisOverlay: View {
    var progress: Double
    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView(value: progress)
                    .frame(width: 180)
                Text("Matching the recording with the score…").font(.footnote)
                Text("On this device only").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// Who played an imported recording.
struct ImportSourceSheet: View {
    let url: URL
    var onDone: (CurveSource, String?) -> Void
    @State private var mine = true
    @State private var performer = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(url.lastPathComponent).font(.footnote).foregroundStyle(.secondary)
                    Picker("Who is playing?", selection: $mine) {
                        Text("Own performance").tag(true)
                        Text("Another pianist").tag(false)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if !mine {
                        TextField("Pianist and year (e.g. Horowitz 1965)", text: $performer)
                    }
                } footer: {
                    Text(mine ? "Own performances can be added to the distribution if sharing is turned on." :
                            "Recordings by other pianists are measured on this device only and are never shared.")
                }
            }
            .navigationTitle("Import a recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Measure") {
                        dismiss()
                        onDone(mine ? .selfPerformance : .imported, mine ? nil : (performer.isEmpty ? url.deletingPathExtension().lastPathComponent : performer))
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

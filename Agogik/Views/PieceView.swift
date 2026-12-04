import SwiftUI
import UniformTypeIdentifiers
import AgogikCore

/// One piece: its model recording, the takes, and what a take did differently.
struct PieceView: View {
    let pieceID: String
    @EnvironmentObject var library: Library
    @EnvironmentObject var share: ShareService
    @EnvironmentObject var analysis: AnalysisService
    @StateObject private var player = Player()

    @State private var selectedID: String?
    /// What the selected take is compared with: a take id, or "score" for the take's own timing on the score.
    @State private var targetID: String?
    @State private var segment: Int?
    @State private var recordRole: TakeRole?
    @State private var importMode: ImportMode = .audio
    @State private var showImporter = false
    @State private var pendingImport: URL?
    @State private var noteDraft: NoteDraft?
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var renaming: RenameTarget?
    @State private var renameText = ""
    @State private var lessonURL: URL?
    @State private var showNameForLesson: [String]?
    @State private var showConsentFor: String?
    @State private var shareCardFor: String?
    @State private var computing = false

    static let scoreTarget = "score"

    struct NoteDraft: Identifiable {
        var id = UUID()
        var time: Double
        var onModel: Bool
        var text = ""
    }

    enum RenameTarget: Identifiable {
        case take(String)
        case piece
        var id: String { if case .take(let s) = self { return s }; return "piece" }
    }

    var piece: Piece? { library.piece(pieceID) }
    var takes: [Take] { piece.map { library.takes(for: $0) } ?? [] }
    var references: [Take] { piece.map { library.references(for: $0) } ?? [] }
    var model: Take? { piece.flatMap { library.model(for: $0) } }
    var selected: Take? {
        if let id = selectedID, let t = library.take(id) { return t }
        return takes.first { !$0.isModel } ?? takes.first ?? references.first
    }

    /// The comparison target: chosen, else the model, else the score.
    var target: Take? {
        if targetID == Self.scoreTarget { return nil }
        if let id = targetID, let t = library.take(id) { return t }
        guard let s = selected else { return nil }
        if let m = model, m.id != s.id { return m }
        if s.curve == nil { return takes.first { $0.id != s.id && $0.isModel } }
        return nil
    }

    var report: TimingReport? { selected.flatMap { TakeComparison.report($0, against: target) } }

    var body: some View {
        Group {
            if let piece {
                content(piece)
            } else {
                ContentUnavailableView("This piece was deleted", systemImage: "music.note")
            }
        }
        .onAppear {
            if let f = library.focusTakeID, library.take(f)?.pieceID == pieceID {
                selectedID = f
                library.focusTakeID = nil
            }
        }
        .onChange(of: library.focusTakeID) { _, f in
            if let f, library.take(f)?.pieceID == pieceID {
                selectedID = f
                targetID = nil
                segment = nil
                library.focusTakeID = nil
            }
        }
        .onDisappear { player.stop() }
    }

    @ViewBuilder func content(_ piece: Piece) -> some View {
        List {
            Section { modelCard(piece) } header: { Text("Model") } footer: {
                Text(model == nil ? "Record the teacher's demonstration (or any performance) as the model. Every take of this piece is then lined up with it, without a score." :
                        "Takes of this piece are compared with this recording.")
            }
            if let s = selected {
                Section {
                    analysisCard(piece, take: s)
                } header: {
                    Text(s.isModel ? String(localized: "The model recording") : s.displayName)
                }
                if let r = report, !r.expressions.isEmpty {
                    marksSection(piece, take: s, report: r)
                }
                notesSection(piece, take: s)
            }
            takesSection(piece)
            if let s = selected, let c = s.curve, let d = share.distributions[c.pieceKey], d.n > 0 {
                DistributionSection(distribution: d, curve: c)
            }
        }
        .navigationTitle(piece.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(piece) }
        .task(id: selected?.curve?.pieceKey) {
            if let k = selected?.curve?.pieceKey, Server.isAvailable { await share.loadDistribution(k) }
        }
        .task(id: "\(selected?.id ?? "")-\(target?.id ?? "")") { await prepareComparison(piece) }
        .sheet(item: $recordRole) { role in
            RecordSheet(piece: piece, role: role) { file, chosen, role, performer, options in
                Task { await measure(file: file, piece: chosen, role: role, performer: performer, options: options) }
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: importMode == .score ? [UTType(filenameExtension: "musicxml") ?? .xml, UTType(filenameExtension: "mxl") ?? .data, .xml]
                                                               : [.audio, .movie, .mpeg4Audio, .wav, .mp3, .aiff]) { result in
            guard case .success(let url) = result else { return }
            if importMode == .score {
                do { try library.importScore(from: url, into: piece) } catch { errorMessage = error.localizedDescription }
            } else {
                pendingImport = url
            }
        }
        .sheet(item: Binding(get: { pendingImport.map { ImportRequest(url: $0) } }, set: { pendingImport = $0?.url })) { req in
            ImportSourceSheet(url: req.url) { role, performer in
                pendingImport = nil
                Task { await importRecording(req.url, piece: piece, role: role, performer: performer) }
            }
        }
        .sheet(item: $noteDraft) { d in
            NoteSheet(draft: d) { text in
                guard let s = selected else { return }
                if d.onModel, let m = target { library.addNote(text, at: d.time, to: m) } else { library.addNote(text, at: d.time, to: s) }
            }
        }
        .sheet(item: Binding(get: { showConsentFor.map { IDBox(id: $0) } }, set: { showConsentFor = $0?.id })) { box in
            ConsentSheet {
                share.consentGiven = true
                showConsentFor = nil
                if let t = library.take(box.id) { Task { await doShare(t, piece: piece) } }
            }
        }
        .sheet(item: Binding(get: { shareCardFor.map { IDBox(id: $0) } }, set: { shareCardFor = $0?.id })) { box in
            if let t = library.take(box.id), let r = t.record {
                let other = target?.record ?? references.first(where: { $0.id != t.id })?.record
                ShareCardSheet(piece: piece, primary: r, comparison: other,
                               deviations: other.map { Compare.deviations(r.curve, against: $0.curve).filter { $0.kind == .rushed || $0.kind == .heldBack } } ?? [],
                               metric: .tempo, audioURL: library.audioURL(for: t))
            }
        }
        .sheet(item: Binding(get: { lessonURL.map { URLBox(url: $0) } }, set: { lessonURL = $0?.url })) { box in
            LessonShareSheet(url: box.url)
        }
        .alert("Your name on what you send", isPresented: Binding(get: { showNameForLesson != nil }, set: { if !$0 { showNameForLesson = nil } })) {
            TextField("Name", text: $renameText)
            Button("Send") {
                LessonFile.myName = renameText
                if let ids = showNameForLesson { export(piece, ids: ids) }
                showNameForLesson = nil
            }
            Button("Cancel", role: .cancel) { showNameForLesson = nil }
        } message: {
            Text("Shown to the teacher or student who opens the file.")
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                switch renaming {
                case .take(let id): if let t = library.take(id) { library.rename(t, to: renameText) }
                case .piece: library.renamePiece(piece, to: renameText)
                case nil: break
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Could not complete", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .alert("Agogik", isPresented: Binding(get: { infoMessage != nil }, set: { if !$0 { infoMessage = nil } })) {
            Button("OK", role: .cancel) { infoMessage = nil }
        } message: { Text(infoMessage ?? "") }
        .overlay {
            if analysis.isRunning { AnalysisOverlay(progress: analysis.progress, hasScore: piece.hasScore) }
        }
    }

    struct ImportRequest: Identifiable { var url: URL; var id: String { url.absoluteString } }
    struct NoteItem: Identifiable { var note: LessonNote; var onModel: Bool; var id: String { note.id } }
    enum ImportMode { case audio, score }
    struct IDBox: Identifiable { var id: String }
    struct URLBox: Identifiable { var url: URL; var id: String { url.absoluteString } }

    // MARK: model

    @ViewBuilder func modelCard(_ piece: Piece) -> some View {
        if let m = model {
            HStack(spacing: 12) {
                playButton(m)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.displayName).font(.body.weight(.semibold))
                    HStack(spacing: 6) {
                        Image(systemName: piece.instrument.symbol)
                        Text(piece.instrument.title)
                        if !m.lessonNotes.isEmpty { Text("· \(m.lessonNotes.count) notes") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { selectedID = m.id; targetID = Self.scoreTarget } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                    .opacity(m.curve == nil && m.profile == nil ? 0 : 1)
            }
        } else {
            Button { recordRole = .model } label: {
                Label("Record the model", systemImage: "record.circle")
            }
        }
    }

    func playButton(_ t: Take, from start: Double = 0) -> some View {
        Button {
            if let u = library.audioURL(for: t) { player.toggle(id: t.id, url: u, from: start) }
        } label: {
            Image(systemName: player.playingID == t.id ? "stop.circle.fill" : "play.circle.fill")
                .font(.title2)
        }
        .buttonStyle(.borderless)
        .disabled(library.audioURL(for: t) == nil)
    }

    // MARK: analysis of the selected take

    @ViewBuilder func analysisCard(_ piece: Piece, take s: Take) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                playButton(s)
                Menu {
                    Picker("Compare with", selection: Binding(get: { target?.id ?? Self.scoreTarget }, set: { targetID = $0; segment = nil })) {
                        if s.curve != nil { Text("The score (own timing)").tag(Self.scoreTarget) }
                        ForEach(comparable(to: s)) { t in
                            Text(t.isModel ? String(localized: "\(t.displayName) (model)") : t.displayName).tag(t.id)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(target.map { String(localized: "Compared with \($0.displayName)") } ?? String(localized: "Own timing on the score"))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.footnote)
                }
                Spacer()
            }
            if let r = report {
                ReportSummary(report: r, targetName: target?.displayName)
                TimingLadder(report: r, modelNotes: target?.lessonNotes ?? [], takeNotes: s.lessonNotes,
                             topLabel: target == nil ? String(localized: "Even beats") : (target?.isModel == true ? String(localized: "Model") : target?.displayName ?? ""),
                             bottomLabel: s.isModel ? String(localized: "Model") : String(localized: "This take"),
                             selected: $segment,
                             playhead: (player.playingID != nil && player.playingID == target?.id ? player.time : nil,
                                        player.playingID == s.id ? player.time : nil))
                if piece.instrument == .violin && s.curve != nil && (target == nil || target?.curve != nil) {
                    Text("On the violin, matching with a score is less precise than on the piano (median 21 ms against 8 ms).")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let k = segment, k < r.segments.count {
                    segmentBar(piece, take: s, report: r, segment: r.segments[k])
                } else {
                    Text(r.basis == .score ? "Each block is one beat, as wide as the time it took. Tap a block to listen from there or to add a note." :
                            "Above: the model. Below: this take, each block as wide as the time it took. Where the lines lean, the timing differs. Tap a block to listen from there or to add a note.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else if computing {
                HStack { ProgressView(); Text("Lining up with the model…").font(.footnote).foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else if let p = s.profile {
                ProfileStrip(profile: p, notes: s.lessonNotes, playhead: player.playingID == s.id ? player.time : nil)
                Text(s.isModel ? "The model's sound: level, onsets and pauses. Takes are compared with it." :
                        "Record a model, or import the score, to see where this take held back or moved ahead.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Nothing to show for this recording yet.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    func comparable(to s: Take) -> [Take] {
        (takes + references).filter { $0.id != s.id && ($0.profile != nil || $0.curve != nil || library.audioURL(for: $0) != nil) }
    }

    func segmentBar(_ piece: Piece, take s: Take, report r: TimingReport, segment g: TimingSegment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(g.label.map { String(localized: "m. \($0)") } ?? timeLabel(g.start))
                .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                if let t = target, let rs = g.refStart {
                    Button { if let u = library.audioURL(for: t) { player.play(id: t.id, url: u, from: max(0, rs - 0.3)) } } label: {
                        Label(t.isModel ? String(localized: "Model from here") : t.displayName, systemImage: "play.fill")
                    }
                    .buttonStyle(.bordered)
                }
                Button { if let u = library.audioURL(for: s) { player.play(id: s.id, url: u, from: max(0, g.start - 0.3)) } } label: {
                    Label("This take from here", systemImage: "play.fill")
                }
                .buttonStyle(.bordered)
                .disabled(library.audioURL(for: s) == nil)
            }
            .font(.footnote)
            Button {
                let onModel = target != nil && g.refStart != nil
                noteDraft = NoteDraft(time: onModel ? (g.refStart ?? g.start) : g.start, onModel: onModel)
            } label: { Label("Add a note here", systemImage: "text.bubble") }
                .font(.footnote)
                .buttonStyle(.borderless)
        }
    }

    func place(_ e: ExpressiveMark, _ r: TimingReport) -> String {
        if let l = r.segments.first(where: { $0.index == e.fromSegment })?.label { return String(localized: "m. \(l)") }
        return timeLabel(e.start)
    }

    func marksSection(_ piece: Piece, take s: Take, report r: TimingReport) -> some View {
        let rec = TakeComparison.recurrence(of: r, take: s, target: target, others: takes)
        return Section {
            ForEach(r.expressions) { e in
                Button {
                    segment = r.segments.firstIndex { $0.index == e.fromSegment }
                } label: {
                    MarkRow(mark: e, basis: r.basis, place: place(e, r),
                            recurrence: rec.takes > 0 ? (rec.counts[e.id] ?? 0, rec.takes) : nil)
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("What the timing shows")
        } footer: {
            Text(r.basis == .score ? "Held back: two or more beats take 12% or more extra time. Lengthened: one beat 25% or more. Moving ahead: three or more beats 10% quicker. Pause: the sound stops between notes. All relative to the surrounding beats of the same recording." :
                    rec.takes > 0 ? "Measured against the model, after the overall difference in pace. \"3 of 3 takes\": the same thing happens in every take, which points to an intention rather than an accident." :
                    "Measured against the model, after the overall difference in pace. With several takes, Agogik shows which differences come back every time.")
        }
    }

    @ViewBuilder func notesSection(_ piece: Piece, take s: Take) -> some View {
        let all = ((target?.lessonNotes ?? []).map { NoteItem(note: $0, onModel: true) } +
                   s.lessonNotes.map { NoteItem(note: $0, onModel: false) }).sorted { $0.note.time < $1.note.time }
        if !all.isEmpty {
            Section("Notes") {
                ForEach(all) { item in
                    let n = item.note, onModel = item.onModel
                    HStack(alignment: .firstTextBaseline) {
                        Text(timeLabel(n.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
                        Text(n.text)
                        Spacer()
                        if onModel { Text("Model").font(.caption2).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        let owner = onModel ? target : s
                        if let o = owner, let u = library.audioURL(for: o) { player.play(id: o.id, url: u, from: max(0, n.time - 0.3)) }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            if let o = onModel ? target : s { library.deleteNote(n, from: o) }
                        } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
        }
    }

    // MARK: takes

    func takesSection(_ piece: Piece) -> some View {
        Section {
            if takes.isEmpty && references.isEmpty {
                Text("No recordings yet.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(takes) { t in row(piece, t) }
                .onDelete { idx in idx.map { takes[$0] }.forEach { delete($0) } }
            ForEach(references) { t in row(piece, t) }
        } header: {
            Text("Recordings")
        } footer: {
            if !references.isEmpty {
                Text("Historical recordings released in 1925 or earlier, in the public domain.")
            }
        }
    }

    func row(_ piece: Piece, _ t: Take) -> some View {
        Button {
            selectedID = t.id
            if targetID == t.id { targetID = nil }
            segment = nil
        } label: {
            HStack(spacing: 10) {
                Image(systemName: t.isModel ? "star.fill" : (t.isReference ? "music.note" : "waveform"))
                    .foregroundStyle(t.isModel ? Color.orange : Color.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.displayName).foregroundStyle(.primary)
                    HStack(spacing: 6) {
                        if t.isModel { Text("Model") }
                        if let c = t.curve { Text(c.isLowConfidence ? "Score match uncertain" : "Measured on the score") }
                        if t.shared != nil { Image(systemName: "chart.bar.doc.horizontal") }
                        if !t.lessonNotes.isEmpty { Image(systemName: "text.bubble") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected?.id == t.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
        .contextMenu { menu(piece, t) }
    }

    @ViewBuilder func menu(_ piece: Piece, _ t: Take) -> some View {
        if model?.id != t.id {
            Button { library.setModel(t, for: piece); targetID = nil } label: { Label("Use as the model", systemImage: "star") }
        }
        if !t.isReference {
            Button { renameText = t.label; renaming = .take(t.id) } label: { Label("Rename", systemImage: "pencil") }
        }
        Button { sendLesson(piece, ids: [t.id] + (model.map { $0.id == t.id ? [] : [$0.id] } ?? [])) } label: {
            Label(t.isModel ? "Send the model" : "Send with the model", systemImage: "square.and.arrow.up")
        }
        if t.curve != nil && !t.isReference && Server.isAvailable && (t.student ?? "").isEmpty {
            if t.shared == nil {
                Button { requestShare(t, piece: piece) } label: { Label("Add to the distribution", systemImage: "chart.bar.doc.horizontal") }
            } else {
                Button { Task { await unshare(t) } } label: { Label("Withdraw from the distribution", systemImage: "arrow.uturn.backward") }
            }
        }
        if t.curve != nil {
            Button { shareCardFor = t.id } label: { Label("Image and video", systemImage: "photo") }
        }
        if !t.isReference {
            Button(role: .destructive) { delete(t) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: toolbar

    @ToolbarContentBuilder func toolbar(_ piece: Piece) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { recordRole = .practice } label: { Label("Record a take", systemImage: "record.circle") }
                Button { recordRole = .model } label: { Label("Record the model", systemImage: "star.circle") }
                Button { importMode = .audio; showImporter = true } label: { Label("Import a recording", systemImage: "square.and.arrow.down") }
                Divider()
                if let m = model {
                    Button { sendLesson(piece, ids: [m.id]) } label: { Label("Send the model and notes", systemImage: "paperplane") }
                }
                if !piece.isBundled && !piece.hasScore {
                    Button { importMode = .score; showImporter = true } label: { Label("Add a score (MusicXML)", systemImage: "doc.badge.plus") }
                }
                if takes.contains(where: { $0.curve != nil }) {
                    Button {
                        do { _ = try csvFile(piece) } catch { errorMessage = error.localizedDescription }
                    } label: { Label("Export CSV", systemImage: "tablecells") }
                }
                if !piece.isBundled {
                    Button { renameText = piece.title; renaming = .piece } label: { Label("Rename the piece", systemImage: "pencil") }
                }
            } label: {
                Image(systemName: "plus.circle")
            }
        }
        ToolbarItem(placement: .bottomBar) {
            Button { recordRole = model == nil ? .model : .practice } label: {
                Label(model == nil ? "Record the model" : "Record a take", systemImage: "record.circle")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
    }

    // MARK: actions

    func prepareComparison(_ piece: Piece) async {
        guard let s = selected, let t = target, TakeComparison.report(s, against: t) == nil, TakeComparison.needsMap(s, t) else { return }
        guard library.audioURL(for: s) != nil, library.audioURL(for: t) != nil else { return }
        computing = true
        defer { computing = false }
        do {
            _ = try await TakeComparison.ensureProfile(s, library: library, analysis: analysis)
            _ = try await TakeComparison.ensureProfile(t, library: library, analysis: analysis)
            let fresh = library.take(s.id) ?? s
            let freshTarget = library.take(t.id) ?? t
            _ = try await TakeComparison.map(fresh, to: freshTarget, piece: piece, library: library, analysis: analysis)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func measure(file: String, piece chosen: Piece, role: TakeRole, performer: String?, options: AgogikCore.AlignmentOptions) async {
        do {
            let (t, warning) = try await TakeComparison.newTake(file: file, piece: chosen, role: role, performer: performer, options: options,
                                                            library: library, analysis: analysis)
            if chosen.id == pieceID {
                selectedID = t.id
                targetID = nil
                segment = nil
                library.focusTakeID = nil
            }
            if let w = warning { infoMessage = w }
            autoShare(t, piece: chosen)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importRecording(_ url: URL, piece: Piece, role: TakeRole, performer: String?) async {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = UUID().uuidString.lowercased() + "." + (url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased())
        do {
            try FileManager.default.copyItem(at: url, to: Library.audioDir.appendingPathComponent(name))
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        await measure(file: name, piece: piece, role: role, performer: performer, options: AgogikCore.AlignmentOptions())
    }

    func delete(_ t: Take) {
        if let s = t.shared { Task { _ = await share.unshare(s) } }
        if player.playingID == t.id { player.stop() }
        library.deleteTake(t)
        if selectedID == t.id { selectedID = nil }
        if targetID == t.id { targetID = nil }
    }

    func sendLesson(_ piece: Piece, ids: [String]) {
        if LessonFile.myName.isEmpty {
            renameText = ""
            showNameForLesson = ids
        } else {
            export(piece, ids: ids)
        }
    }

    func export(_ piece: Piece, ids: [String]) {
        let list = ids.compactMap { library.take($0) }
        do { lessonURL = try LessonFile.write(piece: piece, takes: list, library: library) } catch { errorMessage = error.localizedDescription }
    }

    func csvFile(_ piece: Piece) throws -> URL {
        let name = (piece.displayTitle + " - Agogik").components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".csv")
        try CurveExport.csv((takes + references).compactMap(\.curve)).write(to: url, atomically: true, encoding: .utf8)
        lessonURL = url
        return url
    }

    // MARK: distribution (score pieces)

    func autoShare(_ t: Take, piece: Piece) {
        guard t.curve.map({ !$0.isLowConfidence }) == true, (t.student ?? "").isEmpty, !t.isReference,
              share.shareByDefault, share.consentGiven, Server.isAvailable else { return }
        Task { await doShare(t, piece: piece) }
    }

    func requestShare(_ t: Take, piece: Piece) {
        if share.consentGiven { Task { await doShare(t, piece: piece) } } else { showConsentFor = t.id }
    }

    /// Shares `t` and withdraws earlier shared takes of the same score from this device, so that each device
    /// counts once per piece in the distribution.
    func doShare(_ t: Take, piece: Piece) async {
        guard let r = t.record else { return }
        do {
            let s = try await share.share(r, catalogID: piece.catalogID)
            var x = library.take(t.id) ?? t
            x.shared = s
            library.save(x)
            for old in takes where old.id != t.id && old.curve?.pieceKey == r.curve.pieceKey {
                if let os = old.shared, await share.unshare(os) {
                    var y = old
                    y.shared = nil
                    library.save(y)
                }
            }
            await share.loadDistribution(r.curve.pieceKey, force: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func unshare(_ t: Take) async {
        guard let s = t.shared else { return }
        if await share.unshare(s) {
            var x = t
            x.shared = nil
            library.save(x)
            if let k = t.curve?.pieceKey { await share.loadDistribution(k, force: true) }
        } else {
            errorMessage = ShareService.ShareError.server.localizedDescription
        }
    }
}

/// A teacher's note at one moment.
struct NoteSheet: View {
    let draft: PieceView.NoteDraft
    var onSave: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Breathe before the top note", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text(timeLabel(draft.time))
                } footer: {
                    Text(draft.onModel ? "Kept on the model recording: every take compared with it shows the note here." :
                            "Kept on this recording.")
                }
            }
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { onSave(t) }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// The share sheet for a lesson file.
struct LessonShareSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "doc.richtext").font(.system(size: 44)).foregroundStyle(Color.accentColor)
                Text(url.lastPathComponent).font(.headline).multilineTextAlignment(.center)
                Text(url.pathExtension == "csv" ? "Tempo and dynamics per beat, for a spreadsheet or for research." :
                        "Send it with AirDrop, Messages, LINE or Mail. Opening it in Agogik adds the recordings and the notes. Nothing goes through a server.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ShareLink(item: url) {
                    Label("Send", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(24)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium])
    }
}

struct AnalysisOverlay: View {
    var progress: Double
    var hasScore: Bool = true
    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView(value: progress)
                    .frame(width: 180)
                Text(hasScore ? "Matching the recording with the score…" : "Listening to the recording…").font(.footnote)
                Text("On this device only").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// Who played an imported recording, and what it is for.
struct ImportSourceSheet: View {
    let url: URL
    var onDone: (TakeRole, String?) -> Void
    @State private var role: TakeRole = .practice
    @State private var performer = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(url.lastPathComponent).font(.footnote).foregroundStyle(.secondary)
                    Picker("Use", selection: $role) {
                        Text("Take").tag(TakeRole.practice)
                        Text("Model").tag(TakeRole.model)
                    }
                    .pickerStyle(.segmented)
                    TextField("Who is playing (optional)", text: $performer)
                } footer: {
                    Text("The recording is measured on this device and is not sent anywhere.")
                }
            }
            .navigationTitle("Import a recording")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Measure") {
                        dismiss()
                        let p = performer.trimmingCharacters(in: .whitespacesAndNewlines)
                        onDone(role, p.isEmpty ? nil : p)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

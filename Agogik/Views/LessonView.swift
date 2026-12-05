import SwiftUI
import AgogikCore

/// A lesson on the music stand: record the model, let the student play, and see right away where the timing differs.
/// Three taps from the student's page to the result: Start a lesson, Student plays, Stop.
struct LessonView: View {
    let studentID: String
    let initialPieceID: String?
    @EnvironmentObject var library: Library
    @EnvironmentObject var analysis: AnalysisService
    @Environment(\.dismiss) private var dismiss
    @StateObject private var recorder = Recorder()
    @StateObject private var player = Player()
    @State private var pieceID: String?
    @State private var recordingRole: TakeRole?
    @State private var latestID: String?
    @State private var segment: Int?
    @State private var measuring = false
    @State private var choosingPiece = false
    @State private var noteDraft: PieceView.NoteDraft?
    @State private var lessonURL: URL?
    @State private var askName = false
    @State private var nameText = ""
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var startedAt = Date()

    var student: Student? { library.student(studentID) }
    var piece: Piece? { pieceID.flatMap { library.piece($0) } }
    var model: Take? { piece.flatMap { library.model(for: $0) } }
    var latest: Take? { latestID.flatMap { library.take($0) } }

    /// The student's takes of this piece recorded in this lesson.
    var lessonTakes: [Take] {
        guard let s = student, let p = piece else { return [] }
        return library.takes(of: s).filter { $0.pieceID == p.id && $0.createdAt >= startedAt && !$0.isModel }
    }

    var report: TimingReport? {
        guard let t = latest, let m = model, m.id != t.id else { return nil }
        return TakeComparison.report(t, against: m)
    }

    var body: some View {
        NavigationStack {
            alerts(screen)
                .navigationTitle(student?.displayName ?? "")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .onAppear(perform: begin)
        .onDisappear(perform: end)
        .sheet(isPresented: $choosingPiece) {
            LessonPiecePicker(studentID: studentID) { p in
                if let p {
                    pieceID = p.id
                    if let s = student { library.setLastPiece(p, for: s) }
                } else if pieceID == nil {
                    dismiss()
                }
            }
        }
        .sheet(item: $noteDraft) { (d: PieceView.NoteDraft) in
            NoteSheet(draft: d) { text in saveNote(text, draft: d) }
        }
        .sheet(item: lessonBinding) { (box: PieceView.URLBox) in
            LessonShareSheet(url: box.url)
        }
    }

    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("End the lesson") { dismiss() }
                .disabled(recorder.isRecording)
        }
        ToolbarItem(placement: .primaryAction) {
            Button { send() } label: { Label("Send to the student", systemImage: "paperplane") }
                .labelStyle(.titleAndIcon)
                .disabled(model == nil || recorder.isRecording)
        }
    }

    var screen: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pieceHeader
                    result
                }
                .padding(20)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Divider()
            controls
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: 980)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
    }

    // MARK: header and result

    @ViewBuilder var pieceHeader: some View {
        if let p = piece {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: p.instrument.symbol).foregroundStyle(.secondary)
                Text(p.displayTitle).font(.title2.weight(.semibold)).lineLimit(2)
                Spacer()
                Button("Change the piece") { choosingPiece = true }
                    .font(.footnote)
                    .disabled(recorder.isRecording)
            }
        }
    }

    @ViewBuilder var result: some View {
        if measuring {
            HStack(spacing: 12) {
                ProgressView()
                Text("Listening to the recording…").font(.title3).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        } else if let t = latest, let m = model, let r = report {
            comparison(r, take: t, model: m)
        } else if let m = model {
            modelInfo(m)
        } else if piece != nil {
            Text("Record the teacher's demonstration (or any performance) as the model. Every take of this piece is then lined up with it, without a score.")
                .font(.title3).foregroundStyle(.secondary)
        }
    }

    func modelInfo(_ m: Take) -> some View {
        HStack(spacing: 14) {
            playButton(m)
            VStack(alignment: .leading, spacing: 3) {
                Text("Model").font(.title3.weight(.semibold))
                HStack(spacing: 6) {
                    Text(m.createdAt.formatted(date: .abbreviated, time: .shortened))
                    if !m.lessonNotes.isEmpty { Text("· \(m.lessonNotes.count) notes") }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                Text("Takes of this piece are compared with this recording.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    func comparison(_ r: TimingReport, take t: Take, model m: Take) -> some View {
        let rec = TakeComparison.recurrence(of: r, take: t, target: m, others: lessonOthers(t))
        return VStack(alignment: .leading, spacing: 16) {
            headline(r, rec: rec)
            ReportSummary(report: r, targetName: nil)
            TimingLadder(report: r, modelNotes: m.lessonNotes, takeNotes: t.lessonNotes,
                         topLabel: String(localized: "Model"), bottomLabel: String(localized: "This performance"),
                         selected: $segment, playhead: (player.playingID == m.id ? player.time : nil,
                                                        player.playingID == t.id ? player.time : nil))
            if let k = segment, k < r.segments.count {
                listenBar(r.segments[k], take: t, model: m)
            }
            marks(r, rec: rec)
        }
    }

    /// The biggest difference, in large type, readable from the piano bench.
    @ViewBuilder func headline(_ r: TimingReport, rec: (counts: [String: Int], takes: Int)) -> some View {
        if let e = biggest(r) {
            Button { select(e, r) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label { MarkStyle.text(e.kind, MarkStyle.title(e)) } icon: { Image(systemName: MarkStyle.symbol(e.kind)) }
                            .foregroundStyle(MarkStyle.color(e.kind))
                        Text(place(e, r)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.largeTitle.weight(.semibold))
                    Text(MarkStyle.detail(e, basis: r.basis)).font(.title2)
                    if rec.takes > 0 {
                        let n = rec.counts[e.id] ?? 0
                        Text("\(n + 1) of \(rec.takes + 1) takes").font(.title3)
                            .foregroundStyle(n == rec.takes ? Color.green : Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        } else {
            Text("No large difference from the model").font(.largeTitle.weight(.semibold))
        }
    }

    func marks(_ r: TimingReport, rec: (counts: [String: Int], takes: Int)) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(r.expressions) { (e: ExpressiveMark) in
                Button { select(e, r) } label: {
                    MarkRow(mark: e, basis: r.basis, place: place(e, r),
                            recurrence: rec.takes > 0 ? (count: rec.counts[e.id] ?? 0, of: rec.takes) : nil)
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }

    func listenBar(_ g: TimingSegment, take t: Take, model m: Take) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Listen from here").font(.headline)
            HStack(spacing: 12) {
                if let rs = g.refStart {
                    Button { play(m, from: rs) } label: { Label("Model", systemImage: "play.fill").frame(minWidth: 120) }
                        .buttonStyle(.bordered)
                }
                Button { play(t, from: g.start) } label: { Label("This performance", systemImage: "play.fill").frame(minWidth: 120) }
                    .buttonStyle(.bordered)
                Spacer()
                Button {
                    noteDraft = PieceView.NoteDraft(time: g.refStart ?? g.start, onModel: g.refStart != nil)
                } label: { Label("Add a note", systemImage: "text.bubble") }
                    .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
    }

    // MARK: controls

    @ViewBuilder var controls: some View {
        if recorder.isRecording {
            HStack(spacing: 20) {
                Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 40, weight: .light, design: .rounded).monospacedDigit())
                LevelMeter(level: recorder.level).frame(height: 8)
                Button { stopRecording() } label: {
                    Label("Stop", systemImage: "stop.fill").font(.title2.weight(.semibold)).frame(minWidth: 160, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        } else {
            HStack(spacing: 14) {
                Button { startRecording(.model) } label: {
                    Label("Record a model", systemImage: "star.circle").font(.title3).frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.bordered)
                Button { startRecording(.practice) } label: {
                    Label(latest == nil ? LocalizedStringKey("Student plays") : LocalizedStringKey("Play again"), systemImage: "record.circle")
                        .font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(model == nil)
            }
            .disabled(piece == nil || measuring)
        }
    }

    // MARK: actions

    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        if pieceID == nil {
            pieceID = initialPieceID.flatMap { library.piece($0)?.id }
            if pieceID == nil { choosingPiece = true }
        }
    }

    func end() {
        UIApplication.shared.isIdleTimerDisabled = false
        player.stop()
        if recorder.isRecording { recorder.discard() }
    }

    func startRecording(_ role: TakeRole) {
        player.stop()
        segment = nil
        Task {
            guard await recorder.requestPermission() else { return }
            do {
                try recorder.start()
                recordingRole = role
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func stopRecording() {
        guard let role = recordingRole, let file = recorder.stop() else { return }
        recordingRole = nil
        guard let p = piece, let s = student else { return }
        Task { await measure(file: file, role: role, piece: p, student: s) }
    }

    func measure(file: String, role: TakeRole, piece p: Piece, student s: Student) async {
        measuring = true
        defer { measuring = false }
        do {
            let (t, warning) = try await TakeComparison.newTake(file: file, piece: p, role: role,
                                                            performer: role == .practice ? s.name : nil,
                                                            options: AgogikCore.AlignmentOptions(), library: library, analysis: analysis)
            library.focusTakeID = nil
            if role == .model {
                library.setModel(library.take(t.id) ?? t, for: p)
                latestID = nil
            } else {
                var x = library.take(t.id) ?? t
                x.studentID = s.id
                library.save(x)
                latestID = x.id
            }
            library.setLastPiece(p, for: s)
            if let w = warning { infoMessage = w }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func play(_ t: Take, from start: Double) {
        if let u = library.audioURL(for: t) { player.play(id: t.id, url: u, from: max(0, start - 0.3)) }
    }

    func playButton(_ t: Take) -> some View {
        Button {
            if let u = library.audioURL(for: t) { player.toggle(id: t.id, url: u) }
        } label: {
            Image(systemName: player.playingID == t.id ? "stop.circle.fill" : "play.circle.fill").font(.system(size: 44))
        }
        .buttonStyle(.borderless)
        .disabled(library.audioURL(for: t) == nil)
    }

    func saveNote(_ text: String, draft d: PieceView.NoteDraft) {
        if d.onModel, let m = model {
            library.addNote(text, at: d.time, to: m)
        } else if let t = latest {
            library.addNote(text, at: d.time, to: t)
        }
    }

    func send() {
        if LessonFile.myName.isEmpty {
            nameText = ""
            askName = true
        } else {
            export()
        }
    }

    func export() {
        guard let p = piece, let m = model else { return }
        do {
            lessonURL = try LessonFile.write(piece: p, takes: [m] + lessonTakes, library: library)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: helpers

    func lessonOthers(_ t: Take) -> [Take] {
        guard let s = student, let p = piece else { return [] }
        return library.takes(of: s).filter { $0.pieceID == p.id && $0.id != t.id }
    }

    func biggest(_ r: TimingReport) -> ExpressiveMark? {
        r.expressions.max { weight($0) < weight($1) }
    }

    func weight(_ e: ExpressiveMark) -> Double {
        switch e.kind {
        case .pause: return abs(e.amount - (e.refAmount ?? 0)) * 0.6
        default: return abs(e.amount) * Double(max(1, e.toSegment - e.fromSegment + 1)).squareRoot()
        }
    }

    func select(_ e: ExpressiveMark, _ r: TimingReport) {
        segment = r.segments.firstIndex { $0.index == e.fromSegment }
    }

    func place(_ e: ExpressiveMark, _ r: TimingReport) -> String {
        if let l = r.segments.first(where: { $0.index == e.fromSegment })?.label { return String(localized: "m. \(l)") }
        return timeLabel(e.start)
    }

    var lessonBinding: Binding<PieceView.URLBox?> {
        Binding<PieceView.URLBox?>(get: { lessonURL.map { PieceView.URLBox(url: $0) } }, set: { lessonURL = $0?.url })
    }

    func alerts<V: View>(_ v: V) -> some View {
        v
            .alert("Your name on what you send", isPresented: $askName) {
                TextField("Name", text: $nameText)
                Button("Send") { LessonFile.myName = nameText; export() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Shown to the teacher or student who opens the file.")
            }
            .alert("Microphone access is off", isPresented: $recorder.permissionDenied) {
                Button("Open Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow microphone access in Settings to record.")
            }
            .alert("Could not complete", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .alert("Agogik", isPresented: Binding(get: { infoMessage != nil }, set: { if !$0 { infoMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(infoMessage ?? "") }
    }
}

/// The piece of a lesson: the student's pieces, the others, or a new one (no score needed).
struct LessonPiecePicker: View {
    let studentID: String
    var onDone: (Piece?) -> Void
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var instrument: Instrument = .piano

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Title (e.g. Bach Partita No. 2, Chaconne)", text: $newTitle)
                    Picker("Instrument", selection: $instrument) {
                        ForEach(Instrument.allCases) { i in Text(i.title).tag(i) }
                    }
                    .pickerStyle(.segmented)
                    Button("Create") {
                        let p = library.createPiece(title: newTitle, instrument: instrument)
                        finish(p)
                    }
                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("New piece")
                } footer: {
                    Text("No score needed: takes of a new piece are compared with its model recording.")
                }
                let own = library.student(studentID).map { library.pieces(of: $0) } ?? []
                if !own.isEmpty {
                    Section("Pieces of this student") {
                        ForEach(own) { p in row(p) }
                    }
                }
                let others = (library.recentPieces + library.pieces.filter { $0.isBundled && !library.recentPieces.contains($0) })
                    .filter { p in !own.contains(p) }
                Section("Pieces") {
                    ForEach(others) { p in row(p) }
                }
            }
            .navigationTitle("Piece")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss(); onDone(nil) } } }
        }
        .interactiveDismissDisabled()
    }

    func row(_ p: Piece) -> some View {
        Button { finish(p) } label: {
            HStack(spacing: 10) {
                Image(systemName: p.instrument.symbol).foregroundStyle(.secondary).frame(width: 22)
                Text(p.displayTitle).foregroundStyle(.primary)
                Spacer()
                if library.model(for: p) != nil { Image(systemName: "star.fill").foregroundStyle(.orange) }
            }
        }
    }

    func finish(_ p: Piece) {
        dismiss()
        onDone(p)
    }
}

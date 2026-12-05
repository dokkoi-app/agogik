import SwiftUI
import UniformTypeIdentifiers
import AgogikCore

/// Home: record right away, then the pieces.
struct HomeView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var analysis: AnalysisService
    @EnvironmentObject var share: ShareService
    @Binding var path: [String]
    @State private var showRecorder = false
    @State private var showNewPiece = false
    @State private var showImporter = false
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    var bundled: [Piece] { library.pieces.filter { $0.isBundled && !library.recentPieces.contains($0) } }

    var body: some View {
        NavigationStack(path: $path) {
            messages(sheets(list))
        }
    }

    var errorBinding: Binding<Bool> {
        Binding<Bool>(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
    var infoBinding: Binding<Bool> {
        Binding<Bool>(get: { infoMessage != nil }, set: { if !$0 { infoMessage = nil } })
    }
    var scoreTypes: [UTType] { [UTType(filenameExtension: "musicxml") ?? .xml, UTType(filenameExtension: "mxl") ?? .data, .xml] }

    var list: some View {
            List {
                Section {
                    Button { showRecorder = true } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                Circle().fill(Color.red).frame(width: 44, height: 44)
                                Image(systemName: "mic.fill").foregroundStyle(.white)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Record").font(.headline).foregroundStyle(.primary)
                                Text("Choose the piece after playing").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                if !library.recentPieces.isEmpty {
                    Section("Pieces") {
                        ForEach(library.recentPieces) { p in link(p) }
                            .onDelete { idx in
                                let list = library.recentPieces
                                idx.map { list[$0] }.filter { !$0.isBundled }.forEach { library.deletePiece($0) }
                            }
                    }
                }
                Section {
                    ForEach(bundled) { p in link(p) }
                } header: {
                    Text("Scores included")
                } footer: {
                    Text("Public-domain piano scores. With a score, each take is also measured beat by beat on its own.")
                }
            }
            .navigationTitle("Agogik")
            .navigationDestination(for: String.self) { (id: String) in PieceView(pieceID: id) }
            .toolbar { addItem }
    }

    var addItem: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { showNewPiece = true } label: { Label("New piece", systemImage: "music.note.list") }
                Button { showImporter = true } label: { Label("Import a MusicXML score", systemImage: "doc.badge.plus") }
            } label: { Image(systemName: "plus") }
        }
    }

    func sheets<V: View>(_ v: V) -> some View {
        v
            .sheet(isPresented: $showRecorder) {
                RecordSheet(piece: nil) { file, piece, role, performer, options in
                    path = [piece.id]
                    Task { await measure(file: file, piece: piece, role: role, performer: performer, options: options) }
                }
            }
            .sheet(isPresented: $showNewPiece) {
                NewPieceSheet { title, instrument in
                    let p = library.createPiece(title: title, instrument: instrument)
                    path = [p.id]
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: scoreTypes) { result in
                importScore(result)
            }
    }

    func messages<V: View>(_ v: V) -> some View {
        v
            .alert("Could not open the score", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .alert("Agogik", isPresented: infoBinding) {
                Button("OK", role: .cancel) {}
            } message: { Text(infoMessage ?? "") }
            .overlay { overlay }
    }

    @ViewBuilder var overlay: some View {
        if analysis.isRunning { AnalysisOverlay(progress: analysis.progress, hasScore: false) }
    }

    func importScore(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        do {
            let p = try library.importScore(from: url)
            path = [p.id]
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func measure(file: String, piece: Piece, role: TakeRole, performer: String?, options: AgogikCore.AlignmentOptions) async {
        do {
            let (_, warning) = try await TakeComparison.newTake(file: file, piece: piece, role: role, performer: performer, options: options,
                                                            library: library, analysis: analysis)
            if let w = warning { infoMessage = w }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func link(_ p: Piece) -> some View {
        NavigationLink(value: p.id) {
            HStack(spacing: 12) {
                Image(systemName: p.instrument.symbol).foregroundStyle(.secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.displayTitle)
                    HStack(spacing: 6) {
                        if !p.composer.isEmpty { Text(p.composer) }
                        let n = library.takes(for: p).count
                        if n > 0 {
                            if !p.composer.isEmpty { Text("·") }
                            Text("\(n) recordings")
                        }
                        if library.model(for: p) != nil {
                            Text("·")
                            Image(systemName: "star.fill").foregroundStyle(.orange)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

/// A piece without a score: its takes are measured against a model recording.
struct NewPieceSheet: View {
    var onCreate: (String, Instrument) -> Void
    @State private var title = ""
    @State private var instrument: Instrument = .piano
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    Picker("Instrument", selection: $instrument) {
                        ForEach(Instrument.allCases) { i in Text(i.title).tag(i) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("No score needed. Record the model first, then the takes; a MusicXML score can be added later.")
                }
            }
            .navigationTitle("New piece")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        onCreate(title, instrument)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct SettingsView: View {
    @EnvironmentObject var share: ShareService
    @EnvironmentObject var library: Library
    @EnvironmentObject var plan: TeacherPlan
    @State private var showPlan = false
    @State private var showConsent = false
    @State private var withdrawing = false
    @State private var withdrawnCount: Int?
    @AppStorage(LessonFile.myNameKey) private var myName = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $myName)
                } header: {
                    Text("Lessons")
                } footer: {
                    Text("Shown on the recordings and notes you send to a teacher or a student. Lesson files go directly from device to device (AirDrop, Messages, Mail), never through a server.")
                }
                Section {
                    if plan.isActive {
                        Label("The Teacher plan is active.", systemImage: "checkmark.seal")
                        Link(destination: URL(string: "https://apps.apple.com/account/subscriptions")!) {
                            Label("Manage subscription", systemImage: "creditcard")
                        }
                    } else {
                        Button { showPlan = true } label: { Label("Start the Teacher plan", systemImage: "person.2") }
                    }
                    Button("Restore purchases") { Task { await plan.restore() } }
                } header: {
                    Text("Teacher plan")
                } footer: {
                    Text("Records for up to 2 students are free. The Teacher plan removes the limit.")
                }
                Section {
                    Toggle("Share new performances", isOn: Binding(get: { share.shareByDefault }, set: { v in
                        if v && !share.consentGiven { showConsent = true } else { share.shareByDefault = v }
                    }))
                    .disabled(!Server.isAvailable)
                    Toggle("Also include in the open dataset", isOn: Binding(get: { share.contributeToDataset }, set: { v in
                        share.contributeToDataset = v
                        Task { await applyDataset(v) }
                    }))
                    .disabled(!Server.isAvailable)
                    Button(role: .destructive) {
                        Task { await withdrawAll() }
                    } label: {
                        if withdrawing { ProgressView() } else { Text("Withdraw all shared curves") }
                    }
                    .disabled(library.takes.allSatisfy { $0.shared == nil })
                } header: {
                    Text("Sharing")
                } footer: {
                    if let n = withdrawnCount {
                        Text("\(n) curves withdrawn.")
                    } else {
                        Text("Both off unless you turn them on. Only the tempo and dynamics curves and the piece title are sent, never the recording, and only the latest shared performance of each piece counts. The open dataset (CC BY 4.0) is published for research; copies of a published release made by others cannot be recalled.")
                    }
                }
                Section("Research") {
                    Link(destination: Links.accuracy) { Label("Method and accuracy", systemImage: "scope") }
                    Link(destination: Links.dataFormat) { Label("Data format", systemImage: "tablecells") }
                    if let d = Links.dataset { Link(destination: d) { Label("Open dataset", systemImage: "square.stack.3d.up") } }
                    if let p = Links.publicPage { Link(destination: p) { Label("Performances per piece", systemImage: "chart.line.uptrend.xyaxis") } }
                }
                Section {
                    Link(destination: Links.institutions) { Label("For schools and music studios", systemImage: "building.columns") }
                } footer: {
                    Text("Lesson use, course material and research data. Contact details are on the page.")
                }
                Section("About") {
                    Link(destination: Links.privacy) { Label("Privacy policy", systemImage: "hand.raised") }
                    Link(destination: Links.support) { Label("Help and contact", systemImage: "questionmark.circle") }
                    NavigationLink { CreditsView() } label: { Label("Scores and recordings", systemImage: "music.note.list") }
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                    LabeledContent("Engine", value: agogikEngineVersion)
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showPlan) { PlanSheet() }
            .sheet(isPresented: $showConsent) {
                ConsentSheet {
                    share.consentGiven = true
                    share.shareByDefault = true
                    showConsent = false
                }
            }
        }
    }

    /// Applies the open-dataset choice to curves that are already shared.
    func applyDataset(_ on: Bool) async {
        for r in library.takes where r.shared != nil {
            if let s = r.shared, s.inDataset != on, await share.setDataset(s, on) {
                var x = r
                x.shared?.inDataset = on
                library.save(x)
            }
        }
    }

    func withdrawAll() async {
        withdrawing = true
        var n = 0
        for r in library.takes where r.shared != nil {
            if let s = r.shared, await share.unshare(s) {
                var x = r
                x.shared = nil
                library.save(x)
                n += 1
            }
        }
        share.shareByDefault = false
        withdrawing = false
        withdrawnCount = n
    }
}

struct CreditsView: View {
    @EnvironmentObject var library: Library

    var body: some View {
        List {
            ForEach(library.catalog.pieces) { p in
                Section(p.title) {
                    LabeledContent("Score", value: p.scoreSource)
                    ForEach(p.references) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.performer), \(r.label)")
                            Text(r.source).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Text("Compositions and recordings included in the app are in the public domain. Score encodings are public domain or CC0. Historical transfers: Internet Archive, Great 78 Project.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link(destination: Links.rights) { Label("Rights of each score and recording", systemImage: "doc.text.magnifyingglass") }
            }
        }
        .navigationTitle("Scores and recordings")
    }
}

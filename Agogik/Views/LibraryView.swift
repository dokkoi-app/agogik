import SwiftUI
import UniformTypeIdentifiers
import AgogikCore

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @State private var showImporter = false
    @State private var errorMessage: String?
    @State private var path: [Piece] = []

    var bundled: [Piece] { library.pieces.filter(\.isBundled) }
    var imported: [Piece] { library.pieces.filter { !$0.isBundled } }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(bundled) { p in link(p) }
                } header: {
                    Text("Pieces")
                } footer: {
                    Text("Public-domain scores. Pieces with a historical recording can be compared with it right away.")
                }
                Section {
                    ForEach(imported) { p in link(p) }
                        .onDelete { idx in idx.map { imported[$0] }.forEach(library.deletePiece) }
                    Button { showImporter = true } label: { Label("Import a MusicXML score", systemImage: "doc.badge.plus") }
                } header: {
                    Text("Your scores")
                } footer: {
                    Text("Export MusicXML (.musicxml or .mxl) from MuseScore, Finale, Sibelius or Dorico. The score gives Agogik every beat's position, so it does not have to guess the beat from the sound.")
                }
            }
            .navigationTitle("Agogik")
            .navigationDestination(for: Piece.self) { p in PieceView(piece: p) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.xml, .data]) { result in
                guard case .success(let url) = result else { return }
                do {
                    let p = try library.importScore(from: url)
                    path.append(p)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .alert("Could not open the score", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    func link(_ p: Piece) -> some View {
        NavigationLink(value: p) {
            VStack(alignment: .leading, spacing: 3) {
                Text(p.displayTitle)
                HStack(spacing: 6) {
                    Text(p.composer)
                    if !p.references.isEmpty {
                        Text("·")
                        Text(p.references.map { "\($0.performer) \($0.year)" }.joined(separator: ", "))
                    }
                    let n = library.performances(for: p).count
                    if n > 0 {
                        Text("·")
                        Text("\(n) recorded")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var share: ShareService
    @EnvironmentObject var library: Library
    @State private var showConsent = false
    @State private var withdrawing = false
    @State private var withdrawnCount: Int?

    var body: some View {
        NavigationStack {
            Form {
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
                    .disabled(library.performances.allSatisfy { $0.shared == nil })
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
                    Link(destination: Links.institutions) { Label("For conservatories and music schools", systemImage: "building.columns") }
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
        for r in library.performances where r.shared != nil {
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
        for r in library.performances where r.shared != nil {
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

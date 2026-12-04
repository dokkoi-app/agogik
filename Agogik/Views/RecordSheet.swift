import SwiftUI
import AgogikCore

/// Records first; what the recording is (which piece, model or take, who played) is chosen after it stops.
struct RecordSheet: View {
    /// The piece the sheet was opened from; nil from the home screen.
    let piece: Piece?
    var role: TakeRole = .practice
    var onFinish: (String, Piece, TakeRole, String?, AgogikCore.AlignmentOptions) -> Void
    @EnvironmentObject var library: Library
    @StateObject private var recorder = Recorder()
    @Environment(\.dismiss) private var dismiss
    @State private var wholePiece = true
    @State private var fromMeasure = 1
    @State private var toMeasure = 1
    @State private var measures: [ScoreMeasure] = []
    @State private var beats: [ScoreBeat] = []
    @State private var errorMessage: String?
    @State private var file: String?
    @State private var chosenID: String = ""
    @State private var newTitle = ""
    @State private var newInstrument: Instrument = .piano
    @State private var chosenRole: TakeRole = .practice
    @State private var performer = ""

    static let newPiece = "new"

    var chosen: Piece? { chosenID == Self.newPiece ? nil : library.piece(chosenID) }

    var title: String {
        if file != nil { return String(localized: "Save the recording") }
        return piece?.displayTitle ?? String(localized: "Record")
    }

    var errorBinding: Binding<Bool> {
        Binding<Bool>(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    var cannotSave: Bool { chosenID == Self.newPiece && newTitle.trimmingCharacters(in: .whitespaces).isEmpty }

    func cancel() {
        if let f = file { try? FileManager.default.removeItem(at: Library.audioDir.appendingPathComponent(f)) }
        recorder.discard()
        dismiss()
    }

    @ViewBuilder var form: some View {
        Form {
            if file == nil {
                recordingSections
            } else {
                saveSections
            }
        }
    }

    var body: some View {
        NavigationStack {
            alerts(form
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { cancel() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if file != nil {
                            Button("Measure") { save() }.disabled(cannotSave)
                        }
                    }
                })
            .onAppear(perform: setup)
            .onChange(of: fromMeasure) { _, v in if toMeasure < v { toMeasure = v } }
            .interactiveDismissDisabled(recorder.isRecording || file != nil)
        }
    }

    func alerts<V: View>(_ v: V) -> some View {
        v
            .alert("Microphone access is off", isPresented: $recorder.permissionDenied) {
                Button("Open Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow microphone access in Settings to record.")
            }
            .alert("Could not record", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
    }

    @ViewBuilder var recordingSections: some View {
        if piece?.hasScore == true, !measures.isEmpty {
            Section {
                Toggle("Whole piece", isOn: $wholePiece)
                if !wholePiece {
                    Stepper(value: $fromMeasure, in: 1...max(1, measures.count)) {
                        LabeledContent("From measure", value: measures[fromMeasure - 1].number)
                    }
                    Stepper(value: $toMeasure, in: fromMeasure...max(fromMeasure, measures.count)) {
                        LabeledContent("To measure", value: measures[toMeasure - 1].number)
                    }
                }
            } footer: {
                Text("Stopping early is fine: Agogik finds where the recording ends. Repeats are detected automatically.")
            }
        }
        Section {
            VStack(spacing: 18) {
                Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.system(size: 44, weight: .light, design: .rounded).monospacedDigit())
                LevelMeter(level: recorder.level)
                    .frame(height: 6)
                Button {
                    recorder.isRecording ? finish() : start()
                } label: {
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 3).frame(width: 78, height: 78)
                        if recorder.isRecording {
                            RoundedRectangle(cornerRadius: 6).fill(Color.red).frame(width: 30, height: 30)
                        } else {
                            Circle().fill(Color.red).frame(width: 62, height: 62)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(recorder.isRecording ? Text("Stop") : Text("Start recording"))
                Text(recorder.isRecording ? "Tap to stop" : "Place the device near the instrument, then tap to start")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } footer: {
            Text("The recording stays on this device. Measurement mode turns off the automatic level control so that dynamics are kept.")
        }
    }

    @ViewBuilder var saveSections: some View {
        Section {
            Picker("Piece", selection: $chosenID) {
                ForEach(library.recentPieces + library.pieces.filter { $0.isBundled && !library.recentPieces.contains($0) }) { p in
                    Text(p.displayTitle).tag(p.id)
                }
                Text("New piece").tag(Self.newPiece)
            }
            if chosenID == Self.newPiece {
                TextField("Title (e.g. Bach Partita No. 2, Chaconne)", text: $newTitle)
                Picker("Instrument", selection: $newInstrument) {
                    ForEach(Instrument.allCases) { i in Text(i.title).tag(i) }
                }
                .pickerStyle(.segmented)
            }
        } header: {
            Text("Piece")
        } footer: {
            if chosenID == Self.newPiece {
                Text("No score needed: takes of a new piece are compared with its model recording.")
            }
        }
        Section {
            Picker("Recording", selection: $chosenRole) {
                Text("Take").tag(TakeRole.practice)
                Text("Model").tag(TakeRole.model)
            }
            .pickerStyle(.segmented)
            TextField("Who is playing (optional, e.g. a student's name)", text: $performer)
        } footer: {
            Text(chosenRole == .model ? "The model is the recording other takes are compared with: typically the teacher's demonstration." :
                    "The take is lined up with the piece's model recording, or measured on its score.")
        }
    }

    func setup() {
        chosenRole = role
        if chosenID.isEmpty { chosenID = piece?.id ?? library.recentPieces.first?.id ?? Self.newPiece }
        if let p = piece, p.hasScore, let w = try? library.writtenScore(for: p) {
            let s = w.performanceScore(.unfold)
            measures = s.measures
            beats = s.beats
            toMeasure = max(1, measures.count)
        }
    }

    func start() {
        Task {
            guard await recorder.requestPermission() else { return }
            do { try recorder.start() } catch { errorMessage = error.localizedDescription }
        }
    }

    func finish() {
        file = recorder.stop()
    }

    func save() {
        guard let f = file else { return }
        let target: Piece
        if let c = chosen {
            target = c
        } else {
            target = library.createPiece(title: newTitle, instrument: newInstrument)
        }
        var options = AgogikCore.AlignmentOptions()
        if !wholePiece, !beats.isEmpty, target.id == piece?.id {
            let a = fromMeasure - 1, b = toMeasure - 1
            options.fromBeat = beats.firstIndex { $0.measure >= a }
            options.toBeat = beats.lastIndex { $0.measure <= b }
            options.repeats = .unfold
        }
        let who = performer.trimmingCharacters(in: .whitespacesAndNewlines)
        dismiss()
        onFinish(f, target, chosenRole, who.isEmpty ? nil : who, options)
    }
}

struct LevelMeter: View {
    var level: Float
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(level > 0.92 ? Color.orange : Color.accentColor)
                    .frame(width: g.size.width * CGFloat(level))
                    .animation(.linear(duration: 0.05), value: level)
            }
        }
    }
}

/// Explains exactly what is shared before the first upload.
struct ConsentSheet: View {
    var onAgree: () -> Void
    @EnvironmentObject var share: ShareService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Add to the distribution").font(.title2.weight(.semibold))
                    Label("Sent: tempo and dynamics per beat, the piece title, and how confident the match was.", systemImage: "checkmark.circle")
                    Label("Not sent: the recording, your name, contacts, location or any device identifier.", systemImage: "xmark.circle")
                    Label("Shared curves are anonymous and form the distribution of interpretations for each piece. Only the latest shared performance of each piece counts: sharing a new one replaces the previous one.", systemImage: "chart.bar.doc.horizontal")
                    Label("You can withdraw a shared curve at any time. Withdrawn curves are removed from the server and from later dataset releases.", systemImage: "arrow.uturn.backward.circle")
                    Divider()
                    Toggle("Also include in the open dataset", isOn: $share.contributeToDataset)
                        .font(.body.weight(.semibold))
                    Text("A separate choice, off by default. The open dataset is published for research under CC BY 4.0 (attribution: Agogik contributors). Copies of a published release made by others cannot be recalled. Under 18: decide together with a parent or guardian.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Link("Privacy policy", destination: Links.privacy)
                }
                .padding()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Share") { onAgree() } }
            }
        }
        .presentationDetents([.large])
    }
}

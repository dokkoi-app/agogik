import Foundation
import SwiftUI
import AgogikCore

/// A recording of a public-domain historical performance shipped with the app.
struct CatalogReference: Codable, Hashable, Identifiable {
    var id: String
    var performer: String
    var year: Int
    var label: String          // e.g. "Victor 64971 (1921)"
    var audioFile: String      // in Catalog/references
    var curveFile: String      // in Catalog/references
    var source: String         // where the transfer comes from
}

/// A piece shipped with the app (public-domain composition and public-domain/CC0 encoding).
struct CatalogPiece: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var titleJa: String
    var composer: String
    var composerJa: String
    var scoreFile: String      // in Catalog/scores
    var scoreSource: String    // credit for the encoding
    var references: [CatalogReference]
}

struct Catalog: Codable {
    var pieces: [CatalogPiece]

    static func load() -> Catalog {
        guard let url = Bundle.main.url(forResource: "catalog", withExtension: "json", subdirectory: "Catalog") ??
                Bundle.main.url(forResource: "catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Catalog.self, from: data) else { return Catalog(pieces: []) }
        return c
    }

    static func resource(_ name: String, in folder: String) -> URL? {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        return Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Catalog/\(folder)") ??
            Bundle.main.url(forResource: base, withExtension: ext)
    }
}

/// A piece in the library: a bundled score, a score the user imported, or a piece without a score
/// (measured against a model recording).
struct Piece: Identifiable, Hashable {
    var id: String
    var title: String
    var composer: String
    var scoreURL: URL?
    var isBundled: Bool
    var catalogID: String?
    var scoreSource: String?
    var references: [CatalogReference]
    var instrument: Instrument = .piano
    var createdAt: Date = .distantPast

    var displayTitle: String { title.isEmpty ? String(localized: "Untitled piece") : title }
    var hasScore: Bool { scoreURL != nil }
}

extension Instrument {
    var title: LocalizedStringKey {
        switch self {
        case .piano: return "Piano"
        case .violin: return "Violin"
        }
    }
    var symbol: String {
        switch self {
        case .piano: return "pianokeys"
        case .violin: return "music.quarternote.3"
        }
    }
}

/// Sharing state of a curve on the server.
struct SharedState: Codable, Hashable {
    var serverID: String
    var deleteToken: String
    var flagged: Bool
    var sharedAt: Date
    /// Separate consent: also in the open dataset (CC BY 4.0). nil for curves shared before the choice existed.
    var inDataset: Bool? = nil
}

/// A score-measured performance, as the curve views and the share card take it.
struct PerformanceRecord: Codable, Identifiable, Hashable {
    var id: String
    var pieceID: String
    var createdAt: Date
    var label: String
    var audioFile: String?          // file name in Documents/Audio
    var curve: PerformanceCurve
    var shared: SharedState?
    var student: String?            // when received from a student
    var classCode: String?

    var source: CurveSource { curve.source }
    var isOwn: Bool { curve.source == .selfPerformance && student == nil }
}

/// What a recording is for.
enum TakeRole: String, Codable, CaseIterable, Identifiable {
    /// 見本: the teacher's demonstration (or any recording chosen as the one to compare with).
    case model
    /// 練習: a practice recording.
    case practice
    /// A historical recording shipped with the app.
    case reference

    var id: String { rawValue }
}

/// A teacher's words pinned to a moment of a recording.
struct LessonNote: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString.lowercased()
    /// Seconds in the recording the note belongs to.
    var time: Double
    var text: String
    var createdAt: Date = Date()
}

/// A recording kept on the device, with what was measured from it.
/// Files written by version 1 (PerformanceRecord) decode as takes: every field added since is optional.
struct Take: Codable, Identifiable {
    var id: String
    var pieceID: String
    var createdAt: Date
    var label: String
    var audioFile: String?
    /// Beat-by-beat measurement on the piece's score (pieces with a score).
    var curve: PerformanceCurve?
    var shared: SharedState?
    /// Who played it, when it is not the owner of this device (a student, or the teacher of a received lesson).
    var student: String?
    var classCode: String?
    var role: TakeRole?
    var profile: RecordingProfile?
    var notes: [LessonNote]?
    /// Time maps to model takes, by model take id.
    var maps: [String: TimeMap]?
    /// A historical recording shipped with the app.
    var bundledAudio: String?
    /// The student (in this teacher's list) who played it.
    var studentID: String?
    /// The measurement as it came from the engine, kept when beats were corrected by hand.
    var originalCurve: PerformanceCurve?

    var kind: TakeRole { role ?? .practice }
    var isModel: Bool { kind == .model }
    var isReference: Bool { kind == .reference }
    var lessonNotes: [LessonNote] { notes ?? [] }
    var hasCorrectedBeats: Bool { originalCurve != nil }

    /// The score-measured view used by the curve chart, the distribution and the share card.
    var record: PerformanceRecord? {
        curve.map { PerformanceRecord(id: id, pieceID: pieceID, createdAt: createdAt, label: label, audioFile: audioFile,
                                      curve: $0, shared: shared, student: student, classCode: classCode) }
    }

    var displayName: String {
        if let s = student, !s.isEmpty, !label.contains(s) { return "\(s) · \(label)" }
        return label
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var pieces: [Piece] = []
    @Published private(set) var takes: [Take] = []
    @Published private(set) var models: [String: String] = [:]
    @Published private(set) var students: [Student] = []
    /// The take to show when a piece opens (just recorded or received).
    @Published var focusTakeID: String?
    @Published var lastError: String?

    let catalog = Catalog.load()
    private var scoreCache: [String: WrittenScore] = [:]
    private var referenceCache: [String: Take] = [:]

    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let performancesDir = documents.appendingPathComponent("Performances", isDirectory: true)
    static let audioDir = documents.appendingPathComponent("Audio", isDirectory: true)
    static let scoresDir = documents.appendingPathComponent("Scores", isDirectory: true)
    static let modelsKey = "agogik.models"
    static let studentsFile = documents.appendingPathComponent("students.json")

    init(demo: Bool = false) {
        for d in [Library.performancesDir, Library.audioDir, Library.scoresDir] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        models = (UserDefaults.standard.dictionary(forKey: Library.modelsKey) as? [String: String]) ?? [:]
        loadPieces()
        if demo { loadDemo() } else { loadTakes(); loadStudents() }
    }

    // MARK: pieces

    struct PieceMeta: Codable {
        var id: String
        var title: String
        var composer: String
        var scoreFile: String?
        var importedAt: Date
        var instrument: Instrument?
        var catalogID: String?
    }

    private func loadPieces() {
        let ja = Locale.preferredLanguages.first?.hasPrefix("ja") == true
        var list: [Piece] = catalog.pieces.map { p in
            Piece(id: p.id, title: ja ? p.titleJa : p.title, composer: ja ? p.composerJa : p.composer,
                  scoreURL: Catalog.resource(p.scoreFile, in: "scores"), isBundled: true, catalogID: p.id,
                  scoreSource: p.scoreSource, references: p.references)
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: Library.scoresDir, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let meta = try? JSONDecoder().decode(PieceMeta.self, from: data) else { continue }
            let scoreURL = meta.scoreFile.map { Library.scoresDir.appendingPathComponent($0) }
            list.append(Piece(id: meta.id, title: meta.title, composer: meta.composer, scoreURL: scoreURL,
                              isBundled: false, catalogID: meta.catalogID, scoreSource: nil, references: [],
                              instrument: meta.instrument ?? .piano, createdAt: meta.importedAt))
        }
        pieces = list
    }

    func piece(_ id: String) -> Piece? { pieces.first { $0.id == id } }

    /// Pieces with recordings, most recently used first, then the rest.
    var recentPieces: [Piece] {
        var last: [String: Date] = [:]
        for t in takes { last[t.pieceID] = max(last[t.pieceID] ?? .distantPast, t.createdAt) }
        return pieces.filter { last[$0.id] != nil || !$0.isBundled }
            .sorted { (last[$0.id] ?? $0.createdAt) > (last[$1.id] ?? $1.createdAt) }
    }

    /// Parse (and cache) the written score of a piece.
    func writtenScore(for piece: Piece) throws -> WrittenScore {
        if let s = scoreCache[piece.id] { return s }
        guard let url = piece.scoreURL else { throw ScoreError.noNotes }
        let s = try MusicXML.parse(url: url)
        scoreCache[piece.id] = s
        return s
    }

    /// A new piece without a score: takes are measured against its model recording.
    @discardableResult
    func createPiece(title: String, composer: String = "", instrument: Instrument, id: String? = nil) -> Piece {
        let id = id ?? "piece-" + UUID().uuidString.lowercased()
        if let p = piece(id) { return p }
        let meta = PieceMeta(id: id, title: title.trimmingCharacters(in: .whitespacesAndNewlines), composer: composer,
                             scoreFile: nil, importedAt: Date(), instrument: instrument, catalogID: nil)
        writeMeta(meta)
        loadPieces()
        return piece(id)!
    }

    private func writeMeta(_ meta: PieceMeta) {
        try? JSONEncoder().encode(meta).write(to: Library.scoresDir.appendingPathComponent(meta.id + ".json"))
    }

    /// Import a MusicXML / MXL file chosen by the user, as a new piece or as the score of `piece`.
    @discardableResult
    func importScore(from url: URL, instrument: Instrument = .piano, into piece: Piece? = nil) throws -> Piece {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let written = try MusicXML.parse(data: data)
        let id = piece?.id ?? "score-" + written.fingerprint
        if piece == nil, let existing = pieces.first(where: { $0.id == id }) { return existing }
        let ext = url.pathExtension.lowercased() == "mxl" ? "mxl" : "musicxml"
        let file = id + "." + ext
        try data.write(to: Library.scoresDir.appendingPathComponent(file))
        let fallback = url.deletingPathExtension().lastPathComponent
        let meta = PieceMeta(id: id, title: piece?.title ?? (written.title.isEmpty ? fallback : written.title),
                             composer: piece?.composer ?? written.composer, scoreFile: file,
                             importedAt: piece?.createdAt ?? Date(), instrument: piece?.instrument ?? instrument, catalogID: nil)
        writeMeta(meta)
        scoreCache[id] = written
        loadPieces()
        return pieces.first { $0.id == id }!
    }

    func renamePiece(_ piece: Piece, to title: String) {
        guard !piece.isBundled else { return }
        let meta = PieceMeta(id: piece.id, title: title, composer: piece.composer,
                             scoreFile: piece.scoreURL?.lastPathComponent, importedAt: piece.createdAt,
                             instrument: piece.instrument, catalogID: piece.catalogID)
        writeMeta(meta)
        loadPieces()
    }

    func deletePiece(_ piece: Piece) {
        guard !piece.isBundled else { return }
        for t in takes where t.pieceID == piece.id { deleteTake(t) }
        try? FileManager.default.removeItem(at: Library.scoresDir.appendingPathComponent(piece.id + ".json"))
        if let s = piece.scoreURL { try? FileManager.default.removeItem(at: s) }
        scoreCache[piece.id] = nil
        setModel(nil, for: piece)
        loadPieces()
    }

    // MARK: takes

    private func loadTakes() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Library.performancesDir, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        takes = files.compactMap { try? dec.decode(Take.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
        // pieces known only from received version 1 curves
        for t in takes where piece(t.pieceID) == nil {
            if let c = t.curve {
                writeMeta(PieceMeta(id: t.pieceID, title: c.title, composer: c.composer, scoreFile: nil, importedAt: t.createdAt,
                                    instrument: .piano, catalogID: nil))
            }
        }
        loadPieces()
    }

    private func loadDemo() {
        guard let url = Bundle.main.url(forResource: "demo", withExtension: "json", subdirectory: "Catalog") ??
                Bundle.main.url(forResource: "demo", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var list = (try? dec.decode([Take].self, from: data)) ?? []
        // the story of the screenshots: a teacher's model and three takes of a student
        let names: [String: (TakeRole, String)] = [
            "demo-own-2": (.model, String(localized: "Teacher's demonstration")),
            "demo-own": (.practice, String(localized: "Take 3")),
            "demo-s1": (.practice, String(localized: "Take 2")),
            "demo-s2": (.practice, String(localized: "Take 1"))
        ]
        list = list.compactMap { t in
            guard let n = names[t.id] else { return nil }
            var x = t
            x.role = n.0
            x.label = n.1
            x.student = nil
            return x
        }
        if let own = list.first(where: { $0.id == "demo-own" }), let oc = own.curve {
            for (k, id) in ["demo-s1", "demo-s2"].enumerated() {
                guard let i = list.firstIndex(where: { $0.id == id }) else { continue }
                var c = oc
                var t = oc.beats.first?.time ?? 0
                for j in c.beats.indices {
                    let next = j + 1 < oc.beats.count ? oc.beats[j + 1].time : oc.beats[j].time
                    c.beats[j].time = t
                    // older takes stray further from the model: the students' screen shows the weeks getting closer
                    t += (next - oc.beats[j].time) * (1 + (k == 0 ? 0.05 : 0.10) * sin(Double(j) * 1.7 + Double(k) * 2.3))
                }
                c.id = id
                list[i].curve = c
            }
        }
        if let mi = list.firstIndex(where: { $0.id == "demo-own-2" }), let own = list.first(where: { $0.id == "demo-own" }),
           let mc = list[mi].curve, let oc = own.curve {
            let r = Timing.compare(oc, with: mc)
            let tame = r.expressions.filter { $0.kind == .tame }.max { $0.amount < $1.amount } ?? r.expressions.first
            let t0 = tame?.refStart ?? 30
            list[mi].notes = [LessonNote(time: max(0, t0 - 0.2), text: String(localized: "Breathe, then the top note")),
                              LessonNote(time: t0 + 3.5, text: String(localized: "Left hand: no hurry"))]
            models["chopin-op64-1"] = "demo-own-2"
        }
        let now = Date()
        let violin = Piece(id: "demo-violin", title: String(localized: "Bach: Chaconne, Partita No. 2"), composer: "J. S. Bach",
                           scoreURL: nil, isBundled: false, catalogID: nil, scoreSource: nil, references: [], instrument: .violin,
                           createdAt: now)
        let liszt = Piece(id: "demo-liszt", title: String(localized: "Liszt: Liebestraum No. 3"), composer: "F. Liszt",
                          scoreURL: nil, isBundled: false, catalogID: nil, scoreSource: nil, references: [], instrument: .piano,
                          createdAt: now.addingTimeInterval(-86400))
        pieces += [violin, liszt]
        for (pid, n, dt) in [("demo-violin", 4, 3600.0), ("demo-liszt", 2, 90000.0)] {
            for k in 0..<n {
                list.append(Take(id: "\(pid)-\(k)", pieceID: pid, createdAt: now.addingTimeInterval(-dt - Double(k) * 60),
                                 label: "", audioFile: nil, curve: nil, shared: nil, student: nil, classCode: nil,
                                 role: k == 0 ? .model : .practice, profile: nil, notes: nil, maps: nil, bundledAudio: nil))
            }
            models[pid] = "\(pid)-0"
        }
        takes = list
        loadDemoStudents(now: now)
    }

    func save(_ take: Take) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(take) {
            try? data.write(to: Library.performancesDir.appendingPathComponent(take.id + ".json"), options: .atomic)
        }
        if let i = takes.firstIndex(where: { $0.id == take.id }) {
            takes[i] = take
        } else {
            takes.insert(take, at: 0)
        }
    }

    func deleteTake(_ take: Take) {
        guard !take.isReference || take.bundledAudio == nil else { return }
        try? FileManager.default.removeItem(at: Library.performancesDir.appendingPathComponent(take.id + ".json"))
        if let a = take.audioFile { try? FileManager.default.removeItem(at: Library.audioDir.appendingPathComponent(a)) }
        takes.removeAll { $0.id == take.id }
        for (pid, mid) in models where mid == take.id { models[pid] = nil }
        UserDefaults.standard.set(models, forKey: Library.modelsKey)
    }

    func rename(_ take: Take, to label: String) {
        var t = take
        t.label = label
        save(t)
    }

    func takes(for piece: Piece) -> [Take] {
        takes.filter { $0.pieceID == piece.id }
    }

    func take(_ id: String) -> Take? {
        takes.first { $0.id == id } ?? referenceCache[id]
    }

    /// Historical recordings of a bundled piece, as takes.
    func references(for piece: Piece) -> [Take] {
        piece.references.compactMap { ref in
            if let t = referenceCache[ref.id] { return t }
            guard let url = Catalog.resource(ref.curveFile, in: "references"),
                  let data = try? Data(contentsOf: url),
                  let curve = try? JSONDecoder().decode(PerformanceCurve.self, from: data) else { return nil }
            let t = Take(id: ref.id, pieceID: piece.id, createdAt: Date(timeIntervalSince1970: 0),
                         label: "\(ref.performer) (\(ref.year))", audioFile: nil, curve: curve, shared: nil,
                         student: nil, classCode: nil, role: .reference, profile: nil, notes: nil, maps: nil,
                         bundledAudio: ref.audioFile)
            referenceCache[ref.id] = t
            return t
        }
    }

    /// Keeps a measured profile of a historical recording for this session.
    func cacheReference(_ take: Take) {
        guard take.isReference else { return }
        referenceCache[take.id] = take
        objectWillChange.send()
    }

    func audioURL(for take: Take) -> URL? {
        if let a = take.audioFile { return Library.audioDir.appendingPathComponent(a) }
        if let b = take.bundledAudio { return Catalog.resource(b, in: "references") }
        return nil
    }

    func audioURL(for record: PerformanceRecord, piece: Piece?) -> URL? {
        if let a = record.audioFile { return Library.audioDir.appendingPathComponent(a) }
        if let p = piece, let ref = p.references.first(where: { $0.id == record.id }) {
            return Catalog.resource(ref.audioFile, in: "references")
        }
        return nil
    }

    // MARK: model recording of a piece

    /// The recording other takes of the piece are compared with: the one chosen, else the latest model recording.
    func model(for piece: Piece) -> Take? {
        if let id = models[piece.id], let t = take(id) { return t }
        return takes(for: piece).first { $0.isModel }
    }

    func setModel(_ take: Take?, for piece: Piece) {
        models[piece.id] = take?.id
        UserDefaults.standard.set(models, forKey: Library.modelsKey)
    }

    // MARK: notes

    func addNote(_ text: String, at time: Double, to take: Take) {
        var t = self.take(take.id) ?? take
        var n = t.notes ?? []
        n.append(LessonNote(time: time, text: text))
        n.sort { $0.time < $1.time }
        t.notes = n
        if t.isReference { cacheReference(t) } else { save(t) }
    }

    func deleteNote(_ note: LessonNote, from take: Take) {
        var t = self.take(take.id) ?? take
        t.notes = (t.notes ?? []).filter { $0.id != note.id }
        if t.isReference { cacheReference(t) } else { save(t) }
    }

    // MARK: students

    private func loadStudents() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Library.studentsFile), let list = try? dec.decode([Student].self, from: data) {
            students = list
        }
    }

    private func saveStudents() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(students) { try? data.write(to: Library.studentsFile, options: .atomic) }
    }

    func student(_ id: String) -> Student? { students.first { $0.id == id } }

    @discardableResult
    func addStudent(name: String) -> Student {
        let s = Student(id: "student-" + UUID().uuidString.lowercased(), name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        createdAt: Date())
        students.append(s)
        saveStudents()
        return s
    }

    func renameStudent(_ student: Student, to name: String) {
        guard let i = students.firstIndex(where: { $0.id == student.id }) else { return }
        students[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        saveStudents()
    }

    /// Removes the student from the list. Their recordings stay in the pieces.
    func deleteStudent(_ student: Student) {
        students.removeAll { $0.id == student.id }
        saveStudents()
        for t in takes where t.studentID == student.id {
            var x = t
            x.studentID = nil
            save(x)
        }
    }

    func setLastPiece(_ piece: Piece, for student: Student) {
        guard let i = students.firstIndex(where: { $0.id == student.id }) else { return }
        students[i].lastPieceID = piece.id
        saveStudents()
    }

    /// Recordings of a student: recorded in a lesson, assigned, or received from them under the same name.
    func takes(of student: Student) -> [Take] {
        takes.filter { t in
            if let id = t.studentID { return id == student.id }
            return !t.isModel && (t.student ?? "").trimmingCharacters(in: .whitespaces) == student.name && !student.name.isEmpty
        }
    }

    /// Pieces a student has recordings of, the most recent first.
    func pieces(of student: Student) -> [Piece] {
        var last: [String: Date] = [:]
        for t in takes(of: student) { last[t.pieceID] = max(last[t.pieceID] ?? .distantPast, t.createdAt) }
        return pieces.filter { last[$0.id] != nil }.sorted { last[$0.id]! > last[$1.id]! }
    }

    func assign(_ take: Take, to student: Student?) {
        var t = take
        t.studentID = student?.id
        if let s = student { t.student = s.name }
        save(t)
    }

    private func loadDemoStudents(now: Date) {
        let names = [String(localized: "Student A"), String(localized: "Student B"), String(localized: "Student C")]
        students = names.enumerated().map { k, n in
            Student(id: "demo-student-\(k)", name: n, createdAt: now, lastPieceID: k == 0 ? "chopin-op64-1" : nil)
        }
        // the three takes of the first student, a week apart
        let weeks: [String: Double] = ["demo-s2": 14, "demo-s1": 7, "demo-own": 0]
        for i in takes.indices {
            if let w = weeks[takes[i].id] {
                takes[i].studentID = "demo-student-0"
                takes[i].createdAt = now.addingTimeInterval(-w * 86400 - 3600)
            }
        }
    }

    // MARK: beats corrected by hand

    /// Keeps the corrected measurement and the original one.
    func correctBeats(of take: Take, times: [Int: Double]) {
        guard var t = self.take(take.id), let base = t.curve, !times.isEmpty else { return }
        if t.originalCurve == nil { t.originalCurve = base }
        t.curve = BeatEditing.apply(times, to: base, profile: t.profile)
        save(t)
    }

    /// Back to the measurement from the engine.
    func revertBeats(of take: Take) {
        guard var t = self.take(take.id), let o = t.originalCurve else { return }
        t.curve = o
        t.originalCurve = nil
        save(t)
    }
}

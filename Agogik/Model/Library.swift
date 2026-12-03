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

/// A piece in the library: bundled or imported by the user.
struct Piece: Identifiable, Hashable {
    var id: String
    var title: String
    var composer: String
    var scoreURL: URL?
    var isBundled: Bool
    var catalogID: String?
    var scoreSource: String?
    var references: [CatalogReference]

    var displayTitle: String { title.isEmpty ? String(localized: "Untitled score") : title }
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

/// A measured performance kept on the device.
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

@MainActor
final class Library: ObservableObject {
    @Published private(set) var pieces: [Piece] = []
    @Published private(set) var performances: [PerformanceRecord] = []
    @Published var lastError: String?

    let catalog = Catalog.load()
    private var scoreCache: [String: WrittenScore] = [:]
    private var referenceCache: [String: PerformanceRecord] = [:]

    static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let performancesDir = documents.appendingPathComponent("Performances", isDirectory: true)
    static let audioDir = documents.appendingPathComponent("Audio", isDirectory: true)
    static let scoresDir = documents.appendingPathComponent("Scores", isDirectory: true)

    init(demo: Bool = false) {
        for d in [Library.performancesDir, Library.audioDir, Library.scoresDir] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        loadPieces()
        if demo { loadDemo() } else { loadPerformances() }
    }

    // MARK: pieces

    private func loadPieces() {
        var list: [Piece] = catalog.pieces.map { p in
            let ja = Locale.preferredLanguages.first?.hasPrefix("ja") == true
            return Piece(id: p.id, title: ja ? p.titleJa : p.title, composer: ja ? p.composerJa : p.composer,
                         scoreURL: Catalog.resource(p.scoreFile, in: "scores"), isBundled: true, catalogID: p.id,
                         scoreSource: p.scoreSource, references: p.references)
        }
        let imported = (try? FileManager.default.contentsOfDirectory(at: Library.scoresDir, includingPropertiesForKeys: nil)) ?? []
        for url in imported where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let meta = try? JSONDecoder().decode(ImportedScoreMeta.self, from: data) else { continue }
            let scoreURL = meta.scoreFile.map { Library.scoresDir.appendingPathComponent($0) }
            list.append(Piece(id: meta.id, title: meta.title, composer: meta.composer, scoreURL: scoreURL,
                              isBundled: false, catalogID: nil, scoreSource: nil, references: []))
        }
        pieces = list
    }

    struct ImportedScoreMeta: Codable {
        var id: String
        var title: String
        var composer: String
        var scoreFile: String?
        var importedAt: Date
    }

    func piece(_ id: String) -> Piece? { pieces.first { $0.id == id } }

    /// Parse (and cache) the written score of a piece.
    func writtenScore(for piece: Piece) throws -> WrittenScore {
        if let s = scoreCache[piece.id] { return s }
        guard let url = piece.scoreURL else { throw ScoreError.noNotes }
        let s = try MusicXML.parse(url: url)
        scoreCache[piece.id] = s
        return s
    }

    /// Import a MusicXML / MXL file chosen by the user.
    @discardableResult
    func importScore(from url: URL) throws -> Piece {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let written = try MusicXML.parse(data: data)
        let id = "score-" + written.fingerprint
        if let existing = pieces.first(where: { $0.id == id }) { return existing }
        let ext = url.pathExtension.lowercased() == "mxl" ? "mxl" : "musicxml"
        let file = id + "." + ext
        try data.write(to: Library.scoresDir.appendingPathComponent(file))
        let fallback = url.deletingPathExtension().lastPathComponent
        let meta = ImportedScoreMeta(id: id, title: written.title.isEmpty ? fallback : written.title,
                                     composer: written.composer, scoreFile: file, importedAt: Date())
        try JSONEncoder().encode(meta).write(to: Library.scoresDir.appendingPathComponent(id + ".json"))
        scoreCache[id] = written
        loadPieces()
        return pieces.first { $0.id == id }!
    }

    /// A piece known only from a received curve (no score on this device).
    func ensureStubPiece(for curve: PerformanceCurve, catalogID: String?) -> Piece {
        if let cid = catalogID, let p = pieces.first(where: { $0.catalogID == cid }) { return p }
        let id = "score-" + curve.pieceKey.replacingOccurrences(of: "-r", with: "")
        if let p = pieces.first(where: { $0.id == id }) { return p }
        let meta = ImportedScoreMeta(id: id, title: curve.title, composer: curve.composer, scoreFile: nil, importedAt: Date())
        try? JSONEncoder().encode(meta).write(to: Library.scoresDir.appendingPathComponent(id + ".json"))
        loadPieces()
        return pieces.first { $0.id == id }!
    }

    func deletePiece(_ piece: Piece) {
        guard !piece.isBundled else { return }
        for r in performances where r.pieceID == piece.id { deletePerformance(r) }
        try? FileManager.default.removeItem(at: Library.scoresDir.appendingPathComponent(piece.id + ".json"))
        if let s = piece.scoreURL { try? FileManager.default.removeItem(at: s) }
        scoreCache[piece.id] = nil
        loadPieces()
    }

    // MARK: performances

    private func loadPerformances() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Library.performancesDir, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        performances = files.compactMap { try? dec.decode(PerformanceRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private func loadDemo() {
        guard let url = Bundle.main.url(forResource: "demo", withExtension: "json", subdirectory: "Catalog") ??
                Bundle.main.url(forResource: "demo", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        performances = ((try? dec.decode([PerformanceRecord].self, from: data)) ?? []).map { r in
            var x = r
            x.label = r.id == "demo-own" ? String(localized: "Your performance")
                : r.createdAt.formatted(.dateTime.month(.abbreviated).day())
            return x
        }
    }

    func save(_ record: PerformanceRecord) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(record) {
            try? data.write(to: Library.performancesDir.appendingPathComponent(record.id + ".json"), options: .atomic)
        }
        if let i = performances.firstIndex(where: { $0.id == record.id }) {
            performances[i] = record
        } else {
            performances.insert(record, at: 0)
        }
    }

    func deletePerformance(_ record: PerformanceRecord) {
        try? FileManager.default.removeItem(at: Library.performancesDir.appendingPathComponent(record.id + ".json"))
        if let a = record.audioFile { try? FileManager.default.removeItem(at: Library.audioDir.appendingPathComponent(a)) }
        performances.removeAll { $0.id == record.id }
    }

    func rename(_ record: PerformanceRecord, to label: String) {
        var r = record
        r.label = label
        save(r)
    }

    func performances(for piece: Piece) -> [PerformanceRecord] {
        performances.filter { $0.pieceID == piece.id }
    }

    /// Historical reference curves of a bundled piece, as records.
    func references(for piece: Piece) -> [PerformanceRecord] {
        piece.references.compactMap { ref in
            if let r = referenceCache[ref.id] { return r }
            guard let url = Catalog.resource(ref.curveFile, in: "references"),
                  let data = try? Data(contentsOf: url),
                  let curve = try? JSONDecoder().decode(PerformanceCurve.self, from: data) else { return nil }
            let r = PerformanceRecord(id: ref.id, pieceID: piece.id, createdAt: Date(timeIntervalSince1970: 0),
                                      label: "\(ref.performer) (\(ref.year))", audioFile: nil, curve: curve,
                                      shared: nil, student: nil, classCode: nil)
            referenceCache[ref.id] = r
            return r
        }
    }

    func audioURL(for record: PerformanceRecord, piece: Piece?) -> URL? {
        if let a = record.audioFile { return Library.audioDir.appendingPathComponent(a) }
        if let p = piece, let ref = p.references.first(where: { $0.id == record.id }) {
            return Catalog.resource(ref.audioFile, in: "references")
        }
        return nil
    }
}

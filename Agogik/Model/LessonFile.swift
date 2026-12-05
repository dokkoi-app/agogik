import Foundation
import AgogikCore

/// A lesson sent between teacher and student as a file (AirDrop, Messages, Mail, Files): the piece, recordings with
/// their sound, and the teacher's notes. Nothing goes through a server.
struct LessonPackage: Codable {
    struct PieceInfo: Codable {
        var id: String
        var title: String
        var composer: String
        var instrument: Instrument
        var catalogID: String?
        /// MusicXML of an imported score (base64), so the receiver measures on the same beats.
        var score: String?
        var scoreExtension: String?
    }
    struct PackedTake: Codable {
        var take: Take
        /// The recording (base64), so the receiver can listen and compare.
        var audio: String?
        var audioExtension: String?
    }

    var format = "agogik.lesson/1"
    var piece: PieceInfo
    var takes: [PackedTake]
    var sender: String?
    var sentAt: Date
}

enum LessonFileError: LocalizedError {
    case unreadable
    var errorDescription: String? { String(localized: "This file could not be opened.") }
}

@MainActor
enum LessonFile {
    nonisolated static let myNameKey = "agogik.myName"

    static var myName: String {
        get { UserDefaults.standard.string(forKey: myNameKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: myNameKey) }
    }

    /// Writes a lesson file with `takes` of `piece` and returns its URL in the temporary folder.
    static func write(piece: Piece, takes: [Take], library: Library) throws -> URL {
        var info = LessonPackage.PieceInfo(id: piece.id, title: piece.title, composer: piece.composer,
                                           instrument: piece.instrument, catalogID: piece.catalogID, score: nil, scoreExtension: nil)
        if !piece.isBundled, let s = piece.scoreURL, let data = try? Data(contentsOf: s) {
            info.score = data.base64EncodedString()
            info.scoreExtension = s.pathExtension
        }
        let name = myName.trimmingCharacters(in: .whitespacesAndNewlines)
        let packed: [LessonPackage.PackedTake] = takes.map { t in
            var x = t
            x.shared = nil
            x.maps = nil
            x.classCode = nil
            x.studentID = nil
            // takes of this device go out under the sender's name
            if (x.student ?? "").isEmpty && !name.isEmpty && !x.isReference { x.student = name }
            let url = library.audioURL(for: t)
            let audio = x.isReference ? nil : url.flatMap { try? Data(contentsOf: $0) }?.base64EncodedString()
            return LessonPackage.PackedTake(take: x, audio: audio, audioExtension: url?.pathExtension)
        }
        let pkg = LessonPackage(piece: info, takes: packed, sender: name.isEmpty ? nil : name, sentAt: Date())
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let base = ([name, piece.displayTitle].filter { !$0.isEmpty }.joined(separator: " "))
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((base.isEmpty ? "Agogik" : base) + ".agogik")
        try enc.encode(pkg).write(to: url, options: .atomic)
        return url
    }

    /// Reads a received lesson file into the library. Returns the piece and the takes it added.
    static func receive(_ url: URL, into library: Library) throws -> (Piece, [Take]) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url), let pkg = try? dec.decode(LessonPackage.self, from: data) else {
            throw LessonFileError.unreadable
        }
        // the same piece on this device: bundled, already received, or created here and sent back
        var piece: Piece
        if let cid = pkg.piece.catalogID, let p = library.pieces.first(where: { $0.catalogID == cid }) {
            piece = p
        } else if let p = library.piece(pkg.piece.id) {
            piece = p
        } else {
            piece = library.createPiece(title: pkg.piece.title, composer: pkg.piece.composer, instrument: pkg.piece.instrument,
                                        id: pkg.piece.id)
            if let s = pkg.piece.score, let d = Data(base64Encoded: s) {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + (pkg.piece.scoreExtension ?? "musicxml"))
                try? d.write(to: tmp)
                if let p = try? library.importScore(from: tmp, instrument: pkg.piece.instrument, into: piece) { piece = p }
                try? FileManager.default.removeItem(at: tmp)
            }
        }
        _ = library.references(for: piece)
        var added: [Take] = []
        for pt in pkg.takes {
            var t = pt.take
            t.pieceID = piece.id
            t.maps = nil
            t.studentID = nil
            if let a = pt.audio, let d = Data(base64Encoded: a) {
                let name = UUID().uuidString.lowercased() + "." + (pt.audioExtension ?? "m4a")
                try? d.write(to: Library.audioDir.appendingPathComponent(name))
                if let old = library.take(t.id), let f = old.audioFile {
                    try? FileManager.default.removeItem(at: Library.audioDir.appendingPathComponent(f))
                }
                t.audioFile = name
            } else {
                t.audioFile = nil
            }
            if t.isReference {
                // historical recordings travel as a reference only; keep the teacher's notes on them
                if let local = library.take(t.id) {
                    var x = local
                    x.notes = t.notes
                    library.cacheReference(x)
                }
                continue
            }
            library.save(t)
            added.append(t)
            // a received demonstration becomes the recording to compare with
            if t.isModel { library.setModel(t, for: piece) }
        }
        return (piece, added)
    }
}

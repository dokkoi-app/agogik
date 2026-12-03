import Foundation
import Combine
import UniformTypeIdentifiers
import AgogikCore

extension UTType {
    /// A performance curve sent from a student to a teacher (JSON).
    static let agogikSubmission = UTType(exportedAs: "com.agogik.Agogik.submission", conformingTo: .json)
}

/// File a student sends to a teacher through any channel they already use (Messages, LINE, Mail, AirDrop).
/// Agogik itself never relays messages between people: the curve travels as an ordinary file.
struct Submission: Codable {
    var format = "agogik.submission/1"
    var classCode: String
    var className: String
    var student: String
    var catalogID: String?
    var recordedAt: Date
    var curve: PerformanceCurve
}

struct TeacherClass: Codable, Identifiable, Hashable {
    var code: String
    var name: String
    var createdAt: Date
    var id: String { code }
}

struct Membership: Codable, Identifiable, Hashable {
    var code: String
    var className: String
    var studentName: String
    var id: String { code }
}

@MainActor
final class ClassStore: ObservableObject {
    @Published private(set) var classes: [TeacherClass] = []
    @Published private(set) var memberships: [Membership] = []
    @Published var pendingJoin: (code: String, name: String)?

    private let fileURL = Library.documents.appendingPathComponent("classes.json")

    private struct Stored: Codable { var classes: [TeacherClass]; var memberships: [Membership] }

    init() {
        if let data = try? Data(contentsOf: fileURL) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if let s = try? dec.decode(Stored.self, from: data) {
                classes = s.classes
                memberships = s.memberships
            }
        }
    }

    private func persist() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(Stored(classes: classes, memberships: memberships)) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    static func newCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<6).map { _ in alphabet.randomElement()! })
    }

    func createClass(name: String) -> TeacherClass {
        let c = TeacherClass(code: ClassStore.newCode(), name: name.trimmingCharacters(in: .whitespacesAndNewlines), createdAt: Date())
        classes.insert(c, at: 0)
        persist()
        return c
    }

    func deleteClass(_ c: TeacherClass) {
        classes.removeAll { $0.code == c.code }
        persist()
    }

    func join(code: String, className: String, studentName: String) {
        let code = code.uppercased().filter { $0.isLetter || $0.isNumber }
        memberships.removeAll { $0.code == code }
        memberships.insert(Membership(code: code, className: className, studentName: studentName), at: 0)
        persist()
    }

    func leave(_ m: Membership) {
        memberships.removeAll { $0.code == m.code }
        persist()
    }

    /// Invitation link: a web page that offers the App Store and opens the app with the class code.
    func inviteURL(for c: TeacherClass) -> URL {
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "c", value: c.code), URLQueryItem(name: "n", value: c.name)]
        if let base = Server.url("/join"), var full = URLComponents(url: base, resolvingAgainstBaseURL: false) {
            full.queryItems = comps.queryItems
            if let u = full.url { return u }
        }
        var deep = URLComponents(string: "agogik://join")!
        deep.queryItems = comps.queryItems
        return deep.url!
    }

    /// Handle agogik://join?c=CODE&n=NAME and https://.../join?c=... links.
    func handle(url: URL) -> Bool {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.host == "join" || comps.path.hasSuffix("/join"),
              let code = comps.queryItems?.first(where: { $0.name == "c" })?.value, !code.isEmpty else { return false }
        let name = comps.queryItems?.first(where: { $0.name == "n" })?.value ?? ""
        pendingJoin = (code, name)
        return true
    }

    /// Write a submission file for the share sheet.
    func submissionFile(_ record: PerformanceRecord, membership: Membership, catalogID: String?) throws -> URL {
        let sub = Submission(classCode: membership.code, className: membership.className, student: membership.studentName,
                             catalogID: catalogID, recordedAt: record.createdAt, curve: record.curve)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let safe = (membership.studentName + " " + (record.curve.title.isEmpty ? "Agogik" : record.curve.title))
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe + ".agogik")
        try enc.encode(sub).write(to: url, options: .atomic)
        return url
    }

    /// Read a received submission file.
    func readSubmission(_ url: URL) throws -> Submission {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Submission.self, from: Data(contentsOf: url))
    }

    func className(for code: String?) -> String? {
        guard let code else { return nil }
        return classes.first { $0.code == code }?.name
    }
}

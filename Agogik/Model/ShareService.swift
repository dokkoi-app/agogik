import Foundation
import Combine
import AgogikCore

/// Server endpoints. The base URL is written into server.json when the Worker is deployed.
enum Server {
    static let base: URL? = {
        guard let url = Bundle.main.url(forResource: "server", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let s = obj["api"], !s.isEmpty else { return nil }
        return URL(string: s)
    }()

    static var isAvailable: Bool { base != nil }
    static func url(_ path: String) -> URL? { base.map { URL(string: path, relativeTo: $0)!.absoluteURL } }
}

/// Links shown in the app.
enum Links {
    static let repository = URL(string: "https://github.com/dokkoi-app/agogik")!
    static let accuracy = URL(string: "https://github.com/dokkoi-app/agogik/blob/main/docs/ACCURACY.md")!
    static let dataFormat = URL(string: "https://github.com/dokkoi-app/agogik/blob/main/docs/DATA_FORMAT.md")!
    static var privacy: URL { URL(string: Bundle.main.object(forInfoDictionaryKey: "AgogikPrivacyURL") as? String ?? "") ?? repository }
    static var institutions: URL { URL(string: Bundle.main.object(forInfoDictionaryKey: "AgogikInstitutionsURL") as? String ?? "") ?? repository }
    static let support = URL(string: "https://github.com/dokkoi-app/agogik/blob/main/docs/SUPPORT.md")!
    static let rights = URL(string: "https://github.com/dokkoi-app/agogik/blob/main/docs/RIGHTS.md")!
    static let eula = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static var publicPage: URL? { Server.base }
    static var dataset: URL? { Server.url("/dataset") }
}

/// Distribution of interpretations of one piece, as served by the Worker.
struct Distribution: Codable {
    struct Beat: Codable { var i: Int; var n: Int; var tempo: [Double]; var level: [Double] }
    struct Reference: Codable { var performer: String?; var year: Int?; var medianBPM: Double; var firstBeat: Int; var tempo: [Double?]; var level: [Double?] }
    var pieceKey: String
    var n: Int
    var flagged: Int
    var beats: [Beat]
    var medianBPM: [Double]
    var rubato: [Double]
    var dynamicRange: [Double]
    var references: [Reference]

    /// Median per-beat curve in BPM, scaled to the distribution's typical tempo.
    func medianCurve() -> [Int: Double] {
        let center = medianBPM.isEmpty ? 0 : medianBPM[medianBPM.count / 2]
        var out: [Int: Double] = [:]
        for b in beats where b.tempo.count == 5 { out[b.i] = center * pow(2, b.tempo[2]) }
        return out
    }
}

/// Summary statistics of one performance, comparable with the distribution.
enum Interpretation {
    static func rubato(_ c: PerformanceCurve) -> Double {
        let rel = c.beats.compactMap { $0.bpm }.map { abs(log2($0 / max(1e-9, c.medianBPM))) }.sorted()
        return rel.isEmpty ? 0 : rel[rel.count / 2]
    }

    static func dynamicRange(_ c: PerformanceCurve) -> Double {
        let v = c.beats.map { $0.relLevel }.sorted()
        guard v.count > 4 else { return 0 }
        return v[Int(Double(v.count - 1) * 0.9)] - v[Int(Double(v.count - 1) * 0.1)]
    }
}

@MainActor
final class ShareService: ObservableObject {
    @Published var distributions: [String: Distribution] = [:]
    @Published var loading: Set<String> = []

    /// The user's default for new performances. Off unless the user turns it on.
    @Published var shareByDefault: Bool {
        didSet { UserDefaults.standard.set(shareByDefault, forKey: "shareByDefault") }
    }
    @Published var consentGiven: Bool {
        didSet { UserDefaults.standard.set(consentGiven, forKey: "shareConsent") }
    }
    /// Separate from sharing to the distribution: also include shared curves in the open dataset. Off by default.
    @Published var contributeToDataset: Bool {
        didSet { UserDefaults.standard.set(contributeToDataset, forKey: "contributeToDataset") }
    }

    init() {
        shareByDefault = UserDefaults.standard.bool(forKey: "shareByDefault")
        consentGiven = UserDefaults.standard.bool(forKey: "shareConsent")
        contributeToDataset = UserDefaults.standard.bool(forKey: "contributeToDataset")
    }

    enum ShareError: LocalizedError {
        case unavailable, lowConfidence, server
        var errorDescription: String? {
            switch self {
            case .unavailable: return String(localized: "Sharing is not available right now.")
            case .lowConfidence: return String(localized: "This curve was not shared because the match with the score is uncertain.")
            case .server: return String(localized: "The server could not be reached. Try again later.")
            }
        }
    }

    /// Sends only the tempo and dynamics curves and the piece title. Never audio.
    func share(_ record: PerformanceRecord, catalogID: String?) async throws -> SharedState {
        guard let url = Server.url("/v1/curves") else { throw ShareError.unavailable }
        let c = record.curve
        guard !c.isLowConfidence else { throw ShareError.lowConfidence }
        let tempo: [Any] = c.beats.map { b -> Any in
            if let v = b.bpm, v > 3, v < 899 { return (v * 100).rounded() / 100 }
            return NSNull()
        }
        var body: [String: Any] = [
            "pieceKey": c.pieceKey, "title": c.title.isEmpty ? record.label : c.title, "composer": c.composer,
            "gridBeats": c.gridBeats, "repeatMode": c.repeatMode.rawValue, "engine": c.engine,
            "confidence": (c.confidence * 1000).rounded() / 1000, "firstBeat": c.beats.first?.index ?? 0,
            "tempo": tempo,
            "level": c.beats.map { (max(-89, min(59, $0.relLevel)) * 100).rounded() / 100 },
            "dataset": contributeToDataset
        ]
        if let cid = catalogID { body["catalogId"] = cid }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? String, let token = obj["deleteToken"] as? String else { throw ShareError.server }
        distributions[c.pieceKey] = nil
        return SharedState(serverID: id, deleteToken: token, flagged: obj["flagged"] as? Bool ?? false, sharedAt: Date(),
                           inDataset: obj["dataset"] as? Bool ?? false)
    }

    /// Changes the open-dataset consent of an already shared curve.
    func setDataset(_ state: SharedState, _ on: Bool) async -> Bool {
        guard let url = Server.url("/v1/curves/\(state.serverID)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "PATCH"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(state.deleteToken, forHTTPHeaderField: "X-Delete-Token")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["dataset": on])
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["updated"] as? Bool ?? false
    }

    func unshare(_ state: SharedState) async -> Bool {
        guard let url = Server.url("/v1/curves/\(state.serverID)") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue(state.deleteToken, forHTTPHeaderField: "X-Delete-Token")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["deleted"] as? Bool ?? false
    }

    func loadDistribution(_ pieceKey: String, force: Bool = false) async {
        guard let url = Server.url("/v1/pieces/\(pieceKey)/distribution") else { return }
        if !force, distributions[pieceKey] != nil { return }
        loading.insert(pieceKey)
        defer { loading.remove(pieceKey) }
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let d = try? JSONDecoder().decode(Distribution.self, from: data) else { return }
        distributions[pieceKey] = d
    }
}

import Foundation
import AgogikCore

/// Measuring new takes and comparing takes, shared by the screens.
@MainActor
enum TakeComparison {
    /// Measures a new recording (already in Documents/Audio) and keeps it as a take of `piece`.
    /// When the piece has a model recording, the take is lined up with it right away.
    static func newTake(file: String, piece: Piece, role: TakeRole, performer: String?, options: AgogikCore.AlignmentOptions,
                        library: Library, analysis: AnalysisService) async throws -> (Take, String?) {
        var opts = options
        opts.instrument = piece.instrument
        let score: WrittenScore? = piece.hasScore ? (try? library.writtenScore(for: piece)) : nil
        let url = Library.audioDir.appendingPathComponent(file)
        let source: CurveSource = (performer ?? "").isEmpty ? .selfPerformance : .imported
        let (curve, profile) = try await analysis.measure(audioURL: url, score: score, source: source, performer: performer, options: opts)
        let date = Date()
        let who = (performer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var take = Take(id: curve?.id ?? UUID().uuidString.lowercased(), pieceID: piece.id, createdAt: date,
                        label: date.formatted(date: .abbreviated, time: .shortened), audioFile: file, curve: curve, shared: nil,
                        student: who.isEmpty ? nil : who, classCode: nil, role: role, profile: profile, notes: nil, maps: nil,
                        bundledAudio: nil)
        library.save(take)
        var warning: String?
        if score != nil && curve == nil {
            warning = String(localized: "The recording did not match the score. It was kept and can be compared with a model recording.")
        } else if let c = curve, c.isLowConfidence {
            warning = String(localized: "The recording did not match the score well. Check that the right piece is selected and that the recording contains only this piece. The measurement was kept but is marked as uncertain.")
        }
        if role == .model && library.model(for: piece) == nil {
            library.setModel(take, for: piece)
        } else if let model = library.model(for: piece), model.id != take.id, needsMap(take, model) {
            if let m = try? await map(take, to: model, piece: piece, library: library, analysis: analysis) {
                take.maps = [model.id: m]
                library.save(take)
                if m.isLowConfidence {
                    warning = String(localized: "This recording does not seem to be the same music as the model recording, or only partly. Check the piece and the model.")
                }
            }
        }
        library.focusTakeID = take.id
        return (take, warning)
    }

    /// Curves on the same score are compared beat by beat; anything else needs a time map from the sound.
    static func needsMap(_ take: Take, _ target: Take) -> Bool {
        if let a = take.curve, let b = target.curve, a.pieceKey == b.pieceKey { return false }
        return true
    }

    /// Lines up `take` with `target` from the sound alone (and keeps the result on the take).
    static func map(_ take: Take, to target: Take, piece: Piece, library: Library, analysis: AnalysisService) async throws -> TimeMap {
        if let m = take.maps?[target.id], m.engine == agogikEngineVersion { return m }
        guard let tu = library.audioURL(for: take), let mu = library.audioURL(for: target) else { throw CompareError.noAudio }
        let tp = try await ensureProfile(take, library: library, analysis: analysis)
        let mp = try await ensureProfile(target, library: library, analysis: analysis)
        let m = try await analysis.timeMap(take: tu, takeProfile: tp, model: mu, modelProfile: mp, instrument: piece.instrument)
        if !take.isReference, var t = library.take(take.id) {
            var maps = t.maps ?? [:]
            maps[target.id] = m
            t.maps = maps
            library.save(t)
        }
        return m
    }

    @discardableResult
    static func ensureProfile(_ take: Take, library: Library, analysis: AnalysisService) async throws -> RecordingProfile {
        if let p = library.take(take.id)?.profile ?? take.profile { return p }
        guard let u = library.audioURL(for: take) else { throw CompareError.noAudio }
        let p = try await analysis.profile(audioURL: u)
        var t = library.take(take.id) ?? take
        t.profile = p
        if t.isReference { library.cacheReference(t) } else { library.save(t) }
        return p
    }

    /// The report shown for `take`: against `target` when given, else on its own score. nil when a time map
    /// has to be computed first (see `map`), or when the take has neither a score nor a model to compare with.
    static func report(_ take: Take, against target: Take?) -> TimingReport? {
        guard let target, target.id != take.id else {
            return take.curve.map { Timing.report($0, profile: take.profile) }
        }
        if let a = take.curve, let b = target.curve, a.pieceKey == b.pieceKey {
            return Timing.compare(a, with: b, takeProfile: take.profile, modelProfile: target.profile)
        }
        if let m = take.maps?[target.id], m.engine == agogikEngineVersion, let tp = take.profile, let mp = target.profile {
            return Timing.compare(m, take: tp, model: mp)
        }
        return nil
    }

    /// For each expression of `report`: how many other takes compared with the same target show it at the same place.
    static func recurrence(of report: TimingReport, take: Take, target: Take?, others: [Take]) -> (counts: [String: Int], takes: Int) {
        let reports = others.filter { $0.id != take.id && $0.id != target?.id && !$0.isReference }
            .compactMap { TakeComparison.report($0, against: target) }
        guard !reports.isEmpty else { return ([:], 0) }
        var counts: [String: Int] = [:]
        for e in report.expressions { counts[e.id] = Timing.recurrence(e, in: reports) }
        return (counts, reports.count)
    }
}

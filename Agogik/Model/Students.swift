import Foundation
import AgogikCore

/// A student in a teacher's list. Recordings made in a lesson carry the student's id.
struct Student: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var createdAt: Date
    /// The piece of the last lesson, opened first in the next one.
    var lastPieceID: String?

    var displayName: String { name.isEmpty ? String(localized: "Unnamed student") : name }
}

/// One week of a student's takes of a piece, compared with the piece's model.
struct WeekSummary: Identifiable {
    var start: Date
    var takes: [Take]
    /// Median, over the week's takes, of how differently the take used time than the model (0.14 = 14 %).
    var difference: Double?
    /// How many differences were found, per take.
    var expressions: Double?
    var id: Date { start }
}

@MainActor
enum StudentProgress {
    /// The student's takes of `piece` against its model, grouped by calendar week, oldest first.
    static func weeks(of student: Student, piece: Piece, library: Library) -> [WeekSummary] {
        let model = library.model(for: piece)
        let list = library.takes(of: student).filter { $0.pieceID == piece.id && $0.id != model?.id }
        var cal = Calendar.current
        cal.firstWeekday = 2
        var groups: [Date: [Take]] = [:]
        for t in list {
            let start = cal.dateInterval(of: .weekOfYear, for: t.createdAt)?.start ?? cal.startOfDay(for: t.createdAt)
            groups[start, default: []].append(t)
        }
        return groups.keys.sorted().map { start in
            let takes = groups[start]!.sorted { $0.createdAt < $1.createdAt }
            let reports = takes.compactMap { TakeComparison.report($0, against: model) }.filter { $0.basis == .model }
            let diffs = reports.map(\.rubato).sorted()
            let counts = reports.map { Double($0.expressions.count) }
            return WeekSummary(start: start, takes: takes, difference: diffs.isEmpty ? nil : diffs[diffs.count / 2],
                               expressions: counts.isEmpty ? nil : counts.reduce(0, +) / Double(counts.count))
        }
    }
}

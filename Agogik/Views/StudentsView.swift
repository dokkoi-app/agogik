import SwiftUI
import Charts
import StoreKit
import AgogikCore

/// The teacher's students: each one's pieces and how their takes moved, week by week.
struct StudentsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var plan: TeacherPlan
    @State private var path: [StudentRoute] = []
    @State private var adding = false
    @State private var newName = ""
    @State private var showPlan = false

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationTitle("Students")
                .navigationDestination(for: StudentRoute.self) { (r: StudentRoute) in destination(r) }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { startAdding() } label: { Image(systemName: "person.badge.plus") }
                            .accessibilityLabel(Text("Add a student"))
                    }
                }
                .alert("Add a student", isPresented: $adding) {
                    TextField("Student's name", text: $newName)
                    Button("Add") { add() }
                    Button("Cancel", role: .cancel) {}
                }
                .sheet(isPresented: $showPlan) { PlanSheet() }
        }
    }

    @ViewBuilder var list: some View {
        if library.students.isEmpty {
            ContentUnavailableView {
                Label("No students", systemImage: "person.2")
            } description: {
                Text("Records for up to 2 students are free. The Teacher plan removes the limit.")
            } actions: {
                Button("Add a student") { startAdding() }.buttonStyle(.borderedProminent)
            }
        } else {
            List {
                Section {
                    ForEach(library.students) { s in
                        NavigationLink(value: StudentRoute.student(s.id)) { StudentRow(student: s) }
                    }
                    .onDelete { idx in idx.map { library.students[$0] }.forEach { library.deleteStudent($0) } }
                } footer: {
                    if !plan.isActive {
                        Text("Records for up to 2 students are free. The Teacher plan removes the limit.")
                    }
                }
            }
        }
    }

    @ViewBuilder func destination(_ r: StudentRoute) -> some View {
        switch r {
        case .student(let id): StudentView(studentID: id, path: $path)
        case .piece(let sid, let pid): StudentPieceView(studentID: sid, pieceID: pid, path: $path)
        case .pieceView(let pid): PieceView(pieceID: pid)
        }
    }

    func startAdding() {
        if plan.canAddStudent(count: library.students.count) {
            newName = ""
            adding = true
        } else {
            showPlan = true
        }
    }

    func add() {
        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let s = library.addStudent(name: n)
        path = [.student(s.id)]
    }
}

enum StudentRoute: Hashable {
    case student(String)
    case piece(String, String)
    case pieceView(String)
}

struct StudentRow: View {
    @EnvironmentObject var library: Library
    let student: Student

    var body: some View {
        let takes = library.takes(of: student)
        VStack(alignment: .leading, spacing: 3) {
            Text(student.displayName)
            HStack(spacing: 6) {
                if let last = takes.map(\.createdAt).max() {
                    Text(last.formatted(date: .abbreviated, time: .omitted))
                    Text("·")
                }
                Text("\(takes.count) recordings")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One student: start a lesson, and the pieces they play.
struct StudentView: View {
    let studentID: String
    @Binding var path: [StudentRoute]
    @EnvironmentObject var library: Library
    @State private var lessonPieceID: String?
    @State private var showLesson = false
    @State private var renaming = false
    @State private var nameText = ""

    var student: Student? { library.student(studentID) }

    var body: some View {
        Group {
            if let s = student {
                content(s)
            } else {
                ContentUnavailableView("This student was removed", systemImage: "person")
            }
        }
    }

    func content(_ s: Student) -> some View {
        let pieces = library.pieces(of: s)
        return List {
            Section {
                Button { open(s, piece: nil) } label: {
                    Label("Start a lesson", systemImage: "music.note.house")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if !pieces.isEmpty {
                Section("Pieces") {
                    ForEach(pieces) { p in
                        NavigationLink(value: StudentRoute.piece(s.id, p.id)) { pieceRow(s, p) }
                    }
                }
            }
        }
        .navigationTitle(s.displayName)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { nameText = s.name; renaming = true } label: { Image(systemName: "pencil") }
                    .accessibilityLabel(Text("Rename"))
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Student's name", text: $nameText)
            Button("Save") { library.renameStudent(s, to: nameText) }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showLesson) {
            LessonView(studentID: s.id, initialPieceID: lessonPieceID)
        }
    }

    func pieceRow(_ s: Student, _ p: Piece) -> some View {
        let takes = library.takes(of: s).filter { $0.pieceID == p.id }
        return VStack(alignment: .leading, spacing: 3) {
            Text(p.displayTitle)
            HStack(spacing: 6) {
                Image(systemName: p.instrument.symbol)
                Text("\(takes.count) recordings")
                if let last = takes.map(\.createdAt).max() {
                    Text("·")
                    Text(last.formatted(date: .abbreviated, time: .omitted))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    func open(_ s: Student, piece: Piece?) {
        lessonPieceID = piece?.id ?? s.lastPieceID
        showLesson = true
    }
}

/// A student's takes of one piece: how far each week's takes were from the model.
struct StudentPieceView: View {
    let studentID: String
    let pieceID: String
    @Binding var path: [StudentRoute]
    @EnvironmentObject var library: Library
    @State private var showLesson = false

    var body: some View {
        Group {
            if let s = library.student(studentID), let p = library.piece(pieceID) {
                content(s, p)
            } else {
                ContentUnavailableView("This piece was deleted", systemImage: "music.note")
            }
        }
    }

    func content(_ s: Student, _ p: Piece) -> some View {
        let weeks = StudentProgress.weeks(of: s, piece: p, library: library)
        return List {
            Section {
                Button { showLesson = true } label: {
                    Label("Start a lesson", systemImage: "music.note.house").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if weeks.contains(where: { $0.difference != nil }) {
                Section {
                    WeekChart(weeks: weeks)
                        .frame(height: 180)
                        .padding(.vertical, 6)
                } header: {
                    Text("Week by week")
                } footer: {
                    Text("Difference from the model: how differently each take used time, as a median over the week, after the overall difference in pace. Lower is closer to the model.")
                }
            }
            ForEach(weeks.reversed()) { w in
                Section {
                    ForEach(w.takes.reversed()) { t in takeRow(t, piece: p) }
                } header: {
                    weekHeader(w)
                }
            }
        }
        .navigationTitle(p.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showLesson) {
            LessonView(studentID: s.id, initialPieceID: p.id)
        }
    }

    func weekHeader(_ w: WeekSummary) -> some View {
        HStack {
            Text("Week of \(w.start.formatted(.dateTime.month().day()))")
            Spacer()
            if let d = w.difference {
                Text("Difference \(Int((d * 100).rounded()))%").monospacedDigit()
            }
        }
    }

    func takeRow(_ t: Take, piece: Piece) -> some View {
        Button {
            library.focusTakeID = t.id
            path.append(.pieceView(piece.id))
        } label: {
            HStack {
                Image(systemName: "waveform").foregroundStyle(.secondary).frame(width: 22)
                Text(t.createdAt.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.primary)
                Spacer()
                if !t.lessonNotes.isEmpty { Image(systemName: "text.bubble").foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Difference from the model per week.
struct WeekChart: View {
    let weeks: [WeekSummary]

    struct Point: Identifiable {
        var week: Date
        var percent: Double
        var id: Date { week }
    }

    var points: [Point] { weeks.compactMap { w in w.difference.map { Point(week: w.start, percent: $0 * 100) } } }

    var body: some View {
        Chart {
            ForEach(points) { p in
                LineMark(x: .value("Week", p.week, unit: .weekOfYear), y: .value("Difference", p.percent))
                PointMark(x: .value("Week", p.week, unit: .weekOfYear), y: .value("Difference", p.percent))
                    .annotation(position: .top) {
                        Text("\(Int(p.percent.rounded()))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
            }
        }
        .chartYScale(domain: 0...max(10, (points.map(\.percent).max() ?? 10) * 1.3))
        .chartYAxis { AxisMarks(position: .leading) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text("\(Int(d))%") } } } }
        .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.month().day()) } }
    }
}

/// The Teacher plan: price, period and terms.
struct PlanSheet: View {
    /// The review screenshot for App Review: the same screen with the prices of the US store, without StoreKit.
    var sample = false
    @EnvironmentObject var plan: TeacherPlan
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: String?

    struct SampleRow: Identifiable {
        var id: String
        var name: String
        var period: String
        var price: String
    }

    static let sampleRows: [SampleRow] = [
        SampleRow(id: "m", name: String(localized: "Teacher plan, 1 month"), period: String(localized: "1 month"), price: "$5.99"),
        SampleRow(id: "h", name: String(localized: "Teacher plan, 6 months"), period: String(localized: "\(6) months"), price: "$29.99"),
        SampleRow(id: "a", name: String(localized: "Teacher plan, 1 year"), period: String(localized: "1 year"), price: "$49.99")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Records for up to 2 students are free. The Teacher plan removes the limit.")
                }
                if sample {
                    Section {
                        ForEach(Self.sampleRows) { r in
                            PlanRow(name: r.name, period: r.period, price: r.price, selected: r.id == "a", action: {})
                        }
                    }
                    Section {
                        Text("Start the Teacher plan").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12)).foregroundStyle(.white)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                } else if plan.isActive {
                    Section { Label("The Teacher plan is active.", systemImage: "checkmark.seal") }
                } else if plan.products.isEmpty {
                    Section { HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) } }
                } else {
                    Section {
                        ForEach(plan.products, id: \.id) { p in productRow(p) }
                    }
                    Section {
                        Button { buy() } label: {
                            Text("Start the Teacher plan").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(plan.purchasing)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }
                Section {
                    Button("Restore purchases") { Task { await plan.restore() } }.disabled(plan.purchasing)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Payment is charged to the Apple Account. The subscription renews automatically unless it is cancelled at least 24 hours before the end of the period. It can be cancelled in the subscriptions of the Apple Account in Settings.")
                        Link("Terms of Use (EULA)", destination: Links.eula)
                        Link("Privacy policy", destination: Links.privacy)
                    }
                }
            }
            .navigationTitle("Teacher plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .alert("Could not complete", isPresented: Binding(get: { plan.errorMessage != nil }, set: { if !$0 { plan.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(plan.errorMessage ?? "") }
            .task { if plan.products.isEmpty && !sample { await plan.load() } }
            .onChange(of: plan.isActive) { _, v in if v && !sample { dismiss() } }
        }
    }

    var selectedID: String? { chosen ?? plan.products.last?.id }

    func productRow(_ p: Product) -> some View {
        let id = p.id
        return PlanRow(name: p.displayName, period: TeacherPlan.period(p), price: p.displayPrice,
                       selected: selectedID == id, action: { chosen = id })
    }

    func buy() {
        guard let id = selectedID, let p = plan.products.first(where: { $0.id == id }) else { return }
        Task { await plan.purchase(p) }
    }
}

/// One plan in the Teacher plan sheet: name, period, price and a check mark.
struct PlanRow: View {
    let name: String
    let period: String
    let price: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(.primary)
                    Text(period).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(price).monospacedDigit().foregroundStyle(.primary)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
        }
    }
}

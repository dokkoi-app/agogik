import SwiftUI
import AgogikCore

/// Teachers invite students; students send curves of their practice to the teacher.
struct ClassView: View {
    @EnvironmentObject var classes: ClassStore
    @EnvironmentObject var library: Library
    @State private var newClassName = ""
    @State private var showNewClass = false
    @State private var showJoin = false
    @State private var joinCode = ""
    @State private var joinClassName = ""
    @State private var studentName = ""

    var received: [PerformanceRecord] { library.performances.filter { $0.student != nil } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(classes.classes) { c in
                        NavigationLink(value: c) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name)
                                Text("Code \(c.code) · \(students(in: c).count) students")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { idx in idx.map { classes.classes[$0] }.forEach(classes.deleteClass) }
                    Button { showNewClass = true } label: { Label("Create a class", systemImage: "plus") }
                } header: {
                    Text("Teaching")
                } footer: {
                    Text("Send the invitation link to students. Their curves reach you as files through the app you already use with them, such as Messages, LINE or Mail, and open here next to the historical recordings. Free of charge.")
                }
                Section {
                    ForEach(classes.memberships) { m in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.className)
                            Text("As \(m.studentName) · code \(m.code)").font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions { Button(role: .destructive) { classes.leave(m) } label: { Label("Leave", systemImage: "rectangle.portrait.and.arrow.right") } }
                    }
                    Button { showJoin = true } label: { Label("Join with a code", systemImage: "person.badge.plus") }
                } header: {
                    Text("Learning")
                } footer: {
                    Text("To send a performance, touch and hold it on the piece's screen and send it to the class. Only the tempo and dynamics curves are sent, never the recording.")
                }
            }
            .navigationTitle("Class")
            .navigationDestination(for: TeacherClass.self) { c in ClassDetailView(teacherClass: c) }
            .alert("New class", isPresented: $showNewClass) {
                TextField("Class name (e.g. Thursday lessons)", text: $newClassName)
                Button("Create") {
                    if !newClassName.trimmingCharacters(in: .whitespaces).isEmpty { _ = classes.createClass(name: newClassName) }
                    newClassName = ""
                }
                Button("Cancel", role: .cancel) { newClassName = "" }
            }
            .sheet(isPresented: $showJoin) {
                JoinSheet(code: joinCode, className: joinClassName)
            }
            .onChange(of: classes.pendingJoin?.code) { _, code in
                if let p = classes.pendingJoin, code != nil {
                    joinCode = p.code
                    joinClassName = p.name
                    showJoin = true
                    classes.pendingJoin = nil
                }
            }
            .onAppear {
                if let p = classes.pendingJoin {
                    joinCode = p.code; joinClassName = p.name; showJoin = true; classes.pendingJoin = nil
                }
            }
        }
    }

    func students(in c: TeacherClass) -> [String] {
        Array(Set(received.filter { $0.classCode == c.code }.compactMap(\.student))).sorted()
    }
}

struct JoinSheet: View {
    @EnvironmentObject var classes: ClassStore
    @Environment(\.dismiss) private var dismiss
    @State var code: String
    @State var className: String
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Class code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Class name", text: $className)
                    TextField("Name shown to the teacher", text: $name)
                } footer: {
                    Text("The name is written only into the files you choose to send to this class.")
                }
            }
            .navigationTitle("Join a class")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") {
                        classes.join(code: code, className: className.isEmpty ? code : className, studentName: name)
                        dismiss()
                    }
                    .disabled(code.count < 4 || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct ClassDetailView: View {
    let teacherClass: TeacherClass
    @EnvironmentObject var classes: ClassStore
    @EnvironmentObject var library: Library

    var records: [PerformanceRecord] {
        library.performances.filter { $0.classCode == teacherClass.code }
    }

    var byStudent: [(String, [PerformanceRecord])] {
        Dictionary(grouping: records, by: { $0.student ?? "" }).map { ($0.key, $0.value.sorted { $0.createdAt > $1.createdAt }) }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        List {
            Section {
                ShareLink(item: classes.inviteURL(for: teacherClass),
                          message: Text("Join \(teacherClass.name) on Agogik. Code: \(teacherClass.code)")) {
                    Label("Send the invitation", systemImage: "square.and.arrow.up")
                }
                LabeledContent("Class code", value: teacherClass.code)
            }
            if records.isEmpty {
                Section {
                    Text("No performances yet. When a student sends a curve, open the file with Agogik and it appears here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(byStudent, id: \.0) { student, list in
                Section(student) {
                    ForEach(list) { r in
                        if let piece = library.piece(r.pieceID) {
                            NavigationLink {
                                PieceView(piece: piece)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(piece.displayTitle)
                                    Text("\(r.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(Int(r.curve.medianBPM)) BPM")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(teacherClass.name)
    }
}

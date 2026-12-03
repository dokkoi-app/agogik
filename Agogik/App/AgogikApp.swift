import SwiftUI
import AgogikCore

@main
struct AgogikApp: App {
    /// Screenshot compositions for the App Store: launched with `-AgogikScreenshot <n>`.
    static let screenshotScene: Int? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-AgogikScreenshot"), i + 1 < args.count else { return nil }
        return Int(args[i + 1])
    }()

    @StateObject private var library = Library(demo: AgogikApp.screenshotScene != nil)
    @StateObject private var share = ShareService()
    @StateObject private var classes = ClassStore()
    @StateObject private var analysis = AnalysisService()

    var body: some Scene {
        WindowGroup {
            Group {
                if let n = AgogikApp.screenshotScene {
                    MarketingView(scene: n)
                } else {
                    RootView()
                }
            }
            .environmentObject(library)
            .environmentObject(share)
            .environmentObject(classes)
            .environmentObject(analysis)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var classes: ClassStore
    @State private var tab = 0
    @State private var message: String?

    var body: some View {
        TabView(selection: $tab) {
            LibraryView()
                .tabItem { Label("Pieces", systemImage: "music.note.list") }
                .tag(0)
            ClassView()
                .tabItem { Label("Class", systemImage: "person.2") }
                .tag(1)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(2)
        }
        .onOpenURL(perform: open)
        .alert("Agogik", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    func open(_ url: URL) {
        if url.isFileURL {
            receive(url)
        } else if classes.handle(url: url) {
            tab = 1
        }
    }

    /// A student's curve opened from Messages, LINE, Mail or Files.
    func receive(_ url: URL) {
        do {
            let sub = try classes.readSubmission(url)
            let piece = library.ensureStubPiece(for: sub.curve, catalogID: sub.catalogID)
            var curve = sub.curve
            curve.source = .imported
            let id = "recv-" + sub.curve.id
            let record = PerformanceRecord(id: id, pieceID: piece.id, createdAt: sub.recordedAt,
                                           label: sub.recordedAt.formatted(date: .abbreviated, time: .shortened),
                                           audioFile: nil, curve: curve, shared: nil, student: sub.student,
                                           classCode: sub.classCode)
            library.save(record)
            tab = 1
            let cls = classes.className(for: sub.classCode) ?? sub.className
            message = String(localized: "Received \(sub.student)'s performance of \(piece.displayTitle) (\(cls)).")
        } catch {
            message = String(localized: "This file could not be opened.")
        }
    }
}

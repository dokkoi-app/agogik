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
    @StateObject private var analysis = AnalysisService()
    @StateObject private var plan = TeacherPlan(demo: AgogikApp.screenshotScene != nil)

    var body: some Scene {
        WindowGroup {
            Group {
                if AgogikApp.screenshotScene == 7 {
                    PlanSheet(sample: true)
                } else if let n = AgogikApp.screenshotScene {
                    MarketingView(scene: n)
                } else {
                    RootView()
                }
            }
            .environmentObject(library)
            .environmentObject(share)
            .environmentObject(analysis)
            .environmentObject(plan)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var library: Library
    @State private var tab = 0
    @State private var path: [String] = []
    @State private var message: String?

    var body: some View {
        TabView(selection: $tab) {
            HomeView(path: $path)
                .tabItem { Label("Pieces", systemImage: "music.note.list") }
                .tag(0)
            StudentsView()
                .tabItem { Label("Students", systemImage: "person.2") }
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

    /// A lesson file opened from AirDrop, Messages, LINE, Mail or Files.
    func open(_ url: URL) {
        guard url.isFileURL else { return }
        do {
            let (piece, added) = try LessonFile.receive(url, into: library)
            tab = 0
            path = [piece.id]
            if let first = added.first(where: { !$0.isModel }) ?? added.first { library.focusTakeID = first.id }
            let who = added.compactMap(\.student).first ?? ""
            let models = added.filter(\.isModel).count, others = added.count - models
            if who.isEmpty {
                message = String(localized: "Added \(added.count) recordings to \(piece.displayTitle).")
            } else if models > 0 && others == 0 {
                message = String(localized: "\(who)'s model recording of \(piece.displayTitle) was added. Record a take to compare with it.")
            } else {
                message = String(localized: "Added \(who)'s recording of \(piece.displayTitle).")
            }
        } catch {
            message = String(localized: "This file could not be opened. It may come from an older version of Agogik.")
        }
    }
}

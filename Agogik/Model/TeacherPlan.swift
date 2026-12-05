import Foundation
import StoreKit

/// The Teacher plan: records for more than `freeStudents` students. Everything else in the app is free.
@MainActor
final class TeacherPlan: ObservableObject {
    static let productIDs = ["com.agogik.Agogik.teacher.monthly", "com.agogik.Agogik.teacher.halfyear",
                             "com.agogik.Agogik.teacher.annual"]
    static let freeStudents = 2

    @Published private(set) var products: [Product] = []
    @Published private(set) var isActive = false
    @Published private(set) var purchasing = false
    @Published var errorMessage: String?

    private var updates: Task<Void, Never>?
    private let demo: Bool

    init(demo: Bool = false) {
        self.demo = demo
        if demo { isActive = true; return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await load(); await refresh() }
    }

    func canAddStudent(count: Int) -> Bool { isActive || count < Self.freeStudents }

    func load() async {
        guard !demo else { return }
        do {
            let list = try await Product.products(for: Self.productIDs)
            products = list.sorted { Self.productIDs.firstIndex(of: $0.id)! < Self.productIDs.firstIndex(of: $1.id)! }
        } catch {
            products = []
        }
    }

    func refresh() async {
        guard !demo else { return }
        var active = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, Self.productIDs.contains(t.productID), t.revocationDate == nil { active = true }
        }
        isActive = active
    }

    func purchase(_ product: Product) async {
        purchasing = true
        defer { purchasing = false }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let t) = verification { await t.finish() }
                await refresh()
            case .pending, .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restore() async {
        purchasing = true
        defer { purchasing = false }
        do { try await AppStore.sync() } catch { errorMessage = error.localizedDescription }
        await refresh()
    }

    /// "1 month", "6 months", "1 year".
    static func period(_ p: Product) -> String {
        guard let s = p.subscription?.subscriptionPeriod else { return "" }
        switch s.unit {
        case .month: return s.value == 1 ? String(localized: "1 month") : String(localized: "\(s.value) months")
        case .year: return s.value == 1 ? String(localized: "1 year") : String(localized: "\(s.value) years")
        case .week: return String(localized: "\(s.value) weeks")
        case .day: return String(localized: "\(s.value) days")
        @unknown default: return ""
        }
    }
}

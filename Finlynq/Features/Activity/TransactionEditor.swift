import Foundation
import Observation

/// The transaction detail screen's fields, splits and server calls. Save sends only the fields that changed; a
/// transfer or investment row changes only its payee, note and tags, since its other fields belong to linked rows.
@Observable
final class TransactionEditor {
    let transaction: Transaction
    var payee: String
    var note: String
    var tags: String
    var payeeOptions: [PayeeOption]?
    var categoryId: Int?
    var accountId: Int?
    var date: Date
    var drafts: [SplitDraft] = []
    private(set) var savedDrafts: [SplitDraft] = []
    /// Other rows this year with the same payee and currency: how many, and their average size.
    private(set) var similar: (count: Int, average: Double)?
    private(set) var ruleCreated = false
    private(set) var saving = false
    var error: String?

    init(_ transaction: Transaction) {
        self.transaction = transaction
        payee = Self.shown(transaction.payee)
        note = Self.shown(transaction.note)
        tags = Self.shown(transaction.tags)
        categoryId = transaction.categoryId
        accountId = transaction.accountId
        date = transaction.day
    }

    var dirty: Bool {
        payee != Self.shown(transaction.payee) || note != Self.shown(transaction.note) || tags != Self.shown(transaction.tags)
            || (transaction.isSimple
                && (categoryId != transaction.categoryId || accountId != transaction.accountId || date != transaction.day))
    }

    var splitsDirty: Bool {
        drafts.map { [$0.categoryId ?? 0, $0.amount, $0.note] as [AnyHashable] }
            != savedDrafts.map { [$0.categoryId ?? 0, $0.amount, $0.note] as [AnyHashable] }
    }

    /// A text field's starting value. One the server sent still encrypted ("v1:...") starts empty, so it is never
    /// shown, and is sent only when something is typed over it.
    private static func shown(_ value: String?) -> String { value?.readable ?? "" }

    var kind: String {
        if transaction.isTransfer { return "Transfer" }
        if transaction.portfolioHoldingId != nil { return "Investment" }
        return transaction.amount > 0 ? "Income" : "Expense"
    }

    /// What Save sends: the id and each field that differs from the transaction.
    var input: TransactionInput {
        var input = TransactionInput(id: transaction.id)
        if payee != Self.shown(transaction.payee) { input.payee = payee }
        if note != Self.shown(transaction.note) { input.note = note }
        if tags != Self.shown(transaction.tags) { input.tags = tags }
        if transaction.isSimple {
            if categoryId != transaction.categoryId { input.categoryId = categoryId }
            if accountId != transaction.accountId { input.accountId = accountId }
            if date != transaction.day { input.date = APIDate.string(date) }
        }
        return input
    }

    /// A picked payee brings the category last used with it, only when this transaction has none.
    func fillCategory(_ option: PayeeOption, categories: [Category]) {
        guard transaction.isSimple, categoryId == nil, drafts.count < 2, let id = option.categoryId,
              categories.contains(where: { $0.id == id }) else { return }
        categoryId = id
    }

    /// The "always file this payee here" shortcut: the whole payee and the picked category.
    func rule(categories: [Category]) -> (name: String, category: Category)? {
        guard transaction.isSimple, !payee.isEmpty else { return nil }
        guard let category = categories.first(where: { $0.id == categoryId }) else { return nil }
        return (payee, category)
    }

    // MARK: Server

    /// The saved splits, and the similar-payee line.
    func loadExtras(api: APIClient) async {
        if transaction.isSimple, let parts = try? await api.splits(transactionId: transaction.id) {
            drafts = parts.map(SplitDraft.init(saved:))
            savedDrafts = drafts
        }
        if let name = transaction.payee, !name.isEmpty {
            let year = String(transaction.date.prefix(4))
            let query = TransactionQuery(search: name, startDate: "\(year)-01-01", endDate: "\(year)-12-31", limit: 500)
            if let page = try? await api.transactions(query) {
                let same = page.data.filter { $0.payee == name && $0.currency == transaction.currency && $0.isSimple }
                if same.count > 1 { similar = (same.count, same.map { abs($0.amount) }.reduce(0, +) / Double(same.count)) }
            }
        }
    }

    /// Each returns true when the server took the change, so the caller reloads its list.
    @discardableResult
    func save(api: APIClient) async -> Bool {
        let input = input
        return await run { try await api.updateTransaction(input) }
    }

    @discardableResult
    func saveSplits(api: APIClient) async -> Bool {
        if drafts.contains(where: \.unreadable) {
            error = SplitDraft.unreadableMessage
            return false
        }
        let parts = SplitDraft.inputs(drafts, total: transaction.amount)
        guard await run({ try await api.saveSplits(transactionId: transaction.id, splits: parts) }) else { return false }
        savedDrafts = drafts
        return true
    }

    @discardableResult
    func clearSplits(api: APIClient) async -> Bool {
        guard await run({ try await api.deleteSplits(transactionId: transaction.id) }) else { return false }
        drafts = []
        savedDrafts = []
        return true
    }

    @discardableResult
    func delete(api: APIClient) async -> Bool {
        await run { try await api.deleteTransaction(id: transaction.id) }
    }

    func createRule(name: String, categoryId: Int, api: APIClient) async {
        let rule = RuleInput(
            name: name, conditions: .init(all: [.init(field: "payee", op: "contains", value: .text(name))]),
            actions: [.init(kind: "set_category", categoryId: categoryId)]
        )
        do {
            try await api.createRule(rule)
            ruleCreated = true
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func run(_ work: () async throws -> some Any) async -> Bool {
        saving = true
        defer { saving = false }
        do {
            _ = try await work()
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}

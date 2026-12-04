import Foundation
import Observation

/// Bills figures and write bodies, as pure functions of the loaded data and a passed-in "today". Amounts are in the
/// display currency unless a name says otherwise.
nonisolated enum BillsModel {
    private static let calendar = Calendar(identifier: .gregorian)

    static func active(_ subscriptions: [Subscription]) -> [Subscription] { subscriptions.filter { $0.status == "active" } }

    /// The bill's amount in the display currency when the server sends it, else in its own.
    static func amount(_ subscription: Subscription) -> Double { subscription.displayAmount ?? subscription.amount }

    static func monthly(_ subscription: Subscription) -> Double {
        BudgetModel.perMonth(amount(subscription), frequency: subscription.frequency)
    }

    /// What every active bill costs a month.
    static func perMonth(_ subscriptions: [Subscription]) -> Double { active(subscriptions).reduce(0) { $0 + monthly($1) } }

    /// Every bill and unpaid loan payment due in the next 30 days, soonest first.
    static func upcoming(
        _ subscriptions: [Subscription], budget: BudgetMonth?, loanPayers: [Int: (id: Int, name: String)] = [:], today: Date
    ) -> [Bill] {
        guard let end = calendar.date(byAdding: .day, value: 30, to: today) else { return [] }
        return BudgetModel.bills(subscriptions, budget: budget, loanPayers: loanPayers, from: today, through: end)
    }

    /// What `upcoming` comes to, as Next 30 days shows it.
    static func next30Days(_ subscriptions: [Subscription], budget: BudgetMonth?, today: Date) -> Double {
        upcoming(subscriptions, budget: budget, today: today).reduce(0) { $0 + $1.amount }
    }

    /// Bills after this week through the end of the month: subscriptions and unpaid loan payments, soonest first.
    static func laterThisMonth(
        _ subscriptions: [Subscription], budget: BudgetMonth?, loanPayers: [Int: (id: Int, name: String)], today: Date
    ) -> [Bill] {
        let start = calendar.startOfDay(for: today)
        guard let weekEnd = calendar.date(byAdding: .day, value: 7, to: start),
              let monthEnd = calendar.dateInterval(of: .month, for: today)?.end else { return [] }
        return BudgetModel.bills(subscriptions, budget: budget, loanPayers: loanPayers, from: weekEnd, through: monthEnd)
            .filter { $0.date > weekEnd && $0.date < monthEnd }
    }

    /// The pane's bill: the one picked, else the active one that costs the most a month.
    static func selected(_ subscriptions: [Subscription], id: Int?) -> Subscription? {
        subscriptions.first { $0.id == id } ?? active(subscriptions).max { monthly($0) < monthly($1) }
    }

    /// A subscription's bill, by the id BudgetModel and HomeModel give it ("s12" or "s12-2026-11-10"). Loan
    /// payments have none.
    static func subscription(of bill: Bill, in subscriptions: [Subscription]) -> Subscription? {
        guard bill.id.hasPrefix("s"), let id = Int(bill.id.dropFirst().prefix { $0.isNumber }) else { return nil }
        return subscriptions.first { $0.id == id }
    }

    /// The bill's own amount when it is charged in another currency than `currency`.
    @MainActor static func native(_ subscription: Subscription?, currency: String) -> String? {
        guard let subscription, subscription.currency != currency else { return nil }
        return subscription.amount.money(subscription.currency)
    }

    /// Found payees the user doesn't track yet. Income, transfers and savings categories are left out.
    static func untracked(
        _ suggestions: [RecurringSuggestion], subscriptions: [Subscription], categories: [Category]
    ) -> [RecurringSuggestion] {
        let transfers = Set(categories.filter { $0.type != "E" || $0.group == "Savings" }.map(\.id))
        let tracked = Set(subscriptions.map { $0.displayName.lowercased() })
        return BudgetModel.untracked(suggestions, tracked: tracked, transferCategories: transfers)
    }

    /// Loans with a payment planned this month. The Mac Upcoming table lists their payments, so its totals count them.
    static func plannedLoans(_ budget: BudgetMonth?) -> [BudgetMonth.Debt] { (budget?.debt ?? []).filter { $0.planned > 0 } }

    /// The Mac's Per month: active bills plus this month's planned loan payments.
    static func perMonthWithLoans(_ subscriptions: [Subscription], budget: BudgetMonth?) -> Double {
        perMonth(subscriptions) + plannedLoans(budget).reduce(0) { $0 + $1.planned }
    }

    /// Loans with some of this month's payment still to pay.
    static func unpaidLoans(_ budget: BudgetMonth?) -> Int { (budget?.debt ?? []).filter { $0.paid < $0.planned }.count }

    // MARK: Writes

    /// Track: the suggestion as a subscription with the payee's average amount, in its own currency.
    static func trackInput(_ suggestion: RecurringSuggestion, today: Date = Fixtures.today) -> SubscriptionInput {
        SubscriptionInput(
            name: suggestion.payee, amount: abs(suggestion.avgAmount), currency: suggestion.currency, frequency: suggestion.frequency,
            categoryId: suggestion.categoryId, accountId: suggestion.accountId,
            nextDate: nextDue(suggestion.nextDate, frequency: suggestion.frequency, today: today), notes: nil
        )
    }

    /// The server's guess at the next payment, moved forward by the frequency until it is today or later, so a new
    /// bill never starts overdue.
    static func nextDue(_ next: String?, frequency: String, today: Date) -> String? {
        guard let next, let date = APIDate.parse(next) else { return next }
        let later = Calendar(identifier: .gregorian).date(byAdding: .year, value: 2, to: today) ?? today
        return BudgetModel.occurrences(next: date, frequency: frequency, from: today, through: later).first.map(APIDate.string) ?? next
    }

    /// Pause or Resume: the bill as it is, with the new status. A note the server sent still encrypted is left out, so
    /// the write never saves the ciphertext as the note.
    static func pauseInput(_ bill: Subscription, paused: Bool) -> SubscriptionInput {
        SubscriptionInput(
            name: bill.displayName, amount: bill.amount, currency: bill.currency, frequency: bill.frequency,
            categoryId: bill.categoryId, accountId: bill.accountId, nextDate: bill.nextDate, notes: bill.notes?.readable,
            status: paused ? "paused" : "active"
        )
    }
}

/// "Add bill" and "Edit bill" as the form holds them (AddBillSheet).
nonisolated struct BillDraft: Equatable {
    var name: String
    var amount: String
    var frequency: String
    var next: Date
    var accountId: Int?

    init(editing: Subscription?, today: Date) {
        name = editing?.name ?? ""
        amount = editing.map { BudgetModel.draft($0.amount) } ?? ""
        frequency = editing?.frequency ?? "monthly"
        next = editing?.nextDate.flatMap(APIDate.parse) ?? today
        accountId = editing?.accountId
    }

    /// The typed amount when it is above 0.
    var value: Double? { BudgetModel.amount(amount).flatMap { $0 > 0 ? $0 : nil } }
    var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && value != nil }

    /// The bill as the server takes it, in the paying account's currency, else the edited bill's, else `currency`. An
    /// edit keeps the bill's category and its note, unless that is still encrypted. Nil while Save is off.
    func input(accounts: [Account], editing: Subscription?, currency: String) -> SubscriptionInput? {
        guard canSave, let value else { return nil }
        let account = accounts.first { $0.id == accountId }
        return SubscriptionInput(
            name: name.trimmingCharacters(in: .whitespaces), amount: value,
            currency: account?.currency ?? editing?.currency ?? currency,
            frequency: frequency, categoryId: editing?.categoryId, accountId: accountId, nextDate: APIDate.string(next),
            notes: editing?.notes?.readable
        )
    }
}

/// Bills' Track and Not a subscription state: which suggestions are being tracked, which payees were marked on this
/// visit, and the last error of each.
@Observable
final class BillsStore {
    var tracking: Set<String> = []
    /// Payees marked not a subscription on this visit. Their rows stay with Undo until the server's list drops them.
    var marked: Set<String> = []
    var trackError: String?
    var dismissError: String?

    /// Adds the suggestion as a subscription. `saved` runs before the row stops showing its spinner.
    func track(_ suggestion: RecurringSuggestion, api: APIClient, saved: () async -> Void) async {
        tracking.insert(suggestion.id)
        defer { tracking.remove(suggestion.id) }
        do {
            try await api.createSubscription(BillsModel.trackInput(suggestion))
            await saved()
        } catch {
            trackError = error.localizedDescription
        }
    }

    /// Marks the payees not a subscription. Their rows stay, with Undo, until the page reloads without them.
    func dismiss(_ payees: [String], api: APIClient) async {
        do {
            try await api.dismissSubscriptions(payees: payees)
            marked.formUnion(payees)
        } catch {
            dismissError = error.localizedDescription
        }
    }

    func undoDismiss(_ payee: String, api: APIClient) async {
        do {
            try await api.undoSubscriptionDismissals(payees: [payee])
            unmark(payee)
        } catch {
            dismissError = error.localizedDescription
        }
    }

    /// Suggest again: undoes a mark by its id, or by name for one marked on this visit, then runs `saved` to reload
    /// the suggestions. Returns whether it worked.
    func restore(_ item: NotSubscription.Item, api: APIClient, saved: () async -> Void) async -> Bool {
        do {
            if let id = item.dismissalId {
                try await api.undoSubscriptionDismissals(ids: [id])
            } else {
                try await api.undoSubscriptionDismissals(payees: [item.payee ?? ""])
            }
            unmark(item.payee ?? "")
            await saved()
            return true
        } catch {
            dismissError = error.localizedDescription
            return false
        }
    }

    private func unmark(_ payee: String) {
        marked = marked.filter { NotSubscription.key($0) != NotSubscription.key(payee) }
    }
}

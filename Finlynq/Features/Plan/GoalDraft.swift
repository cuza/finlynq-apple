import Foundation

/// "New goal" and "Edit goal" as the form holds them (GoalEditor), and the bodies Save sends.
nonisolated struct GoalDraft: Equatable {
    var name: String
    var type: String
    var target: String
    var hasDeadline: Bool
    var deadline: Date
    var accountIds: Set<Int>
    var note: String
    /// The saved note arrived encrypted ("v1:...", which the server sends when it can't decrypt it). The field starts
    /// empty and an edit leaves the note out unless one is typed, since the server encrypts whatever note it is sent.
    private(set) var hidesNote = false
    /// "balance" or "growth".
    var mode: String
    var startDate: Date
    /// What each linked account counts, by account id. An account missing here counts in full.
    var allocations: [Int: GoalAllocation] = [:]

    /// A new goal is a savings goal with a target date a year from `today`; a growth goal starts `today`.
    init(goal: Goal?, today: Date) {
        let date = goal?.deadline.flatMap(APIDate.parse)
        name = goal?.name ?? ""
        type = goal?.type ?? "savings"
        target = goal.map { BudgetModel.draft($0.targetAmount) } ?? ""
        hasDeadline = date != nil
        deadline = date ?? Calendar(identifier: .gregorian).date(byAdding: .year, value: 1, to: today) ?? today
        accountIds = Set(goal?.accountIds ?? goal?.accountId.map { [$0] } ?? [])
        note = goal?.note?.readable ?? ""
        hidesNote = goal?.note?.readable == nil && goal?.note != nil
        mode = goal?.isGrowth == true ? "growth" : "balance"
        startDate = goal?.startDate.flatMap(APIDate.parse) ?? today
        for link in goal?.accountLinks ?? [] {
            guard let kind = link.allocationKind.flatMap({ GoalAllocation.Kind(rawValue: $0.capitalized) }),
                  let value = link.allocationValue
            else { continue }
            allocations[link.accountId] = GoalAllocation(kind: kind, value: BudgetModel.draft(value))
        }
    }

    var growth: Bool { mode == "growth" }
    /// The typed target when it is above 0.
    var amount: Double? { BudgetModel.amount(target).flatMap { $0 > 0 ? $0 : nil } }
    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    var canSave: Bool {
        !trimmedName.isEmpty && amount != nil && !accountIds.contains { allocations[$0]?.problem != nil }
    }

    /// `accountLinks` for `ids`: each account with its amount or percent, or only the account for the whole of it.
    func links(_ ids: [Int]) -> [GoalLinkInput] {
        ids.map { id in
            let allocation = allocations[id]
            return GoalLinkInput(accountId: id, allocationKind: allocation?.number == nil ? nil : allocation?.kind.rawValue.lowercased(),
                                 allocationValue: allocation?.number)
        }
    }

    /// Linked accounts in the order the account list shows them, so the first (which sets a new goal's currency) is
    /// predictable. Ids the list doesn't have (archived, or not loaded yet) come last and are kept, so saving never
    /// unlinks an account the editor didn't show.
    static func ordered(_ ids: Set<Int>, accounts: [Int]) -> [Int] {
        accounts.filter(ids.contains) + ids.subtracting(accounts).sorted()
    }

    /// A new goal: only the fields that are set. A balance goal leaves the mode out, as older servers expect.
    func input(accounts: [Int]) -> GoalInput? {
        guard canSave, let amount else { return nil }
        let ids = Self.ordered(accountIds, accounts: accounts)
        return GoalInput(
            name: trimmedName, type: type, targetAmount: amount, deadline: hasDeadline ? APIDate.string(deadline) : nil,
            accountIds: ids.isEmpty ? nil : ids, accountLinks: ids.isEmpty ? nil : links(ids), note: note.isEmpty ? nil : note,
            progressMode: growth ? mode : nil, startDate: growth ? APIDate.string(startDate) : nil
        )
    }

    /// An edit sends every field. An empty `deadline` clears the date, and a balance goal sends no start date. Each
    /// linked account goes with what it counts, so a newer server keeps the allocations.
    func update(id: Int, accounts: [Int]) -> GoalUpdate? {
        guard canSave, let amount else { return nil }
        let ids = Self.ordered(accountIds, accounts: accounts)
        return GoalUpdate(
            id: id, name: trimmedName, type: type, targetAmount: amount, deadline: hasDeadline ? APIDate.string(deadline) : "",
            accountIds: ids, accountLinks: links(ids), note: hidesNote && note.isEmpty ? nil : note,
            progressMode: mode, startDate: growth ? APIDate.string(startDate) : nil
        )
    }
}

nonisolated extension GoalModel {
    /// Mark complete, or Mark active for a completed goal.
    static func toggleCompleted(_ goal: Goal) -> GoalUpdate {
        GoalUpdate(id: goal.id, status: goal.status == "completed" ? "active" : "completed")
    }

    /// Link an account: the goal's links plus `account`, which counts in full. The others keep what they count.
    static func link(_ goal: Goal, linked: [Int], account: Int) -> GoalUpdate {
        let ids = linked + [account]
        return GoalUpdate(id: goal.id, accountIds: ids, accountLinks: links(ids, keeping: goal.accountLinks ?? []))
    }

    /// `accountLinks` for a write that links `ids`: each account with the allocation it has in `existing`, else the
    /// whole account.
    static func links(_ ids: [Int], keeping existing: [Goal.AccountLink]) -> [GoalLinkInput] {
        ids.map { id in
            let link = existing.first { $0.accountId == id && $0.allocationKind != nil }
            return GoalLinkInput(accountId: id, allocationKind: link?.allocationKind, allocationValue: link?.allocationValue)
        }
    }

    // MARK: Mac Goals

    /// A row of the Mac Goals table.
    struct TableRow: Identifiable {
        let goal: Goal
        let name: String
        let account: String
        let saved: Double
        let target: Double
        let progress: Double
        /// A month, or -1 for a goal without a target date.
        let needed: Double
        /// `distantFuture` for a goal without a target date, so those sort last.
        let deadline: Date
        let currency: String
        var id: Int { goal.id }

        /// "Completed", "No date" or "$450 a month".
        var neededText: String {
            if goal.status == "completed" { return "Completed" }
            return needed < 0 ? "No date" : "\(needed.wholeMoney(currency)) a month"
        }
    }

    static func tableRows(_ goals: [Goal], today: Date) -> [TableRow] {
        goals.map { goal in
            let amounts = amounts(goal)
            let deadline = goal.deadline.flatMap(APIDate.parse)
            let needed = deadline.map { monthlyNeeded(current: amounts.current, target: amounts.target, targetDate: $0, today: today) }
            return TableRow(goal: goal, name: goal.displayName, account: countsText(goal),
                            saved: amounts.current, target: amounts.target, progress: amounts.fraction,
                            needed: needed ?? -1, deadline: deadline ?? .distantFuture, currency: amounts.currency)
        }
    }

    /// The Mac Goals totals over the open goals, each in the goal's own figures.
    struct Totals {
        /// Money that several goals count in one account counts once.
        let saved: Double
        let toSave: Double
        /// What the goals with a target date need a month, all together.
        let needed: Double
        /// The goals with a target date.
        let dated: [Goal]
        /// The linked accounts' names, sorted.
        let accounts: [String]

        /// "No goal has a target date", "For Emergency fund" or "For 3 goals with a date".
        var neededDetail: String {
            switch dated.count {
            case 0: "No goal has a target date"
            case 1: "For \(dated[0].displayName)"
            default: "For \(dated.count) goals with a date"
            }
        }
    }

    static func totals(_ active: [Goal], today: Date) -> Totals {
        let saved = savedTotal(active)
        let toSave = active.reduce(0.0) { sum, goal in
            let amounts = amounts(goal)
            return sum + max(amounts.target - amounts.current, 0)
        }
        let dated = active.compactMap { goal in goal.deadline.flatMap(APIDate.parse).map { (goal, $0) } }
        let needed = dated.reduce(0.0) { sum, item in
            let amounts = amounts(item.0)
            return sum + monthlyNeeded(current: amounts.current, target: amounts.target, targetDate: item.1, today: today)
        }
        return Totals(saved: saved, toSave: toSave, needed: needed, dated: dated.map(\.0),
                      accounts: Array(Set(active.flatMap { $0.accounts ?? [] })).sorted())
    }

    /// What the open goals hold together. Goals that count the same money in an account (`doubleCounted`) add the
    /// largest of their counted amounts once; goals that split an account add their parts.
    static func savedTotal(_ active: [Goal]) -> Double {
        guard active.allSatisfy({ $0.accountLinks != nil }) else {
            // Older servers: every link counts the whole account, so goals linked to the same accounts count once.
            // ponytail: goals whose account sets only partly overlap still count the shared account twice.
            let pools = Dictionary(grouping: active) { accountIds($0).sorted() }.mapValues { $0.map { amounts($0).current } }
            return pools.reduce(0.0) { sum, pool in sum + (pool.key.isEmpty ? pool.value.reduce(0, +) : pool.value.max() ?? 0) }
        }
        var saved = active.reduce(0.0) { $0 + amounts($1).current }
        for account in Set(active.flatMap(accountIds)) {
            let goals = active.filter { accountIds($0).contains(account) }
            let counted = goals.compactMap { goal in
                goal.accountLinks?.first { $0.accountId == account }.map { (claims: $0.claims, amount: shown($0.countedAmount ?? 0, goal)) }
            }
            // ponytail: a debt carries no claims and a debt payoff goal's figure isn't its links' sum, so two debt
            // goals on one debt both count; compare their own figures if that comes up.
            guard goals.count > 1, counted.allSatisfy({ $0.claims != nil }), doubleCounted(account, goals) else { continue }
            saved -= counted.reduce(0) { $0 + $1.amount } - (counted.map(\.amount).max() ?? 0)
        }
        return saved
    }
}

/// How much of a linked account the goal counts: all of it, up to an amount in the goal's currency, or a percent.
/// For a growth goal the amount or percent is of the account's growth.
nonisolated struct GoalAllocation: Equatable {
    enum Kind: String, CaseIterable { case whole = "Whole", amount = "Amount", percent = "Percent" }
    var kind = Kind.whole
    var value = ""

    /// The typed value when it is valid for the kind; nil for the whole account or a value the server refuses.
    var number: Double? {
        guard kind != .whole, let value = BudgetModel.amount(value), value > 0, kind == .amount || value <= 100 else { return nil }
        return value
    }

    /// Why the value can't be saved, or nil.
    var problem: String? {
        guard kind != .whole, number == nil else { return nil }
        return kind == .percent ? "Enter a percent above 0, up to 100." : "Enter an amount above 0."
    }
}

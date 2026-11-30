import Foundation

/// A budget rule as the editor holds it (BudgetRuleEditor and MacBudgetRules boards).
nonisolated struct BudgetRuleDraft: Equatable, Identifiable {
    enum Increase: String, CaseIterable, Identifiable {
        case none, percent, amount
        var id: String { rawValue }
        var title: String { ["none": "None", "percent": "By a percent", "amount": "By an amount"][rawValue] ?? "" }
    }

    /// Nil for a new rule.
    var id: Int?
    var amount: String
    var start: String
    /// Nil for no end.
    var end: String?
    var increase = Increase.none
    var step = ""
    /// "month" or "year".
    var every = "year"
    var stepMonth = 1

    init(start: String) {
        (amount, self.start) = ("", start)
    }

    init(rule: BudgetRule) {
        (id, amount, start, end) = (rule.id, BudgetModel.draft(rule.amount), rule.startMonth, rule.endMonth)
        if let inc = rule.increase {
            increase = Increase(rawValue: inc.mode) ?? .none
            step = BudgetModel.draft(inc.value)
            (every, stepMonth) = (inc.every, inc.stepMonth ?? 1)
        }
    }

    /// What the Mac editor shows for `rule`: that rule, or a new one starting this month (or `from`, when later).
    static func editing(_ rule: BudgetRule?, from: String, current: String) -> BudgetRuleDraft {
        rule.map(BudgetRuleDraft.init(rule:)) ?? BudgetRuleDraft(start: max(from, current))
    }

    /// The draft as the server takes it, or nil when a field isn't a number or the end is before the start.
    var input: BudgetRuleInput? {
        guard let value = BudgetModel.amount(amount), value >= 0, (end ?? start) >= start else { return nil }
        var rule = BudgetRuleInput(amount: value, startMonth: start, endMonth: end)
        if increase != .none {
            guard let size = BudgetRuleModel.signed(step) else { return nil }
            if size != 0 {
                rule.increase = .init(mode: increase.rawValue, value: size, every: every, stepMonth: every == "year" ? stepMonth : nil)
            }
        }
        return rule
    }

    /// Creates or updates the rule. The server rewrites this month and later.
    @MainActor func save(_ api: APIClient, key: String) async throws {
        guard let input else { return }
        if let id { try await api.updateBudgetRule(id: id, input) } else { try await api.createBudgetRule(key: key, input) }
    }

    /// Ends a rule from `current` on: one that started earlier ends last month, one that starts now or later is deleted.
    @MainActor static func end(_ api: APIClient, id: Int, rule: BudgetRuleInput, current: String) async throws {
        if let last = BudgetRuleModel.endMonth(rule, current: current) {
            var ended = rule
            ended.endMonth = last
            try await api.updateBudgetRule(id: id, ended)
        } else {
            try await api.deleteBudgetRule(id: id)
        }
    }

    /// What to show when Save can't go ahead.
    var problem: String? {
        guard input == nil else { return nil }
        if (end ?? start) < start { return "The end month is before the start month." }
        return BudgetModel.amount(amount) == nil ? "Enter an amount of 0 or more." : "Enter the increase."
    }
}

/// A month's budget as the Budget sheet (BudgetLine boards) and the Mac Budget popover hold it: the rules plus an
/// adjustment, "only this amount", or a plain budget, and the rollover switches.
nonisolated struct BudgetLineDraft: Equatable {
    let line: BudgetMonth.Line?
    /// The plain budget, or the amount while `only` is on.
    var budget: String
    /// Typed on top of the rules: "+20" or "-20".
    var adjustment: String
    var only: Bool
    var rollover: Bool
    var carryOverspending: Bool

    init(line: BudgetMonth.Line?) {
        self.line = line
        let plan = line?.plan
        budget = line?.budgeted.map { BudgetModel.draft($0) } ?? ""
        adjustment = plan.map { $0.adjustment == 0 ? "" : ($0.adjustment > 0 ? "+" : "") + BudgetModel.draft($0.adjustment) } ?? ""
        only = plan?.override ?? false
        rollover = line?.rollover ?? false
        carryOverspending = line?.rolloverNegative != "reset"
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        (lhs.line?.key, lhs.budget, lhs.adjustment, lhs.only, lhs.rollover, lhs.carryOverspending)
            == (rhs.line?.key, rhs.budget, rhs.adjustment, rhs.only, rhs.rollover, rhs.carryOverspending)
    }

    var plan: BudgetLinePlan? { line?.plan }
    /// Rules make the month: the sheet shows them with an adjustment and "only this amount".
    var usesRules: Bool { plan?.ruleMade ?? false }
    var fromRules: Double { plan?.fromRules ?? 0 }
    var carriedIn: Double { line?.carriedIn ?? 0 }

    private var adjustmentValue: Double? {
        adjustment.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : BudgetRuleModel.signed(adjustment)
    }

    /// The month's budget as typed; nil while the text isn't a number. A plain budget left empty is 0.
    var total: Double? {
        if usesRules && !only { return adjustmentValue.map { fromRules + $0 } }
        if budget.trimmingCharacters(in: .whitespaces).isEmpty { return only ? nil : 0 }
        return BudgetModel.amount(budget).flatMap { $0 >= 0 ? $0 : nil }
    }

    /// The month's budget as typed plus the money carried in: what the month can spend.
    var available: Double { (total ?? 0) + carriedIn }

    /// What to show when Save can't go ahead.
    var problem: String? {
        guard total == nil else { return nil }
        if usesRules && !only { return "Enter an amount, with a minus sign to take some off." }
        return only ? "Enter the amount to use this month." : "Enter 0 or more, or leave it empty for no budget."
    }

    /// The budget write Save makes, or nil when nothing changed.
    enum Write: Equatable {
        case adjust(BudgetAdjustment)
        case line(Double?)
    }

    var write: Write? {
        guard let total else { return nil }
        if usesRules, let plan {
            if only { return plan.override && total == line?.budgeted ? nil : .adjust(.only(total)) }
            let adjustment = total - fromRules
            return !plan.override && abs(adjustment - plan.adjustment) < 0.005 ? nil : .adjust(.adjust(adjustment, stopOnly: plan.override))
        }
        let amount: Double? = budget.trimmingCharacters(in: .whitespaces).isEmpty ? nil : total
        return amount == line?.budgeted ? nil : .line(amount)
    }

    /// Saves the budget and the switches that changed.
    @MainActor func save(_ api: APIClient, categoryId: Int, month: String) async throws {
        switch write {
        case let .adjust(change): try await api.adjustBudget(key: "c:\(categoryId)", month: month, change)
        case let .line(amount): try await api.setBudget(categoryId: categoryId, month: month, amount: amount)
        case nil: break
        }
        let rolls = rollover != (line?.rollover ?? false)
        let carries = carryOverspending != (line?.rolloverNegative != "reset")
        if rolls || (rollover && carries) {
            try await api.setBudgetRollover(categoryId: categoryId, month: month, rollover: rolls ? rollover : nil,
                                            carryOverspending: rollover && carries ? carryOverspending : nil)
        }
    }
}

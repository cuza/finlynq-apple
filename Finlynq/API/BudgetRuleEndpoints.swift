import Foundation

// Budget rules, adjustments and rollover (server src/app/api/budgets/{rules,adjust,settings}). Every reply is
// enveloped. Amounts are in the display currency.

/// A rule with the line's key (create) or the rule's id (update). Nil fields are left out.
private nonisolated struct RuleBody: Encodable {
    var key: String?
    var id: Int?
    let amount: Double
    let startMonth: String
    let endMonth: String?
    let increase: BudgetRuleIncrease?

    init(key: String? = nil, id: Int? = nil, rule: BudgetRuleInput) {
        (self.key, self.id) = (key, id)
        (amount, startMonth, endMonth, increase) = (rule.amount, rule.startMonth, rule.endMonth, rule.increase)
    }
}

extension APIClient {
    func budgetRules(key: String, month: String) async throws -> BudgetRulesView {
        try await getEnveloped("/api/budgets/rules", query: ["key": key, "month": month])
    }

    /// Rewrites the line's open months; months that have ended keep their budgets.
    func createBudgetRule(key: String, _ input: BudgetRuleInput) async throws {
        try await send("POST", "/api/budgets/rules", body: RuleBody(key: key, rule: input))
    }

    /// Replaces every field; a field left out (no end, no increase) is cleared.
    func updateBudgetRule(id: Int, _ input: BudgetRuleInput) async throws {
        try await send("PUT", "/api/budgets/rules", body: RuleBody(id: id, rule: input))
    }

    func deleteBudgetRule(id: Int) async throws {
        try await send("DELETE", "/api/budgets/rules", query: ["id": String(id)])
    }

    /// The server refuses a month that has ended; its budget is typed with `setBudget` instead.
    func adjustBudget(key: String, month: String, _ change: BudgetAdjustment) async throws {
        var body: [String: Any] = ["key": key, "month": month]
        switch change {
        case let .adjust(amount, stopOnly):
            body["adjustment"] = amount
            if stopOnly { body["override"] = NSNull() }
        case let .only(amount):
            body["override"] = amount
        }
        // `query:` picks the raw Data overload; without it Data is encoded again as an Encodable.
        try await send("PUT", "/api/budgets/adjust", query: [:], body: try JSONSerialization.data(withJSONObject: body))
    }

    /// Rollover from `month` on; earlier months keep theirs. Nil leaves a setting as it is.
    func setBudgetRollover(categoryId: Int, month: String, rollover: Bool?, carryOverspending: Bool?) async throws {
        struct Target: Encodable { let categoryId: Int }
        struct Body: Encodable {
            let target: Target
            let month: String
            let rollover: Bool?
            let rolloverNegative: String?
        }
        let negative = carryOverspending.map { $0 ? "carry" : "reset" }
        try await send("PUT", "/api/budgets/settings",
                       body: Body(target: .init(categoryId: categoryId), month: month, rollover: rollover, rolloverNegative: negative))
    }
}

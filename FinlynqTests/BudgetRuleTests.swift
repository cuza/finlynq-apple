import Foundation
import Testing
@testable import Finlynq

struct BudgetRuleTests {
    private let money: (Double) -> String = { "$\(Int($0.rounded()))" }

    private func rule(_ amount: Double, _ start: String, _ end: String? = nil, increase: BudgetRuleIncrease? = nil) -> BudgetRuleInput {
        BudgetRuleInput(amount: amount, startMonth: start, endMonth: end, increase: increase)
    }

    private let yearly = BudgetRuleIncrease(mode: "percent", value: 3, every: "year", stepMonth: 1)

    @Test func summaryText() {
        #expect(BudgetRuleModel.summary(rule(400, "2026-01", increase: yearly), money: money) == "$400 a month, +3% every January")
        #expect(BudgetRuleModel.summary(rule(400, "2026-01"), money: money) == "$400 a month")
        let monthly = BudgetRuleIncrease(mode: "amount", value: -25, every: "month")
        #expect(BudgetRuleModel.increaseText(monthly, money: money) == "\u{2212}$25 every month")
        #expect(BudgetRuleModel.increaseText(.init(mode: "percent", value: 2.5, every: "year", stepMonth: 4), money: money)
            == "+2.5% every April")
        #expect(BudgetRuleModel.increaseText(.init(mode: "percent", value: 0, every: "year"), money: money).isEmpty)
    }

    @Test func rangeText() {
        #expect(BudgetRuleModel.range(rule(400, "2026-01")) == "From Jan 2026 \u{00B7} no end")
        #expect(BudgetRuleModel.range(rule(100, "2026-12", "2026-12")) == "Dec 2026 only")
        #expect(BudgetRuleModel.range(rule(350, "2025-01", "2025-12")) == "Jan 2025 to Dec 2025")
    }

    /// Same steps as the server's `increaseSteps`: never in the start month, then once each time the step month comes round.
    @Test func yearlySteps() {
        let jan = rule(400, "2026-01", increase: yearly)
        #expect(BudgetRuleModel.amount(jan, in: "2026-11") == 400)
        #expect(BudgetRuleModel.amount(jan, in: "2027-01") == 412)
        #expect(BudgetRuleModel.amount(jan, in: "2028-01") == 424.36)
        #expect(BudgetRuleModel.amount(jan, in: "2025-12") == nil)
        let march = rule(400, "2026-03", increase: yearly)
        #expect(BudgetRuleModel.steps(march, in: "2026-12") == 0)
        #expect(BudgetRuleModel.steps(march, in: "2027-01") == 1)
        #expect(BudgetRuleModel.steps(march, in: "2028-02") == 2)
    }

    @Test func monthlyStepsStopAtZero() {
        let monthly = rule(100, "2026-01", increase: .init(mode: "amount", value: -40, every: "month"))
        #expect(BudgetRuleModel.amount(monthly, in: "2026-02") == 60)
        #expect(BudgetRuleModel.amount(monthly, in: "2026-04") == 0)
        let ended = rule(100, "2026-01", "2026-03")
        #expect(BudgetRuleModel.amount(ended, in: "2026-04") == nil)
        #expect(BudgetRuleModel.hasEnded(ended, current: "2026-04"))
    }

    @Test func editorPreview() {
        let since2025 = rule(400, "2025-01", increase: yearly)
        #expect(BudgetRuleModel.preview(since2025, current: "2026-11", money: money) == "$412 now, $424 from January 2027.")
        #expect(BudgetRuleModel.preview(rule(100, "2026-12", "2026-12"), current: "2026-11", money: money) == "Starts December 2026.")
        #expect(BudgetRuleModel.macPreview(since2025, current: "2026-11", money: money) == "Nov 2026: $412. Next January: $424.")
        #expect(BudgetRuleModel.stepTag([since2025], month: "2027-01", money: money) == "+3%")
        #expect(BudgetRuleModel.stepTag([since2025], month: "2027-02", money: money) == nil)
    }

    @Test func endingARule() {
        #expect(BudgetRuleModel.endMonth(rule(400, "2026-01"), current: "2026-11") == "2026-10")
        #expect(BudgetRuleModel.endMonth(rule(400, "2026-11"), current: "2026-11") == nil)
        #expect(BudgetRuleModel.shift("2026-01", by: -1) == "2025-12")
        #expect(BudgetRuleModel.monthsAfter("2025-11", "2026-02") == 3)
    }

    @Test func signedAmounts() {
        #expect(BudgetRuleModel.signed("+20") == 20)
        #expect(BudgetRuleModel.signed("-20") == -20)
        #expect(BudgetRuleModel.signed("\u{2212}20") == -20)
        #expect(BudgetRuleModel.signed("abc") == nil)
    }

    @Test func ruleDraft() {
        var draft = BudgetRuleDraft(start: "2026-11")
        draft.amount = "400"
        draft.increase = .percent
        draft.step = "3"
        #expect(draft.input == rule(400, "2026-11", increase: yearly))
        draft.every = "month"
        #expect(draft.input?.increase == .init(mode: "percent", value: 3, every: "month"))
        draft.end = "2026-10"
        #expect(draft.input == nil && draft.problem == "The end month is before the start month.")
    }

    @Test func theMacEditorStartsANewRuleThisMonthOrLater() throws {
        #expect(BudgetRuleDraft.editing(nil, from: "2026-10", current: "2026-11").start == "2026-11")
        #expect(BudgetRuleDraft.editing(nil, from: "2027-01", current: "2026-11").start == "2027-01")
        let saved = try JSONDecoder().decode(BudgetRule.self, from: Data(#"""
        {"id":41,"key":"c:8486","amount":400,"currency":"USD","startMonth":"2026-01","endMonth":"2026-12",\#
        "increase":{"mode":"percent","value":3,"every":"year","stepMonth":1},"fromMonthAmount":400}
        """#.utf8))
        let draft = BudgetRuleDraft.editing(saved, from: "2026-10", current: "2026-11")
        #expect(draft.id == 41 && draft.start == "2026-01" && draft.end == "2026-12" && draft.increase == .percent)
        #expect(BudgetRuleModel.listRange(saved.input) == "Jan 2026 to Dec 2026")
        #expect(BudgetRuleModel.listRange(rule(400, "2026-03")) == "from Mar 2026")
    }

    @Test func previewsNameTheNextChange() {
        let monthly = rule(400, "2026-11", increase: .init(mode: "amount", value: 25, every: "month"))
        #expect(BudgetRuleModel.preview(monthly, current: "2026-11", money: money) == "$400 now, $425 from December 2026.")
        #expect(BudgetRuleModel.macPreview(monthly, current: "2026-11", money: money) == "Nov 2026: $400. Next December: $425.")
        // A rule that starts later steps a year after its start, more than a year from now: the change names its year.
        let june = rule(400, "2027-06", increase: .init(mode: "percent", value: 3, every: "year", stepMonth: 6))
        #expect(BudgetRuleModel.macPreview(june, current: "2026-11", money: money) == "Starts June 2027. June 2028: $412.")
        // No increase, no change to name; an ended rule says so.
        #expect(BudgetRuleModel.preview(rule(400, "2026-01"), current: "2026-11", money: money) == "$400 now.")
        #expect(BudgetRuleModel.macPreview(rule(400, "2025-01", "2025-12"), current: "2026-11", money: money) == "Ended December 2025.")
    }

    // MARK: The month's budget

    private func line(budgeted: Double?, carried: Double? = nil, plan: String = "null") throws -> BudgetMonth.Line {
        let json = """
        {"key":"c:8487","name":"Dining","budgeted":\(budgeted.map { "\($0)" } ?? "null"),"actual":384,"left":null,\
        "carriedIn":\(carried.map { "\($0)" } ?? "null"),"rollover":\(carried != nil),"status":"ok","plan":\(plan)}
        """
        return try JSONDecoder().decode(BudgetMonth.Line.self, from: Data(json.utf8))
    }

    private let rulePlan = #"{"ruleCount":1,"fromRules":412,"adjustment":20,"override":false,"open":true}"#

    @Test func adjustmentOnTopOfTheRules() throws {
        var draft = BudgetLineDraft(line: try line(budgeted: 432, carried: 24, plan: rulePlan))
        #expect(draft.usesRules && draft.adjustment == "+20" && draft.total == 432 && draft.write == nil)
        draft.adjustment = "-12"
        #expect(draft.total == 400 && draft.write == .adjust(.adjust(-12, stopOnly: false)))
        draft.adjustment = "x"
        #expect(draft.total == nil && draft.problem != nil && draft.write == nil)
    }

    @Test func onlyThisAmount() throws {
        var draft = BudgetLineDraft(line: try line(budgeted: 432, plan: rulePlan))
        draft.only = true
        draft.budget = "500"
        #expect(draft.total == 500 && draft.write == .adjust(.only(500)))
        let only = #"{"ruleCount":1,"fromRules":412,"adjustment":0,"override":true,"open":true}"#
        var back = BudgetLineDraft(line: try line(budgeted: 500, plan: only))
        #expect(back.only && back.write == nil)
        back.only = false
        #expect(back.total == 412 && back.write == .adjust(.adjust(0, stopOnly: true)))
    }

    @Test func plainBudget() throws {
        var draft = BudgetLineDraft(line: try line(budgeted: nil))
        #expect(!draft.usesRules && draft.write == nil)
        draft.budget = "250"
        #expect(draft.write == .line(250))
        var clear = BudgetLineDraft(line: try line(budgeted: 300))
        clear.budget = ""
        #expect(clear.total == 0 && clear.write == .line(nil))
        // A month that has ended is a plain value even with rules.
        let closed = #"{"ruleCount":1,"fromRules":null,"adjustment":0,"override":false,"open":false}"#
        #expect(!BudgetLineDraft(line: try line(budgeted: 300, plan: closed)).usesRules)
    }

    @Test func carriedSentence() {
        let sentence = BudgetLineData.carriedSentence(24, total: 432, month: "2026-11", currency: "USD")
        #expect(sentence == "Plus \(24.0.wholeMoney("USD")) carried in from October, so \(456.0.wholeMoney("USD")) to spend.")
        #expect(BudgetLineData.carriedSentence(0, total: 432, month: "2026-11", currency: "USD") == nil)
    }
}

extension APIClientTests {
    /// The bodies the rule and adjustment calls send. Nested to share `APIClientTests`' serialized run.
    struct BudgetRuleEndpointsTests {
        private func client() -> APIClient {
            StubProtocol.statuses = []
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = [:]
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private func json(_ index: Int) -> [String: Any] {
            (StubProtocol.sent[index].body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }

        @Test func adjustSendsNullToStopOnlyThisAmount() async throws {
            let api = client()
            try await api.adjustBudget(key: "c:8486", month: "2026-11", .adjust(-12, stopOnly: true))
            try await api.adjustBudget(key: "c:8486", month: "2026-11", .only(500))
            #expect(StubProtocol.sent[0].url == "https://example.test/api/budgets/adjust")
            #expect(json(0)["adjustment"] as? Double == -12 && json(0)["override"] is NSNull)
            #expect(json(1)["override"] as? Double == 500 && json(1)["adjustment"] == nil)
        }

        @Test func ruleWrites() async throws {
            let api = client()
            let increase = BudgetRuleIncrease(mode: "percent", value: 3, every: "year", stepMonth: 1)
            let input = BudgetRuleInput(amount: 400, startMonth: "2026-11", increase: increase)
            try await api.createBudgetRule(key: "c:8486", input)
            try await api.updateBudgetRule(id: 41, input)
            try await api.deleteBudgetRule(id: 41)
            try await api.setBudgetRollover(categoryId: 8486, month: "2026-11", rollover: true, carryOverspending: nil)
            #expect(json(0)["key"] as? String == "c:8486" && json(0)["amount"] as? Double == 400 && json(0)["endMonth"] == nil)
            #expect(json(1)["id"] as? Int == 41 && (json(1)["increase"] as? [String: Any])?["stepMonth"] as? Int == 1)
            #expect(StubProtocol.sent[2].url == "https://example.test/api/budgets/rules?id=41" && StubProtocol.sent[2].method == "DELETE")
            #expect((json(3)["target"] as? [String: Any])?["categoryId"] as? Int == 8486 && json(3)["rolloverNegative"] == nil)
        }

        @MainActor @Test func savingADraftCreatesOrUpdates() async throws {
            let api = client()
            var draft = BudgetRuleDraft(start: "2026-11")
            draft.amount = "400"
            try await draft.save(api, key: "c:8486")
            draft.id = 41
            try await draft.save(api, key: "c:8486")
            draft.amount = "x"
            try await draft.save(api, key: "c:8486")
            #expect(StubProtocol.sent.map(\.method) == ["POST", "PUT"])
            #expect(json(0)["key"] as? String == "c:8486" && json(0)["amount"] as? Double == 400)
            #expect(json(1)["id"] as? Int == 41 && json(1)["startMonth"] as? String == "2026-11")
        }

        @MainActor @Test func endingARuleKeepsTheMonthsThatEnded() async throws {
            let api = client()
            let since = BudgetRuleInput(amount: 400, startMonth: "2026-01")
            try await BudgetRuleDraft.end(api, id: 41, rule: since, current: "2026-11")
            try await BudgetRuleDraft.end(api, id: 42, rule: BudgetRuleInput(amount: 400, startMonth: "2026-11"), current: "2026-11")
            #expect(StubProtocol.sent[0].method == "PUT" && json(0)["id"] as? Int == 41 && json(0)["endMonth"] as? String == "2026-10")
            #expect(StubProtocol.sent[1].method == "DELETE" && StubProtocol.sent[1].url == "https://example.test/api/budgets/rules?id=42")
        }

        @MainActor @Test func theBudgetSheetSendsTheBudgetAndOnlyTheSwitchesThatChanged() async throws {
            let api = client()
            let line = try JSONDecoder().decode(BudgetMonth.Line.self, from: Data(#"""
            {"key":"c:8486","name":"Groceries","budgeted":300,"actual":0,"left":null,"rollover":false,"status":"ok"}
            """#.utf8))
            var draft = BudgetLineDraft(line: line)
            draft.budget = "350"
            draft.rollover = true
            try await draft.save(api, categoryId: 8486, month: "2026-11")
            #expect(StubProtocol.sent.count == 2)
            #expect(json(0)["amount"] as? Double == 350)
            // Rollover turned on, and carrying overspending is the default, so it isn't sent.
            #expect(json(1)["rollover"] as? Bool == true && json(1)["rolloverNegative"] == nil)
            StubProtocol.sent = []
            try await BudgetLineDraft(line: line).save(api, categoryId: 8486, month: "2026-11")
            #expect(StubProtocol.sent.isEmpty)
        }
    }
}

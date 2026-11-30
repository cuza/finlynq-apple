#if os(macOS)
import Foundation
import Testing
@testable import Finlynq

/// The Mac rule editor's draft: what its edits do and what a save sends. Nested in `APIClientTests` so it shares that
/// suite's serialized run of `StubProtocol`.
extension APIClientTests {
    struct RulesTests {
        private func client() -> APIClient {
            StubProtocol.statuses = []
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = [:]
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private var body: [String: Any] {
            (StubProtocol.sent.last?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }

        private var conditions: [[String: Any]] {
            ((body["conditions"] as? [String: Any])?["all"] as? [[String: Any]]) ?? []
        }

        private var actions: [[String: Any]] { (body["actions"] as? [[String: Any]]) ?? [] }

        private func rule(_ json: String) throws -> Rule {
            try JSONDecoder().decode(Rule.self, from: Data(json.utf8))
        }

        @Test func aNewRulePostsWithoutAnId() async throws {
            let api = client()
            var draft = RuleDraft()
            draft.name = "  Coffee "
            draft.priority = 40
            draft.setText(0, "Cafe")
            draft.actions[0].categoryId = 7
            #expect(draft.isComplete)
            try await draft.save(api)
            #expect(StubProtocol.sent.last?.method == "POST")
            #expect(StubProtocol.sent.last?.url == "https://example.test/api/rules")
            #expect(body["id"] == nil)
            #expect(body["name"] as? String == "Coffee")
            #expect(body["priority"] as? Int == 40)
            #expect(body["isActive"] as? Bool == true)
            #expect(conditions.first as NSDictionary? == ["field": "payee", "op": "contains", "value": "Cafe"])
            #expect(actions.first as NSDictionary? == ["kind": "set_category", "categoryId": 7])
        }

        @Test func anEditPutsWithTheIdAndKeepsWhatTheEditorCantChange() async throws {
            let api = client()
            let saved = try rule("""
            {"id":42,"name":"Rent","isActive":false,"priority":5,
             "conditions":{"all":[{"field":"date","op":"after","value":"2026-01-01"},
                                  {"field":"amount","op":"between","min":1000,"max":2500}]},
             "actions":[{"kind":"set_portfolio_holding","holdingId":9},{"kind":"rename_payee","to":"Landlord"}]}
            """)
            let draft = RuleDraft(saved)
            try await draft.save(api)
            #expect(StubProtocol.sent.last?.method == "PUT")
            #expect(body["id"] as? Int == 42)
            #expect(body["isActive"] as? Bool == false)
            #expect(conditions.count == 2)
            #expect(conditions[0] as NSDictionary == ["field": "date", "op": "after", "value": "2026-01-01"])
            #expect(conditions[1] as NSDictionary == ["field": "amount", "op": "between", "min": 1000, "max": 2500])
            #expect(actions[0] as NSDictionary == ["kind": "set_portfolio_holding", "holdingId": 9])
            #expect(actions[1] as NSDictionary == ["kind": "rename_payee", "to": "Landlord"])
        }

        @Test func numbersAndAccountsGoOutAsTheirOwnTypes() async throws {
            let api = client()
            var draft = RuleDraft()
            draft.name = "Big transfers"
            draft.setField(0, to: "amount")
            draft.setNumber(0, 250.5)
            draft.conditions.append(RuleCondition(field: "payee", op: "contains", value: .text("")))
            draft.setField(1, to: "account")
            draft.conditions[1].accountId = 4101
            draft.actions = [RuleAction(kind: "set_account", accountId: 4100), RuleAction(kind: "set_tags", tags: "big, review")]
            #expect(draft.isComplete)
            try await draft.save(api)
            #expect(conditions[0] as NSDictionary == ["field": "amount", "op": "gt", "value": 250.5])
            #expect(conditions[1] as NSDictionary == ["field": "account", "op": "is", "accountId": 4101])
            #expect(actions[0] as NSDictionary == ["kind": "set_account", "accountId": 4100])
            #expect(actions[1] as NSDictionary == ["kind": "set_tags", "tags": "big, review"])
        }

        @Test func changingTheFieldResetsTheTestAndValue() {
            var draft = RuleDraft()
            draft.setText(0, "Metro")
            draft.setField(0, to: "amount")
            #expect(draft.conditions[0] == RuleCondition(field: "amount", op: "gt", value: nil))
            #expect(draft.number(at: 0) == nil)
            draft.setNumber(0, 12)
            #expect(draft.number(at: 0) == 12)
            #expect(draft.text(at: 0) == "")
            draft.setField(0, to: "currency")
            #expect(draft.conditions[0] == RuleCondition(field: "currency", op: "is", value: .text("")))
            draft.setText(0, "cad")
            #expect(draft.text(at: 0) == "CAD", "currency codes are saved in capitals")
            draft.setField(0, to: "note")
            draft.setText(0, "cad")
            #expect(draft.text(at: 0) == "cad", "other text keeps its case")
            #expect(RuleDraft.ops(for: "account").map(\.0) == ["is", "is_not"])
        }

        @Test func incompleteDraftsCantBeSaved() {
            var draft = RuleDraft()
            draft.setText(0, "Cafe")
            draft.actions[0].categoryId = 7
            draft.name = "   "
            #expect(!draft.isComplete, "a blank name")
            draft.name = "Coffee"
            #expect(draft.isComplete)

            var between = draft
            between.setField(0, to: "amount")
            between.conditions[0].op = "between"
            between.conditions[0].min = 10
            #expect(!between.isComplete, "a range needs both ends")
            between.conditions[0].max = 20
            #expect(between.isComplete)

            var noCategory = draft
            noCategory.actions[0].categoryId = nil
            #expect(!noCategory.isComplete)
            var noRename = draft
            noRename.actions = [RuleAction(kind: "rename_payee", to: "")]
            #expect(!noRename.isComplete)
            var noAccount = draft
            noAccount.setField(0, to: "account")
            #expect(!noAccount.isComplete)
            var noConditions = draft
            noConditions.conditions = []
            #expect(!noConditions.isComplete)
        }
    }
}
#endif

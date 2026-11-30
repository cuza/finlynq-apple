import Foundation
import Testing
@testable import Finlynq

/// What the transaction detail screen shows and sends: Save puts only the fields that changed, a transfer only its
/// text fields, splits carry the parent's sign, and a picked payee fills only an empty category. Nested in
/// `APIClientTests` so it shares that suite's serialized run (the URLProtocol stub is global).
extension APIClientTests {
    struct TransactionDetailTests {
        private func client(_ routes: [String: String] = [:], statuses: [Int] = []) -> APIClient {
            StubProtocol.statuses = statuses
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = routes.mapValues { Data($0.utf8) }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        /// The Pai Northern fixture row, with `changes` laid over it (NSNull for null).
        static func row(_ changes: [String: Any] = [:]) throws -> Finlynq.Transaction {
            var fields: [String: Any] = [
                "id": 291947, "date": "2026-11-04", "accountId": 4103, "accountName": "Visa Rewards", "categoryId": 8487,
                "categoryName": "Dining", "categoryType": "E", "currency": "USD", "amount": -38.26, "payee": "Pai Northern",
                "note": "", "tags": ""
            ]
            fields.merge(changes) { $1 }
            return try JSONDecoder().decode(Finlynq.Transaction.self, from: JSONSerialization.data(withJSONObject: fields))
        }

        private static var categories: [Finlynq.Category] {
            // swiftlint:disable:next force_try
            try! JSONDecoder().decode([Finlynq.Category].self, from: Fixtures.data(for: "/api/categories")!)
        }

        private func body(_ method: String, _ path: String) throws -> [String: Any] {
            let sent = try #require(StubProtocol.sent.first { $0.method == method && $0.path == path })
            return try #require(JSONSerialization.jsonObject(with: sent.body ?? Data()) as? [String: Any])
        }

        private func json(_ input: TransactionInput) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        }

        @Test func anUntouchedFormIsCleanAndSendsOnlyTheId() throws {
            let editor = TransactionEditor(try Self.row())
            #expect(!editor.dirty)
            #expect(try json(editor.input).keys.sorted() == ["id"])
            #expect(editor.kind == "Expense")
        }

        @Test func saveSendsOnlyTheChangedFields() async throws {
            let editor = TransactionEditor(try Self.row())
            editor.note = "Team lunch"
            editor.categoryId = 8486
            #expect(editor.dirty)
            let api = client()
            #expect(await editor.save(api: api))
            let sent = try body("PUT", "/api/transactions")
            #expect(sent.keys.sorted() == ["categoryId", "id", "note"])
            #expect(sent["id"] as? Int == 291947)
            #expect(sent["note"] as? String == "Team lunch")
            #expect(sent["categoryId"] as? Int == 8486)
            #expect(editor.error == nil)
        }

        /// The server sends a payee, note or tags it can't decrypt as stored, and encrypts whatever it is sent.
        @MainActor
        @Test func anEncryptedNoteIsHiddenAndNeverSentBack() async throws {
            let server = FixtureServer(set: "heavy")
            let api = APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: server)
            let rows = try await api.transactions(TransactionQuery(limit: 1000)).data
            let row = try #require(rows.first { $0.note?.hasPrefix("v1:") == true })
            let editor = TransactionEditor(row)
            #expect(editor.note == "" && !editor.dirty)
            editor.categoryId = try #require(Self.categories.first { $0.id != row.categoryId }).id
            #expect(await editor.save(api: api))
            let write = try #require(server.writes.last)
            #expect(write.method == "PUT" && write.path == "/api/transactions")
            #expect(!write.body.contains("v1:") && !write.body.contains("\"note\""), "\(write.body)")
        }

        @Test func aNewDateAndAccountGoAsTheDayAndId() throws {
            let editor = TransactionEditor(try Self.row())
            editor.date = try #require(APIDate.parse("2026-11-06"))
            editor.accountId = 4100
            let sent = try json(editor.input)
            #expect(sent["date"] as? String == "2026-11-06")
            #expect(sent["accountId"] as? Int == 4100)
        }

        /// A transfer's category, account and date belong to its linked rows, so only text fields are sent.
        @Test func aTransferSendsOnlyItsTextFields() throws {
            let editor = TransactionEditor(try Self.row(["linkId": "t1", "payee": "", "note": "Transfer to Savings"]))
            #expect(editor.kind == "Transfer")
            editor.categoryId = 8486
            editor.accountId = 4100
            editor.date = try #require(APIDate.parse("2026-11-06"))
            #expect(!editor.dirty, "fields a transfer can't change don't count")
            editor.tags = "rent"
            #expect(try json(editor.input).keys.sorted() == ["id", "tags"])
        }

        @Test func aFailedSaveKeepsItsMessage() async throws {
            let editor = TransactionEditor(try Self.row())
            editor.payee = "Pai"
            #expect(await editor.save(api: client(statuses: [500])) == false)
            #expect(editor.error != nil)
            #expect(!editor.saving)
        }

        @Test func splitsCarryTheParentSignAndClearingDeletesThem() async throws {
            let editor = TransactionEditor(try Self.row())
            editor.drafts = [SplitDraft(categoryId: 8487, amount: 30, note: "food"), SplitDraft(categoryId: 8490, amount: 8.26)]
            #expect(editor.splitsDirty)
            let api = client()
            #expect(await editor.saveSplits(api: api))
            let sent = try body("POST", "/api/transactions/splits")
            #expect(sent["transactionId"] as? Int == 291947)
            let parts = try #require(sent["splits"] as? [[String: Any]])
            #expect(parts.map { $0["amount"] as? Double } == [-30, -8.26])
            #expect(parts.map { $0["note"] as? String } == ["food", nil], "an empty note is left out")
            #expect(!editor.splitsDirty, "saved")

            #expect(await editor.clearSplits(api: api))
            #expect(StubProtocol.sent.last?.method == "DELETE")
            #expect(StubProtocol.sent.last?.url == "https://example.test/api/transactions/splits?transactionId=291947")
            #expect(editor.drafts.isEmpty)
            #expect(!editor.splitsDirty)
        }

        /// Saving replaces every split, so each one's description and tags go back as loaded; a description shown
        /// in the note field stays a description. A split with text this device can't read blocks the save.
        @Test func splitsKeepTheirDescriptionAndTags() async throws {
            let splits = #"[{"id":1,"categoryId":8487,"amount":-30,"note":"food","tags":"trip"},"#
                + #"{"id":2,"categoryId":8490,"amount":-8.26,"description":"drinks"}]"#
            let editor = TransactionEditor(try Self.row())
            let api = client(["GET /api/transactions/splits": splits, "GET /api/transactions": #"{"data":[],"total":0}"#])
            await editor.loadExtras(api: api)
            editor.drafts[0].amount = 29
            editor.drafts[1].amount = 9.26
            #expect(await editor.saveSplits(api: api))
            let parts = try #require(try body("POST", "/api/transactions/splits")["splits"] as? [[String: Any]])
            #expect(parts.map { $0["tags"] as? String } == ["trip", nil])
            #expect(parts.map { $0["description"] as? String } == [nil, "drinks"])
            #expect(parts.map { $0["note"] as? String } == ["food", nil], "the description isn't copied into the note")

            let locked = TransactionEditor(try Self.row())
            locked.drafts = [SplitDraft(saved: try JSONDecoder().decode(Split.self, from: Data(
                #"{"id":3,"categoryId":8487,"amount":-38.26,"note":"v1:abc:def:ghi"}"#.utf8)))]
            #expect(locked.drafts[0].note.isEmpty, "encrypted text isn't shown")
            let before = StubProtocol.sent.count
            #expect(!(await locked.saveSplits(api: api)))
            #expect(StubProtocol.sent.count == before, "nothing is sent")
            #expect(locked.error == SplitDraft.unreadableMessage)
        }

        /// Saved splits load as drafts (amounts as magnitudes, the description when there is no note), and other
        /// rows with this payee this year give the "similar" line.
        @Test func loadShowsSavedSplitsAndSimilarRows() async throws {
            let splits = #"[{"id":1,"categoryId":8487,"amount":-30,"note":"food"},{"id":2,"categoryId":8490,"amount":-8.26,"#
                + #""description":"drinks"}]"#
            let rows = [Self.similarRow(1, -38.26), Self.similarRow(2, -21.74), Self.similarRow(3, -99, payee: "Other")]
            let similar = #"{"data":["# + rows.joined(separator: ",") + #"],"total":3}"#
            let editor = TransactionEditor(try Self.row())
            await editor.loadExtras(api: client(["GET /api/transactions/splits": splits, "GET /api/transactions": similar]))
            #expect(editor.drafts.map(\.amount) == [30, 8.26])
            #expect(editor.drafts.map(\.note) == ["food", "drinks"])
            #expect(!editor.splitsDirty)
            #expect(editor.similar?.count == 2)
            #expect(abs((editor.similar?.average ?? 0) - 30) < 0.001)
            let search = try #require(StubProtocol.sent.first { $0.path == "/api/transactions" })
            #expect(search.url.contains("search=Pai%20Northern"))
            #expect(search.url.contains("startDate=2026-01-01"))
        }

        private static func similarRow(_ id: Int, _ amount: Double, payee: String = "Pai Northern") -> String {
            #"{"id":\#(id),"date":"2026-11-0\#(id)","currency":"USD","amount":\#(amount),"payee":"\#(payee)"}"#
        }

        @Test func aPickedPayeeFillsOnlyAnEmptyCategory() throws {
            let groceries = PayeeOption(id: 1, name: "Loblaws", count: 4, categoryId: 8486)
            let empty = TransactionEditor(try Self.row(["categoryId": NSNull(), "categoryName": NSNull()]))
            empty.fillCategory(groceries, categories: Self.categories)
            #expect(empty.categoryId == 8486)

            let filled = TransactionEditor(try Self.row())
            filled.fillCategory(groceries, categories: Self.categories)
            #expect(filled.categoryId == 8487, "the user's category stays")

            let unknown = TransactionEditor(try Self.row(["categoryId": NSNull()]))
            unknown.fillCategory(PayeeOption(id: 2, name: "Gone", count: 1, categoryId: 1), categories: Self.categories)
            #expect(unknown.categoryId == nil, "a category that no longer exists is ignored")

            let split = TransactionEditor(try Self.row(["categoryId": NSNull()]))
            split.drafts = [SplitDraft(categoryId: 8487, amount: 30), SplitDraft(categoryId: 8490, amount: 8.26)]
            split.fillCategory(groceries, categories: Self.categories)
            #expect(split.categoryId == nil, "a split row has its categories in the parts")
        }

        @Test func theRuleShortcutMatchesTheWholePayee() async throws {
            let editor = TransactionEditor(try Self.row())
            let rule = try #require(editor.rule(categories: Self.categories))
            #expect(rule.name == "Pai Northern")
            #expect(rule.category.id == 8487)
            await editor.createRule(name: rule.name, categoryId: rule.category.id, api: client())
            #expect(editor.ruleCreated)
            let sent = try body("POST", "/api/rules")
            let conditions = try #require((sent["conditions"] as? [String: Any])?["all"] as? [[String: Any]])
            #expect(conditions.first?["value"] as? String == "Pai Northern")
            #expect((sent["actions"] as? [[String: Any]])?.first?["categoryId"] as? Int == 8487)

            let transfer = TransactionEditor(try Self.row(["linkId": "t1"]))
            #expect(transfer.rule(categories: Self.categories) == nil, "no rule from a transfer")
        }

        @Test func deleteSendsTheId() async throws {
            let editor = TransactionEditor(try Self.row())
            #expect(await editor.delete(api: client()))
            #expect(StubProtocol.sent.first?.method == "DELETE")
            #expect(StubProtocol.sent.first?.url == "https://example.test/api/transactions?id=291947")
        }
    }
}

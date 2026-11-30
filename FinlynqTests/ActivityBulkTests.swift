import Foundation
import Testing
@testable import Finlynq

/// Activity's bulk edit and delete (the Mac table's menu and bulk inspector, the iOS swipe delete): what each sends,
/// and that the list loads again after. Nested in `APIClientTests` so it shares that suite's serialized run (the
/// URLProtocol stub is global).
extension APIClientTests {
    struct ActivityBulkTests {
        private func session(statuses: [Int] = []) -> Session {
            StubProtocol.statuses = statuses
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = ["GET /api/transactions": Data(#"{"data":[],"total":0}"#.utf8)]
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return Session(api: APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config)))
        }

        private var bulkBodies: [[String: Any]] {
            StubProtocol.sent.filter { $0.path == "/api/transactions/bulk" }
                .compactMap { $0.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        }

        /// The list was asked for again after the last write.
        private var reloaded: Bool {
            guard let lastWrite = StubProtocol.sent.lastIndex(where: { $0.method != "GET" }) else { return false }
            return StubProtocol.sent[lastWrite...].contains { $0.method == "GET" && $0.path == "/api/transactions" }
        }

        private static func row(
            _ id: Int, tags: String?, currency: String = "USD", amount: Double = -10, account: Int? = nil
        ) throws -> Finlynq.Transaction {
            var fields: [String: Any] = ["id": id, "date": "2026-11-0\(id)", "currency": currency, "amount": amount, "payee": "P\(id)"]
            fields["tags"] = tags
            fields["accountId"] = account
            return try JSONDecoder().decode(Finlynq.Transaction.self, from: JSONSerialization.data(withJSONObject: fields))
        }

        @Test func changeSendsOneBulkRequestThenReloads() async {
            let session = session()
            await ActivityStore().change(ids: [3, 5], .init(categoryId: 8486), session: session)
            #expect(bulkBodies.count == 1)
            #expect(bulkBodies.first?["action"] as? String == "update_category")
            #expect(bulkBodies.first?["ids"] as? [Int] == [3, 5])
            #expect(bulkBodies.first?["categoryId"] as? Int == 8486)
            #expect(reloaded)
        }

        @Test func removeDeletesEachRowThenReloads() async {
            let session = session()
            await ActivityStore().remove(ids: [3, 5], session: session)
            let deletes = StubProtocol.sent.filter { $0.method == "DELETE" }.map(\.url)
            #expect(deletes == ["https://example.test/api/transactions?id=3", "https://example.test/api/transactions?id=5"])
            #expect(reloaded)
        }

        @Test func removeStopsAtTheFirstFailure() async {
            let session = session(statuses: [500])
            await ActivityStore().remove(ids: [3, 5], session: session)
            #expect(StubProtocol.sent.filter { $0.method == "DELETE" }.count == 1)
            #expect(reloaded, "the list shows what the server kept")
        }

        /// A failed bulk write is reported after the reload, which used to clear the message so the failure said nothing.
        @Test func aFailedWriteIsReportedAfterTheReload() async {
            let store = ActivityStore()
            await store.remove(ids: [3, 5], session: session(statuses: [500]))
            #expect(store.writeError != nil)
            #expect(store.error == nil, "the list itself loaded")
            await store.change(ids: [3], .init(categoryId: 8486), session: session())
            #expect(store.writeError != nil, "only the page clears it, once shown")
        }

        /// Typed tags join each row's own, without repeats; rows that end up alike share one request.
        @Test func addedTagsMergeWithEachRowsOwn() async throws {
            let rows = [try Self.row(1, tags: "trip"), try Self.row(2, tags: nil), try Self.row(3, tags: "food, trip")]
            #expect(ActivityStore.tagChanges(adding: " trip, , food ", to: rows) == ["trip, food": [1, 2], "food, trip": [3]])
            #expect(ActivityStore.tagChanges(adding: " , ", to: rows).isEmpty, "nothing typed sends nothing")

            let session = session()
            await ActivityStore().addTags("trip, food", to: rows, session: session)
            let sent = bulkBodies.map { ($0["tags"] as? String ?? "", $0["ids"] as? [Int] ?? []) }
            #expect(Set(sent.map(\.0)) == ["trip, food", "food, trip"])
            #expect(sent.first { $0.0 == "trip, food" }?.1 == [1, 2])
            #expect(bulkBodies.allSatisfy { $0["action"] as? String == "update_tags" })
        }

        /// The bulk inspector's popups show the rows' shared value, else Mixed (nil).
        @Test func aPopupShowsTheSharedValueOrMixed() throws {
            let same = [try Self.row(1, tags: nil, account: 4100), try Self.row(2, tags: nil, account: 4100)]
            #expect(ActivityModel.common(same, \.accountId) == 4100)
            let mixed = [try Self.row(1, tags: nil, account: 4100), try Self.row(2, tags: nil, account: 4101)]
            #expect(ActivityModel.common(mixed, \.accountId) == nil)
            #expect(ActivityModel.common(same, \.categoryId) == nil, "all without a category reads as Mixed")
        }

        #if os(macOS)
        /// One currency shows its own sum and the display-currency figure; several add up in the display currency.
        @Test func bulkTotalUsesTheRowsCurrency() throws {
            let rates: ActivityModel.Rates = ["USD": 1, "CAD": 0.5]
            let cad = [try Self.row(1, tags: nil, currency: "CAD", amount: -10), try Self.row(2, tags: nil, currency: "CAD", amount: -30)]
            let one = ActivityBulkInspector.total(cad, rates: rates, currency: "USD")
            #expect(one.native == MoneyText.format(-40, currency: "CAD"))
            #expect(one.converted == "\u{2248} " + MoneyText.format(-20, currency: "USD", cents: false) + " in USD")
            let both = ActivityBulkInspector.total(cad + [try Self.row(3, tags: nil, amount: -5)], rates: rates, currency: "USD")
            #expect(both.native == "\u{2248} " + MoneyText.format(-25, currency: "USD"))
            #expect(both.converted == nil)
        }
        #endif
    }
}

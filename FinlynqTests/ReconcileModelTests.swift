import Foundation
import Testing
@testable import Finlynq

/// The Mac reconcile screen's writes and Review's Approve all, against the URLProtocol stub. Nested in
/// `APIClientTests` so they share that suite's serialized run (the stub is global).
extension APIClientTests {
    struct ReconcileModelTests {
        private func session(_ routes: [String: String], statuses: [Int] = []) -> Session {
            StubProtocol.statuses = statuses
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = routes.mapValues { Data($0.utf8) }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return Session(api: APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config)))
        }

        private func bodies(_ path: String) -> [[String: Any]] {
            StubProtocol.sent.filter { $0.method == "POST" && $0.path == path }
                .compactMap { $0.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        }

        private static func bank(_ id: String, category: Int? = 8487) -> String {
            #""\#(id)":{"id":"\#(id)","date":"2026-11-08","amount":-4.5,"payee":"Cafe \#(id)","accountId":4100,"#
                + #""suggestedCategoryId":\#(category.map(String.init) ?? "null"),"duplicateOfTransactionId":null}"#
        }

        private static func ledger(_ id: Int) -> String {
            #""\#(id)":{"id":\#(id),"date":"2026-11-08","amount":-4.5,"payee":"Cafe"}"#
        }

        private static func snapshot(_ banks: [String], ledger: [String] = [], suggestions: [(String, Int)] = []) -> String {
            let pairs = suggestions.map { #"{"transactionId":\#($0.1),"bankTransactionId":"\#($0.0)","reason":"same amount"}"# }
            return #"{"success":true,"data":{"linked":[],"suggestions":[\#(pairs.joined(separator: ","))],"#
                + #""transactions":{\#(ledger.joined(separator: ","))},"bankTransactions":{\#(banks.joined(separator: ","))}}}"#
        }

        private func loaded(_ routes: [String: String]) async -> (ReconcileModel, Session) {
            let session = session(["GET /api/import/staged": "[]"].merging(routes) { $1 })
            let model = ReconcileModel()
            model.accountId = 4100
            await model.load(session, today: Fixtures.today)
            return (model, session)
        }

        @Test func approveAllLinksEachSuggestedPairThenReloads() async {
            let routes = ["GET /api/reconcile/suggestions": Self.snapshot(
                [Self.bank("b1"), Self.bank("b2"), Self.bank("b3")], ledger: [Self.ledger(11), Self.ledger(12)],
                suggestions: [("b1", 11), ("b2", 12)]
            )]
            let (model, session) = await loaded(routes)
            #expect(model.countsLine == "0 linked · 2 suggested · 1 bank only · 0 Finlynq only")
            StubProtocol.sent = []
            await model.approveAllSuggested(session, today: Fixtures.today)
            let links = bodies("/api/reconcile/links")
            #expect(links.map { $0["bankTransactionId"] as? String } == ["b1", "b2"])
            #expect(links.map { $0["transactionId"] as? Int } == [11, 12])
            #expect(StubProtocol.sent.contains { $0.path == "/api/reconcile/suggestions" }, "both panes load again")
        }

        @Test func linkingSeveralRowsSendsOneBulkRequest() async {
            let routes = ["GET /api/reconcile/suggestions": Self.snapshot(
                [Self.bank("b1"), Self.bank("b2")], ledger: [Self.ledger(11)]
            )]
            let (model, session) = await loaded(routes)
            model.bankSelection = ["b1", "b2"]
            model.ledgerSelection = [11]
            await model.link(session, today: Fixtures.today)
            let bulk = bodies("/api/reconcile/links/bulk")
            #expect(bulk.count == 1)
            #expect(Set(bulk.first?["bankTransactionIds"] as? [String] ?? []) == ["b1", "b2"])
            #expect(bulk.first?["transactionIds"] as? [Int] == [11])
        }

        @Test func ignoreHidesRowsUntilTheNextLoad() async {
            let routes = ["GET /api/reconcile/suggestions": Self.snapshot([Self.bank("b1"), Self.bank("b2")])]
            let (model, session) = await loaded(routes)
            model.bankSelection = ["b1"]
            model.ignoreSelection()
            #expect(model.bankRows.map(\.id) == ["b2"])
            #expect(model.bankSelection.isEmpty)
            #expect(!StubProtocol.sent.contains { $0.method != "GET" }, "ignoring writes nothing")
            await model.load(session, today: Fixtures.today)
            #expect(model.bankRows.map(\.id).sorted() == ["b1", "b2"])
        }

        private static func batch(_ id: String) -> String {
            #"{"id":"\#(id)","source":"upload","totalRowCount":1,"duplicateCount":0,"boundAccountId":4100}"#
        }

        private static func detail(_ rowId: String) -> String {
            #"{"staged":{"id":"x","source":"upload","totalRowCount":1,"duplicateCount":0},"rows":[{"id":"\#(rowId)","#
                + #""date":"2026-11-08","amount":-4.5,"payee":"Cafe","rowStatus":"pending","reconcileState":"unmatched"}],"#
                + #""suggestedMatches":[]}"#
        }

        /// Send to bank ledger posts each import once, and the rows the server refused show as one line.
        @Test func loadStagedSendsEachImportOnce() async {
            let (model, session) = await loaded([
                "GET /api/import/staged": "[" + Self.batch("i1") + "," + Self.batch("i2") + "]",
                "GET /api/import/staged/i1": Self.detail("r1"),
                "GET /api/import/staged/i2": Self.detail("r2"),
                "GET /api/reconcile/suggestions": Self.snapshot([]),
                "POST /api/import/staged/i1/approve": #"{"approved":0,"rowErrors":[{"rowIndex":0,"message":"bad date"}]}"#,
                "POST /api/import/staged/i2/approve": #"{"approved":0,"rowErrors":[{"rowIndex":0,"message":"no amount"}]}"#
            ])
            #expect(model.staged.count == 2)
            await model.loadStaged(session, today: Fixtures.today)
            let sends = StubProtocol.sent.filter { $0.method == "POST" }.map(\.path).sorted()
            #expect(sends == ["/api/import/staged/i1/approve", "/api/import/staged/i2/approve"])
            #expect(model.error?.hasPrefix("2 rows weren't sent: ") == true)
        }

        // MARK: Review

        /// Approve all books each row with a category and no open match, skipping the rest.
        @Test func reviewApproveAllBooksOnlySuggestedRows() async {
            let session = session([
                "GET /api/import/staged": "[]",
                "GET /api/reconcile/summary": #"{"rows":[{"accountId":4100,"pendingCount":3}]}"#,
                "GET /api/reconcile/suggestions": Self.snapshot([Self.bank("b1"), Self.bank("b2", category: nil), Self.bank("b3")])
            ])
            let model = ReviewModel()
            await model.load(session)
            #expect(model.queue.suggestedCount == 2)
            await model.approveAllSuggested(session)
            let booked = StubProtocol.sent.filter { $0.method == "POST" }.map(\.path).sorted()
            #expect(booked == ["/api/bank-transactions/b1/approve", "/api/bank-transactions/b3/approve"])
            #expect(bodies("/api/bank-transactions/b1/approve").first?["categoryId"] as? Int == 8487)
            #expect(model.queue.pending.map(\.id) == ["b2"], "the row without a category waits")
        }

        @Test func reviewApproveAllStopsAtTheFirstFailure() async {
            let session = session([
                "GET /api/import/staged": "[]",
                "GET /api/reconcile/summary": #"{"rows":[{"accountId":4100,"pendingCount":2}]}"#,
                "GET /api/reconcile/suggestions": Self.snapshot([Self.bank("b1"), Self.bank("b2")])
            ], statuses: [200, 200, 200, 500])
            let model = ReviewModel()
            await model.load(session)
            await model.approveAllSuggested(session)
            #expect(StubProtocol.sent.filter { $0.method == "POST" }.count == 1)
            #expect(model.error != nil)
        }
    }
}

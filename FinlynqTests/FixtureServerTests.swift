import Foundation
import Testing
@testable import Finlynq

/// Fixture mode answers `/api/transactions` and its splits by the query, as the server does, and keeps every write.
struct FixtureServerTests {
    private func page(_ query: [String: String], set: String = "heavy") throws -> TransactionPage {
        let data = try Fixtures.respond(method: "GET", path: "/api/transactions", query: query, set: set)
        return try JSONDecoder().decode(TransactionPage.self, from: data)
    }

    @Test func filtersByAccountAndCountsTheMatches() throws {
        let chequing = try page(["accountId": "4100", "limit": "500"])
        let savings = try page(["accountId": "4101", "limit": "500"])
        #expect(!chequing.data.isEmpty && chequing.data.allSatisfy { $0.accountId == 4100 })
        #expect(savings.data.allSatisfy { $0.accountId == 4101 })
        #expect(chequing.data.first?.id != savings.data.first?.id, "each account has its own rows")
        #expect(chequing.total == chequing.data.count)
    }

    @Test func pagesThroughEveryRowOnce() throws {
        var ids: [Int] = []
        while true {
            let next = try page(["limit": "500", "offset": String(ids.count)])
            ids += next.data.map(\.id)
            #expect(next.total == 2400)
            if next.data.count < 500 { break }
        }
        #expect(ids.count == 2400 && Set(ids).count == 2400)
        #expect(try page([:]).data.count == 100, "the server's default page")
        #expect(try page(["offset": "5000"]).data.isEmpty)
    }

    @Test func filtersByDateSearchCategoryTagAndId() throws {
        let november = try page(["startDate": "2026-11-01", "endDate": "2026-11-09", "limit": "1000"])
        #expect(!november.data.isEmpty && november.data.allSatisfy { $0.date >= "2026-11-01" && $0.date <= "2026-11-09" })
        let found = try page(["search": "northwind", "limit": "1000"])
        #expect(!found.data.isEmpty && found.data.allSatisfy {
            [$0.payee, $0.note, $0.tags].contains { $0?.localizedCaseInsensitiveContains("northwind") == true }
        })
        let dining = try page(["categoryId": "8487", "limit": "1000"])
        #expect(!dining.data.isEmpty && dining.data.allSatisfy { $0.categoryId == 8487 })
        let tagged = try page(["tag": "family", "limit": "1000"])
        #expect(!tagged.data.isEmpty && tagged.data.allSatisfy { $0.tags?.split(separator: ",").contains("family") == true })
        let one = try #require(dining.data.first)
        #expect(try page(["id": String(one.id)]).data.map(\.id) == [one.id])
    }

    /// The base file is one page of a longer list, so an unfiltered query keeps its total.
    @Test func baseSetKeepsItsTotalUnfiltered() throws {
        #expect(try page([:], set: "1").total == 277)
        let visa = try page(["accountId": "4103"], set: "1")
        #expect(!visa.data.isEmpty && visa.total == visa.data.count && visa.data.allSatisfy { $0.accountId == 4103 })
    }

    @Test func splitsAreTheTransactionsOwn() throws {
        let all = try JSONDecoder().decode([Split].self, from: #require(Fixtures.data(for: "/api/transactions/splits", set: "heavy")))
        let parent = try #require(all.first?.transactionId)
        let data = try Fixtures.respond(method: "GET", path: "/api/transactions/splits", query: ["transactionId": String(parent)],
                                        set: "heavy")
        let parts = try JSONDecoder().decode([Split].self, from: data)
        #expect((2...6).contains(parts.count) && parts.allSatisfy { $0.transactionId == parent })
    }

    @Test func keepsEveryWriteInOrder() async throws {
        let server = FixtureServer(set: "heavy")
        let api = APIClient(baseURL: URL(string: "https://example.test")!, fixtures: server)
        _ = try await api.transactions(TransactionQuery(accountId: 4100))
        try await api.deleteTransaction(id: 7)
        try await api.send("POST", "/api/goals", body: ["name": "Trip"])
        #expect(server.writes.map(\.line) == ["DELETE /api/transactions?id=7", #"POST /api/goals {"name":"Trip"}"#])
        await #expect(throws: APIError.self) { try await api.send("DELETE", "/api/categories", query: ["id": "1"]) }
        #expect(server.writes.last?.line == "DELETE /api/categories?id=1", "a refused write is still logged")
    }

    @Test func aClientWithoutFixturesUsesTheNetwork() {
        #expect(APIClient(baseURL: URL(string: "https://example.test")!).fixtures == nil, "unit tests run without FINLYNQ_FIXTURES")
    }

    @Test func theBankCheckBelongsToItsAccount() async throws {
        let api = APIClient(baseURL: URL(string: "https://example.test")!, fixtures: FixtureServer(set: "1"))
        let chequing = try await api.balanceSummary(accountId: 4100)
        #expect(chequing.status == "balanced" && chequing.bankSideLatest == -9057.95)
        let balance = try await api.dashboard().balances.first { $0.accountId == 4100 }?.balance
        #expect(chequing.systemSideLatest == balance, "the check agrees with the account's balance")
        let savings = try await api.balanceSummary(accountId: 4101)
        #expect(savings.accountId == 4101 && savings.status == "no_anchor" && savings.latestAnchor == nil)
    }
}

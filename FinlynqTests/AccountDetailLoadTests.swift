import Foundation
import Testing
@testable import Finlynq

extension APIClientTests {
    /// The account page's load, on the fixture responses: only the account's own rows, and pending card charges kept
    /// apart from them.
    @MainActor
    struct AccountDetailLoadTests {
        private let today = APIDate.parse("2026-11-09")!

        private func client(_ paths: [String]) -> APIClient {
            StubProtocol.statuses = []
            StubProtocol.sent = []
            StubProtocol.routes = Dictionary(uniqueKeysWithValues: paths.map { ("GET \($0)", Fixtures.data(for: $0) ?? Data()) })
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private var api: APIClient {
            client(["/api/dashboard", "/api/transactions", "/api/settings/bank-feeds/simplefin/pending", "/api/accounts",
                    "/api/reconcile/balance-summary", "/api/net-worth-history"])
        }

        @Test func theCardsPageHasOnlyItsOwnPostedRows() async throws {
            let data = try #require(try await AccountDetailView.AccountData.load(api: api, id: 4103, period: "6m", accounts: [],
                                                                                  today: today))
            #expect(data.balance.name == "Visa Rewards")
            #expect(data.account?.id == 4103)
            #expect(!data.rows.isEmpty && data.rows.allSatisfy { $0.accountId == 4103 && $0.id > 0 })
            #expect(data.pending.count == 3 && data.pending.allSatisfy { $0.accountId == 4103 })
            #expect(StubProtocol.sent.contains { $0.url.contains("/api/transactions?") && $0.url.contains("accountId=4103") })
        }

        @Test func pendingChargesAreNeverCounted() async throws {
            let data = try #require(try await AccountDetailView.AccountData.load(api: api, id: 4103, period: "6m", accounts: [],
                                                                                  today: today))
            let pending = data.pending.reduce(0) { $0 + $1.amount }
            #expect(pending < 0)
            let posted = data.rows.filter { $0.date.hasPrefix("2026-11") && $0.amount < 0 }.reduce(0) { $0 + $1.amount }
            #expect(WealthModel.monthFlows(data.rows, accountId: 4103, today: today).moneyOut == posted)
            #expect(WealthModel.monthTotals(data.rows, today: today).moneyOut == -posted)
            // The newest day's closing balance is the account's balance, not the balance less the pending charges.
            let newest = try #require(ActivityModel.groupByDay(data.rows).first?.day)
            #expect(WealthModel.dayBalances(data.rows, current: data.balance.balance)[newest] == data.balance.balance)
        }

        @Test func aMissingAccountLoadsNothing() async throws {
            #expect(try await AccountDetailView.AccountData.load(api: api, id: 9999, period: "6m", accounts: [], today: today) == nil)
        }
    }
}

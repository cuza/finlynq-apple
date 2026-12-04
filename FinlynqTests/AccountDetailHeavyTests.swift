import Foundation
import SwiftUI
import Testing
@testable import Finlynq

/// The Accounts list and account pages on the heavy fixture set: 22 accounts in four currencies, 3 archived, encrypted
/// notes and aliases, and 2,400 rows that the fixture server filters by account.
@MainActor
struct AccountDetailHeavyTests {
    private let today = APIDate.parse("2026-11-09")!
    private let api = APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: FixtureServer(set: "heavy"))

    private func load(_ id: Int) async throws -> AccountDetailView.AccountData {
        try #require(try await AccountDetailView.AccountData.load(api: api, id: id, period: "6m", accounts: [], today: today))
    }

    @Test func eachAccountPageHasItsOwnRows() async throws {
        let chequing = try await load(4100)
        let savings = try await load(4101)
        #expect(chequing.rows.count == 100 && savings.rows.count == 100)
        #expect(chequing.rows.allSatisfy { $0.accountId == 4100 })
        #expect(savings.rows.allSatisfy { $0.accountId == 4101 })
        #expect(Set(chequing.rows.map(\.id)).isDisjoint(with: savings.rows.map(\.id)))
        // An account with fewer rows than a page gets all of them.
        #expect(try await load(4113).rows.count == 6)
        // Newest first, so the day balances work back from the current balance.
        #expect(chequing.rows.map(\.date) == chequing.rows.map(\.date).sorted(by: >))
    }

    @Test func noEncryptedValueReachesTheScreen() async throws {
        let dashboard = try await api.dashboard()
        let accounts = try await api.accounts()
        #expect(accounts.contains { $0.note?.hasPrefix("v1:") == true }, "the heavy set has encrypted notes")
        for balance in dashboard.balances {
            let account = accounts.first { $0.id == balance.accountId }
            let fields = WealthModel.accountFields(balance, account: account)
            let shown = [balance.name, balance.shownAlias ?? "", WealthModel.subtitle(balance), fields.name, fields.alias, fields.group]
                + WealthModel.details(balance, account: account).map(\.value)
            #expect(!shown.contains { $0.contains("v1:") }, "account \(balance.accountId): \(shown)")
        }
        #expect(dashboard.balances.first { $0.accountId == 4118 }?.name == "Account 4118", "a locked name has a stand-in")
    }

    @Test func archivedAccountsStayOffTheListsAndPickers() async throws {
        let balances = try await api.dashboard().balances
        let archived: Set<Int> = [4119, 4120, 4121]
        #expect(Set(balances.filter(\.archived).map(\.accountId)) == archived)
        let listed = WealthModel.cash(balances) + WealthModel.investmentAccounts(balances) + WealthModel.debts(balances)
        #expect(Set(listed.map(\.accountId)).isDisjoint(with: archived))
        #expect(listed.count == balances.count - archived.count)
        #expect(!WealthModel.loanAccounts(try await api.accounts()).contains { $0.id == 4121 })
        // Totals are in the display currency over accounts in four currencies.
        #expect(WealthModel.otherCurrencies(balances, display: "INR") == ["CAD", "EUR", "USD"])
    }

    @Test func debtsUseEachLoansOwnFigures() async throws {
        let loans = try await api.loans()
        #expect(loans.count == 6)
        let summary = WealthModel.debtSummary(loans, schedules: [:], today: today)
        #expect(summary.monthly == loans.reduce(0) { $0 + ($1.monthlyEquivalentPaymentDisplay ?? 0) })
        // Each loan's row reads its own remaining balance and currency.
        #expect(Set(loans.map(WealthModel.remaining)).count == loans.count)
    }

    #if os(macOS)
    // MARK: Mac pages

    @Test func theAccountsTableFitsTheWindow() async {
        let session = await MacHosting.session("heavy")
        let report = await MacHosting.host(WealthView(), session: session, size: CGSize(width: 1220, height: 900), settle: .seconds(2))
        #expect(!report.overflows, "\(report)")
    }

    @Test(arguments: [4100, 4105, 4114, 4118])
    func anAccountPageFitsTheWindow(id: Int) async {
        let session = await MacHosting.session("heavy")
        let report = await MacHosting.host(AccountDetailView(id: id), session: session, size: CGSize(width: 1220, height: 900),
                                           settle: .seconds(2))
        #expect(!report.overflows, "account \(id): \(report)")
    }
    #endif
}

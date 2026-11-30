#if os(macOS)
import SwiftUI
import Testing
@testable import Finlynq

/// Insights, Tax time, the income statement, category spending and Home on the Mac with a large account: each page
/// draws its tables (AppKit builds their cells outside the view tree) and scrolls instead of outgrowing the window.
@MainActor
@Suite(.serialized)
struct InsightsHostingTests {
    private let detail = CGSize(width: 1220, height: 900)

    @Test func insightsFitsTheWindow() async {
        let session = await MacHosting.session("heavy")
        let report = await MacHosting.host(InsightsView(), session: session, size: detail)
        #expect(!report.overflows, "\(report)")
    }

    /// 80 sales: the sales table is as tall as its rows, inside the page's scroll view.
    @Test func taxTimeWithManySalesFitsTheWindow() async throws {
        let session = await MacHosting.session("heavy")
        let gains = try await session.api.realizedGains(year: 2026)
        #expect(gains.rows.count > 30, "the heavy set's sales")
        let report = await MacHosting.host(TaxView(), session: session, size: detail)
        #expect(!report.overflows, "\(report)")
    }

    @Test func statementListAndTableFitTheWindow() async {
        let key = "statementTable"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        let session = await MacHosting.session("heavy")
        for table in [false, true] {
            UserDefaults.standard.set(table, forKey: key)
            let report = await MacHosting.host(StatementView(), session: session, size: detail)
            #expect(!report.overflows, "table: \(table), \(report)")
        }
    }

    /// The busiest category over its whole history, with an Account cell per row.
    @Test func categorySpendingWithManyRowsFitsTheWindow() async throws {
        let session = await MacHosting.session("heavy")
        let query = TransactionQuery(categoryId: 8497, startDate: "2025-09-01", endDate: "2026-11-30")
        let page = try await session.api.transactions(query)
        #expect(page.total > 100)
        let view = CategorySpendingView(categoryId: 8497, start: "2025-09-01", end: "2026-11-30")
        let report = await MacHosting.host(view, session: session, size: detail)
        #expect(!report.overflows, "\(report)")
    }

    @Test func homeWithTwentyAccountsAndManyBillsFitsTheWindow() async {
        let session = await MacHosting.session("heavy")
        #expect(session.accounts.count >= 20)
        let report = await MacHosting.host(HomeView(), session: session, size: detail)
        #expect(!report.overflows, "\(report)")
    }

    @Test func pagesDrawForAnEmptyAccount() async {
        let session = await MacHosting.session("empty")
        for view in [AnyView(InsightsView()), AnyView(TaxView()), AnyView(StatementView()), AnyView(HomeView())] {
            let report = await MacHosting.host(view, session: session, size: detail)
            #expect(!report.overflows, "\(report)")
        }
    }
}
#endif

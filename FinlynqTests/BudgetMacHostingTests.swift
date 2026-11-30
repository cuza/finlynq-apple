#if os(macOS)
import SwiftUI
import Testing
@testable import Finlynq

/// The Mac Plan pages on the heavy fixtures (35 bills, 45 budget lines, 12 goals, 70 categories) in a 1440x900 window,
/// whose detail column is 1220pt beside the sidebar. Each draws its tables, so a cell that needs `Session` crashes the
/// run, and none asks for more height than the window has, which would move the window's content up.
@MainActor
@Suite(.serialized)
struct BudgetMacHostingTests {
    private let window = CGSize(width: 1220, height: 900)

    @Test func billsWithThirtyFiveBillsFitTheWindow() async throws {
        let session = await MacHosting.session("heavy")
        #expect(try await session.api.subscriptions().count == 35)
        let report = await MacHosting.host(BillsView(), session: session, size: window)
        #expect(!report.overflows, "\(report)")
    }

    @Test func budgetDrawsFortyFiveLines() async throws {
        let session = await MacHosting.session("heavy")
        let month = try await session.api.budgetMonth("2026-11")
        #expect(month.spending.flatMap(\.lines).count == 45)
        let report = await MacHosting.host(BudgetView(), session: session, size: window)
        #expect(!report.overflows, "\(report)")
    }

    @Test func goalsDrawTwelveGoals() async throws {
        let session = await MacHosting.session("heavy")
        #expect(try await session.api.goals().count == 12)
        let report = await MacHosting.host(GoalsView(), session: session, size: window)
        #expect(!report.overflows, "\(report)")
    }

    @Test func aGoalDraws() async {
        let session = await MacHosting.session("heavy")
        let report = await MacHosting.host(GoalDetailView(goalId: 713), session: session, size: window)
        #expect(!report.overflows, "\(report)")
    }

    /// The category with the most transactions, whose month table lists every row of the month.
    @Test func aBusyCategoryDraws() async {
        let session = await MacHosting.session("heavy")
        let report = await MacHosting.host(CategoryDetailView(categoryId: 8497), session: session, size: window)
        #expect(!report.overflows, "\(report)")
    }
}
#endif

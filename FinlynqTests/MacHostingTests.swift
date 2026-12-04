#if os(macOS)
import SwiftUI
import Testing
@testable import Finlynq

/// The hosting helper on the two Mac bugs it exists for: a page that sized a table to every row, and a table cell
/// that required `Session`.
@MainActor
@Suite(.serialized)
struct MacHostingTests {
    /// 35 bills on a 1440x900 window: the Upcoming table scrolls inside the page instead of making it taller than the
    /// window (which moved the whole window's content up).
    @Test func billsFitTheWindowWithManyBills() async {
        let session = await MacHosting.session("heavy")
        let report = await MacHosting.host(BillsView(), session: session, size: CGSize(width: 1220, height: 900))
        #expect(!report.overflows, "\(report)")
    }

    /// A calendar day with 44 rows draws its day table, whose Account cells AppKit builds outside the view tree.
    @Test func calendarDrawsABusyDaysTable() async throws {
        let session = await MacHosting.session("heavy")
        let store = ActivityStore()
        store.month = try #require(APIDate.parse("2026-11-01"))
        store.showsCalendar = true
        await store.load(session)
        let busy = store.rows.filter { $0.date == "2026-11-06" }
        #expect(busy.count == 44)
        store.selected = busy.first?.id
        // A crash while drawing the cells stops the run; the page itself scrolls.
        // Then a click on another day with rows, which selects its first transaction.
        let other = store.rows.first { $0.date == "2026-11-03" }
        let report = await MacHosting.host(MacCalendar(store: store), session: session, activity: store) {
            store.selected = other?.id
        }
        #expect(!report.overflows, "\(report)")
    }

    /// The New list's table and inspector (with the merchant code row), then the By day sections, fit the window.
    @Test func activityDrawsTheNewListAndTheDays() async {
        let session = await MacHosting.session("1")
        let store = ActivityStore()
        store.wideLayout = true
        store.mode = .new
        await store.load(session)
        #expect(store.rows.count == 6)
        store.selected = store.rows.first?.id
        let report = await MacHosting.host(ActivityTable(store: store), session: session, activity: store) { store.mode = .days }
        #expect(!report.overflows, "\(report)")
    }

    @Test func anEmptyAccountDrawsBills() async {
        let session = await MacHosting.session("empty")
        #expect(session.accounts.isEmpty && session.state == .signedIn)
        let report = await MacHosting.host(BillsView(), session: session, size: CGSize(width: 1220, height: 900))
        #expect(!report.overflows, "\(report)")
    }
}
#endif

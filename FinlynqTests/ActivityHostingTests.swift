#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import Finlynq

/// Mac Activity on the heavy fixtures, hosted offscreen: the table and its bulk inspector, the calendar after a day
/// with rows is picked, and calendar cells with more bills than fit.
@MainActor
@Suite(.serialized)
struct ActivityHostingTests {
    private func november(_ session: Session) async throws -> ActivityStore {
        let store = ActivityStore()
        store.month = try #require(APIDate.parse("2026-11-01"))
        await store.load(session)
        return store
    }

    /// A month of heavy rows in the table, then three rows selected, which turns the inspector into the bulk editor.
    @Test func theTableDrawsAHeavyMonthAndABulkSelection() async throws {
        let session = await MacHosting.session("heavy")
        let store = try await november(session)
        #expect(store.rows.count > 100)
        let ids = Set(store.visible.prefix(3).map(\.id))
        let report = await MacHosting.host(ActivityTable(store: store), session: session, size: CGSize(width: 1220, height: 900),
                                           activity: store) {
            store.selection = ids
        }
        #expect(!report.overflows, "\(report)")
        #expect(store.selection == ids)
    }

    /// Opening the calendar on an empty day, then picking a day with rows: its table's Account cells draw without a
    /// required Session (the crash this guards against), and the page still scrolls inside the window.
    @Test func theCalendarDrawsAPickedDaysRows() async throws {
        let session = await MacHosting.session("heavy")
        let store = try await november(session)
        store.showsCalendar = true
        let day = try #require(store.rows.first { $0.date.hasPrefix("2026-11-03") })
        let report = await MacHosting.host(MacCalendar(store: store), session: session, size: CGSize(width: 1220, height: 900),
                                           activity: store) {
            store.selected = day.id
        }
        #expect(!report.overflows, "\(report)")
        #expect(store.selected == day.id)
    }

    @Test func aCellShowsTheBillsThatFitAndCountsTheRest() throws {
        let bills = try (1...4).map { index in
            Bill(id: "b\(index)", name: "Bill \(index)", date: try #require(APIDate.parse("2026-11-15")), amount: 10,
                 category: nil, account: nil, accountId: nil)
        }
        #expect(CalendarModel.chips(Array(bills.prefix(2)), room: 2).shown.count == 2)
        let four = CalendarModel.chips(bills, room: 2)
        #expect(four.shown.map(\.name) == ["Bill 1"])
        #expect(four.more == 3)
        let tight = CalendarModel.chips(Array(bills.prefix(2)), room: 1)
        #expect(tight.shown.isEmpty && tight.more == 2)
    }

    /// Every November cell on the heavy data, Nov 15's stack of bills included, fits the grid's 92pt row; the bills
    /// used to stack past the cell into the week below.
    @Test func everyCalendarCellFitsItsRow() async throws {
        let session = await MacHosting.session("heavy")
        let store = try await november(session)
        await store.loadBudget(api: session.api)
        let days = CalendarModel.days(month: store.month, rows: store.rows, subscriptions: store.bills, budget: store.budget,
                                      rates: store.rates)
        let busiest = try #require(days.max { $0.bills.count < $1.bills.count })
        #expect(busiest.bills.count >= 3, "the heavy month has a day with a stack of bills")
        let today = try #require(days.first { $0.isToday })
        for day in days + [Self.withSpending(busiest), Self.withSpending(today)] {
            let cell = MacCalendarCell(day: day, selected: false, currency: session.currency) {}.frame(width: 160)
            let host = NSHostingView(rootView: cell)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.height <= MacCalendarCell.height, "Nov \(day.number) with \(day.bills.count) bills")
        }
    }

    /// The day with spending and income too, so its money line takes room from the bills.
    private static func withSpending(_ day: CalendarDay) -> CalendarDay {
        CalendarDay(date: day.date, spent: 1_234, income: 5_678, bills: day.bills, isToday: day.isToday, isFuture: day.isFuture)
    }
}
#endif

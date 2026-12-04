#if DEBUG
import Foundation
import SwiftUI
import Testing
@testable import Finlynq

/// The launch routes screenshot runs and UI tests open screens with.
struct DebugRouteTests {
    @Test func rootsAndPushes() {
        let bills = DebugRoute("bills")
        #expect(bills.tab == .plan && bills.sidebar == .route(.bills) && bills.pushed == nil)
        let account = DebugRoute("account:4101")
        #expect(account.tab == .wealth && account.pushed == .account(4101))
        #expect(DebugRoute("transaction:7").pushed == .transaction(7))
        #expect(DebugRoute("holding:VTI").pushed == .holding("VTI"))
        #expect(DebugRoute("tax").sidebar == .route(.insights) && DebugRoute("tax").pushed == .tax)
        #expect(DebugRoute("add").sheet == .add(.expense) && DebugRoute("settings").sidebar == .settings)
        #expect(DebugRoute("categories-refused:8486").editCategory == 8486 && DebugRoute("categories-refused:8486").showsRefusal)
        #expect(DebugRoute("signin").isStandalone)
        let unknown = DebugRoute("nowhere")
        #expect(unknown.tab == .home && unknown.pushed == nil)
    }

    @Test func editorRoutesOpenTheirPage() {
        #expect(DebugRoute("loan-edit:317").pushed == .loan(317) && DebugRoute("loan-edit:317").tab == .wealth)
        #expect(DebugRoute("goal-edit:713").pushed == .goal(713) && DebugRoute("goal-complete:713").pushed == .goal(713))
        let new = DebugRoute("loan-new")
        #expect(new.sidebar == .route(.debts) && new.pushed == nil && new.phonePush == .debts)
        #expect(DebugRoute("setup-categories").isStandalone)
    }

    @Test func calendarOpensOnTheDay() throws {
        let route = DebugRoute("calendar:2026-11-06")
        #expect(route.tab == .activity && route.sidebar == .route(.activity))
        #expect(try APIDate.string(#require(route.calendarDay)) == "2026-11-06")
        #expect(DebugRoute("calendar").calendarDay == nil)
        #expect(DebugRoute("calendar:soon").calendarDay == nil)
    }

    /// `FINLYNQ_THEN=account:<id>` selects the account's own sidebar item, the path where the page kept the first
    /// account's data.
    @Test func picksSelectAnAccountsSidebarItem() {
        #expect(DebugRoute("account:4101").sidebarPick == .account(4101))
        #expect(DebugRoute("bills").sidebarPick == .route(.bills))
        var place = ShellPlace()
        var tab = RootView.Tab.home
        let binding = Binding(get: { tab }, set: { tab = $0 })
        place.debugPick(DebugRoute("account:4100"), tab: binding, tabs: false)
        #expect(place.sidebar == .account(4100) && place.detailPath.isEmpty)
        place.debugPick(DebugRoute("tax"), tab: binding, tabs: false)
        #expect(place.sidebar == .route(.insights) && place.detailPath.count == 1)
        place.debugPick(DebugRoute("bills"), tab: binding, tabs: true)
        #expect(tab == .plan)
    }
}
#endif

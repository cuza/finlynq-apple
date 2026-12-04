import Foundation
import Testing
@testable import Finlynq

/// The server's spotlight items on Home's attention card: merge, order, cap, wording and the page each row opens.
struct HomeSpotlightTests {
    /// Sunday, Nov 9, 2026.
    private let today = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 9))!

    private func item(
        _ id: String, _ type: String, _ severity: String = "warning", title: String = "", description: String = "",
        amount: Double? = nil
    ) -> SpotlightItem {
        SpotlightItem(
            id: id, type: type, severity: severity, title: title, description: description, actionUrl: nil, amount: amount, currency: "USD"
        )
    }

    private func usd(_ amount: Double) -> String { amount.wholeMoney("USD") }

    private func row(
        _ id: String, _ type: String, _ severity: String = "warning", title: String = "", description: String = "",
        amount: Double? = nil
    ) -> AttentionItem {
        HomeModel.attentionItem(
            item(id, type, severity, title: title, description: description, amount: amount), today: today, currency: "USD"
        )
    }

    private func local(_ title: String) -> AttentionItem {
        AttentionItem(kind: .review(count: 1), title: title, subtitle: "", route: .review)
    }

    private func bill(_ id: String) -> Bill { Bill(id: id, name: id, date: today, amount: 10, category: nil, account: nil, accountId: nil) }

    private func merge(_ local: [AttentionItem], _ server: [SpotlightItem], bills: [Bill] = []) -> [AttentionItem] {
        HomeModel.merge(local, spotlight: server, bills: bills, today: today, currency: "USD")
    }

    // MARK: Merge and order

    @Test func criticalThenTodaysRowsThenWarningsThenInfo() {
        let server = [
            item("anomaly-1", "spending_anomaly", "info", title: "Groceries spending spike",
                 description: "$612.00 this month vs $457.00 avg (+34%)"),
            item("uncategorized", "uncategorized", "warning", title: "14 uncategorized transactions"),
            item("goal-deadline-7", "goal_deadline", "critical", title: "\"Trip\" deadline in 6 days",
                 description: "54% funded \u{2014} need $1,840.00 more", amount: 1840)
        ]
        let items = merge([local("Review"), local("Bills")], server)
        #expect(items.map(\.title) == [
            "Trip due in 6 days", "Review", "Bills", "14 transactions need a category", "Groceries is up 34%"
        ])
        #expect(items.map(\.group) == [.critical, .today, .today, .warning, .info])
    }

    @Test func serverOrderHoldsWithinAGroup() {
        let server = [
            item("low-balance-1", "low_balance", title: "Chequing balance is low", amount: 300),
            item("uncategorized", "uncategorized", title: "3 uncategorized transactions")
        ]
        #expect(merge([], server).map(\.id) == ["spotlight:low-balance-1", "spotlight:uncategorized"])
    }

    @Test func overspentBudgetsAndBillsAlreadyThisWeekAreLeftOut() {
        let server = [
            item("overspent-4", "overspent_budget", title: "Fuel over budget"),
            item("sub-renewal-753", "subscription_renewal", "info", title: "Netflix renewing tomorrow",
                 description: "$16.49 monthly", amount: 16.49),
            item("large-bill-sub-752", "large_bill", title: "Rent due in 3 days", description: "$1,850.00 monthly payment", amount: 1850),
            item("sub-renewal-760", "subscription_renewal", "info", title: "Spotify renewing in 7 days",
                 description: "$11.99 monthly", amount: 11.99)
        ]
        let items = merge([], server, bills: [bill("s753"), bill("s752"), bill("l4104")])
        #expect(items.map(\.id) == ["spotlight:sub-renewal-760"])
    }

    @Test func theCardCapIsFiveRows() {
        #expect(HomeModel.attentionLimit == 5)
        let server = (1...8).map { item("low-balance-\($0)", "low_balance", title: "A\($0) balance is low", amount: 10) }
        #expect(merge([local("Review")], server).prefix(HomeModel.attentionLimit).count == 5)
    }

    @Test func showAllGroupsUnderHeadingsInOrder() {
        let items = merge([local("Review")], [
            item("anomaly-1", "spending_anomaly", "info", title: "x"),
            item("goal-deadline-1", "goal_deadline", "critical", title: "y")
        ])
        #expect(HomeModel.grouped(items).map(\.group.title) == ["Critical", "To do", "Info"])
    }

    // MARK: Wording

    @Test func goalDeadline() {
        let shown = row("goal-deadline-714", "goal_deadline", "critical", title: "\"Trip to Japan\" deadline in 6 days",
                          description: "54% funded \u{2014} need $1,840.00 more", amount: 1840)
        #expect(shown.title == "Trip to Japan due in 6 days")
        #expect(shown.subtitle == "54% saved, \(usd(1840)) to go")
        #expect(shown.kind == .spotlight(id: "goal-deadline-714", symbol: "target", tone: .critical))
    }

    @Test func spendingSpike() {
        let shown = row("anomaly-8492", "spending_anomaly", title: "Shopping spending spike",
                          description: "$486.00 this month vs $210.00 avg (+131%)", amount: 276)
        #expect(shown.title == "Shopping is up 131%")
        #expect(shown.subtitle == "\(usd(486)) this month, average \(usd(210))")
        #expect(shown.kind == .spotlight(id: "anomaly-8492", symbol: "chart.line.uptrend.xyaxis", tone: .warning))
    }

    @Test func uncategorizedCountsThisMonth() {
        let many = row("uncategorized", "uncategorized", title: "14 uncategorized transactions")
        #expect(many.title == "14 transactions need a category")
        #expect(many.subtitle == today.formatted(.dateTime.month(.wide)) + " so far")
        let one = row("uncategorized", "uncategorized", title: "1 uncategorized transaction")
        #expect(one.title == "1 transaction needs a category")
    }

    @Test func importedRows() {
        let shown = row(
            "unrecorded-bank-rows-4103", "unrecorded_bank_rows", title: "17 imported rows awaiting recording",
            description: "Visa Rewards \u{00B7} $654.00 imported but not yet recorded as transactions", amount: 654
        )
        #expect(shown.title == "17 imported rows not recorded")
        #expect(shown.subtitle == "Visa Rewards \u{00B7} \(usd(654)) not in reports")
    }

    @Test func loanInterest() {
        let shown = row(
            "loan-interest-267", "loan_interest_mismatch", title: "Loan interest is higher than scheduled",
            description: "Car loan \u{00B7} $312.00 booked vs $247.00 calculated. A rate of about 8.2% would match. "
                + "Based on the last 3 payments.",
            amount: 65
        )
        #expect(shown.title == "Car loan interest is above schedule")
        #expect(shown.subtitle == "\(usd(312)) booked vs \(usd(247)) calculated. A rate of about 8.2% would match.")
    }

    @Test func lowBalance() {
        let shown = row("low-balance-4100", "low_balance", "critical", title: "Chequing balance is low",
                          description: "Current balance: $84.00", amount: 84)
        #expect(shown.title == "Chequing is running low")
        #expect(shown.subtitle == "\(usd(84)) left")
        #expect(shown.kind == .spotlight(id: "low-balance-4100", symbol: "banknote", tone: .critical))
    }

    @Test func renewalAndLargeBill() throws {
        let renewal = row("sub-renewal-760", "subscription_renewal", "info", title: "Spotify renewing in 7 days",
                          description: "$11.99 monthly", amount: 11.99)
        let nov16 = try #require(APIDate.parse("2026-11-16")).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        #expect(renewal.title == "Spotify renews in 7 days")
        #expect(renewal.subtitle == "\(11.99.formatted(.currency(code: "USD"))) monthly, on \(nov16)")
        let bill = row("large-bill-sub-752", "large_bill", title: "Rent due tomorrow",
                          description: "$1,850.00 monthly payment", amount: 1850)
        #expect(bill.title == "Rent is due tomorrow")
        #expect(bill.subtitle.hasPrefix("\(1850.0.formatted(.currency(code: "USD"))) monthly, on "))
        #expect(bill.kind == .spotlight(id: "large-bill-sub-752", symbol: "calendar", tone: .warning))
    }

    @Test func anUnknownKindShowsTheServerTextOnAnInfoTile() {
        let shown = row("tax-1", "tax_deadline", "critical", title: "File your taxes", description: "Due April 30")
        #expect(shown.title == "File your taxes")
        #expect(shown.subtitle == "Due April 30")
        #expect(shown.kind == .spotlight(id: "tax-1", symbol: "info.circle", tone: .info))
        #expect(shown.group == .critical, "it still sorts by its severity")
        #expect(shown.route == .insights)
    }

    @Test func textThatDoesNotReadFallsBackToTheServers() {
        let shown = row("anomaly-1", "spending_anomaly", title: "Odd", description: "no figures")
        #expect(shown.title == "Odd")
        #expect(shown.subtitle == "no figures")
    }

    // MARK: Routes

    @Test func idsOpenThePageThatFixesTheItem() {
        func route(_ id: String, _ type: String) -> AppRoute { HomeModel.route(item(id, type), today: today) }
        #expect(route("goal-deadline-714", "goal_deadline") == .goal(714))
        #expect(route("anomaly-8492", "spending_anomaly") == .categorySpending(8492, start: "2026-11-01", end: "2026-11-09"))
        #expect(route("uncategorized", "uncategorized") == .uncategorized)
        #expect(route("unrecorded-bank-rows-4103", "unrecorded_bank_rows") == .review)
        #expect(route("loan-interest-267", "loan_interest_mismatch") == .loan(267))
        #expect(route("low-balance-4100", "low_balance") == .account(4100))
        #expect(route("sub-renewal-760", "subscription_renewal") == .bills)
        #expect(route("large-bill-sub-752", "large_bill") == .bills)
    }

    @Test func idsThatDoNotParseOpenTheList() {
        func route(_ id: String, _ type: String) -> AppRoute { HomeModel.route(item(id, type), today: today) }
        #expect(route("goal-deadline-x", "goal_deadline") == .goals)
        #expect(route("anomaly-null", "spending_anomaly") == .insights)
        #expect(route("loan-interest-", "loan_interest_mismatch") == .debts)
        #expect(route("low-balance-?", "low_balance") == .accounts)
    }

    @Test func opensLabels() {
        #expect(HomeModel.opensLabel(.uncategorized) == "Activity, uncategorized")
        #expect(HomeModel.opensLabel(.categorySpending(1, start: "", end: "")) == "Category spending")
        #expect(HomeModel.opensLabel(.goal(1)) == "Goal")
        #expect(HomeModel.opensLabel(.review) == "Review")
    }

    @Test func theFixtureMatchesTheBoard() throws {
        let data = try #require(Fixtures.data(for: "/api/spotlight", set: "1"))
        struct List: Decodable { let items: [SpotlightItem] }
        let server = try JSONDecoder().decode(List.self, from: data).items
        let items = merge([local("Review")], server, bills: [bill("s753")])
        #expect(items.map(\.title).prefix(3) == ["Trip to Japan due in 112 days", "Review", "Dining is up 19%"])
        #expect(items.count == 7, "overspent Fuel and Netflix, already in this week's bills, are left out")
    }

    /// The hand-made spotlight items say what the other fixtures show on the pages they open.
    @Test func theFixtureAgreesWithThePagesItOpens() async throws {
        let api = APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: FixtureServer(set: "1"))
        let server = try await api.spotlight()
        let trip = try #require(try await api.goals().first { $0.id == 714 })
        let goalItem = try #require(server.first { $0.id == "goal-deadline-714" })
        let remaining = (trip.targetAmountDisplay ?? 0) - (trip.currentAmountDisplay ?? 0)
        #expect(abs((goalItem.amount ?? 0) - remaining) < 0.01)
        let november = try await api.transactions(.init(startDate: "2026-11-01", endDate: "2026-11-30", limit: 100)).data
        let uncategorized = november.filter { $0.categoryId == nil }.count
        #expect(server.first { $0.type == "uncategorized" }?.title.hasPrefix("\(uncategorized) ") == true)
        let bills = try await api.subscriptions()
        for renewal in server where renewal.type == "subscription_renewal" {
            let id = Int(renewal.id.dropFirst("sub-renewal-".count))
            #expect(bills.first { $0.id == id }?.displayAmount == renewal.amount, "\(renewal.id)")
        }
    }
}

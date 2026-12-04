import Foundation
import Testing
@testable import Finlynq

/// The New list, day totals, merchant category codes and the catch-all rule.
struct ActivityNewTests {
    private static func row(_ id: Int, date: String, createdAt: String?) -> Transaction {
        let json: [String: Any?] = ["id": id, "date": date, "currency": "USD", "amount": -5, "createdAt": createdAt]
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: json.compactMapValues { $0 }))
    }

    private static func fixtureAPI(_ server: FixtureServer = FixtureServer(set: "1")) -> APIClient {
        APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: server)
    }

    @Test func queriesAskForTheNewListAndDayTotals() {
        let new = TransactionQuery(limit: 500, newOnly: true).items.compactMapValues { $0 }
        #expect(new == ["limit": "500", "review": "new", "sort": "createdAt", "sortDir": "desc"])
        let month = TransactionQuery(startDate: "2026-11-01", endDate: "2026-11-30", dayTotals: true).items.compactMapValues { $0 }
        #expect(month == ["startDate": "2026-11-01", "endDate": "2026-11-30", "dayTotals": "1"])
        #expect(TransactionQuery().items.compactMapValues { $0 }.isEmpty)
    }

    @Test func backdatedMeansMoreThanSevenDaysBeforeTheDayItArrived() {
        #expect(!Self.row(1, date: "2026-11-02", createdAt: "2026-11-09T23:00:00.000Z").isBackdated)
        #expect(Self.row(2, date: "2026-11-01", createdAt: "2026-11-09T00:30:00.000Z").isBackdated)
        // A week that crosses the end of daylight saving time is still seven days.
        #expect(!Self.row(3, date: "2026-10-28", createdAt: "2026-11-04T12:00:00.000Z").isBackdated)
        #expect(!Self.row(4, date: "2026-10-01", createdAt: nil).isBackdated)
    }

    @Test func newRowsGroupByTheDayTheyArrivedNewestFirst() {
        let rows = [
            Self.row(1, date: "2026-11-01", createdAt: "2026-11-08T10:00:00.000Z"),
            Self.row(2, date: "2026-11-08", createdAt: "2026-11-09T01:00:00.000Z"),
            Self.row(3, date: "2026-10-20", createdAt: "2026-11-08T20:00:00.000Z"),
            Self.row(4, date: "2026-11-05", createdAt: nil)
        ]
        let groups = ActivityModel.groupByArrival(rows)
        #expect(groups.map { $0.rows.map(\.id) } == [[2], [3, 1], [4]])
        let today = APIDate.parse("2026-11-09")!
        #expect(groups.map { ActivityStore.arrivalTitle($0.day, today: today) } == [
            "Arrived today", "Arrived Sunday, Nov 8", "Arrived earlier"
        ])
    }

    @Test func dayTotalsComeFromTheServerElseFromTheRows() async throws {
        let store = ActivityStore()
        await store.load(api: Self.fixtureAPI(), currency: "INR")
        let day = APIDate.parse("2026-11-04")!
        let rows = store.rows.filter { $0.date.hasPrefix("2026-11-04") }
        let server = store.dayTotal(day, rows: rows)
        #expect(server.count == 2 && server.income == 0)
        #expect(abs(server.spending - (38.26 + 113.47) * 93.92000132954122) < 0.01)
        #expect(server.net == -server.spending)
        // The server doesn't apply the Uncategorized filter, so its totals would count rows the list hides.
        store.uncategorizedOnly = true
        #expect(store.dayTotal(day, rows: []) == DayTotals.Day(date: "2026-11-04", income: 0, spending: 0, count: 0))
    }

    @Test func markingRowsReviewedTakesThemOffTheNewList() async throws {
        let server = FixtureServer(set: "1")
        let api = Self.fixtureAPI(server)
        let query = TransactionQuery(limit: 100, newOnly: true)
        #expect(try await api.transactions(query).data.map(\.id) == [291947, 291895, 291986, 292102, 291812, 291794])
        #expect(try await api.newTransactionCount() == 6)
        try await api.markReviewed(ids: [291895])
        #expect(try await api.newTransactionCount() == 5)
        try await api.markAllReviewed(upTo: "2026-11-08T14:00:00.000Z")
        #expect(try await api.transactions(query).data.map(\.id) == [291947, 291986])
        let write = try #require(server.writes.last)
        #expect(write.path == "/api/transactions/review" && write.body.contains(#""all":true"#) && write.body.contains("2026-11-08T14"))
    }

    @Test func theCatchAllRuleIsKnownByItsShape() async throws {
        let api = Self.fixtureAPI()
        #expect(try await !api.rules().contains(where: \.isCatchAll))
        #expect(try await api.addCatchAllRule(), "the fixture server makes the category")
        let rules = try await api.rules()
        let catchAll = try #require(rules.first { $0.isCatchAll })
        #expect(RuleText.summary(catchAll, categories: [], accounts: []) == "Categorize as Uncategorized")
        #expect(RuleText.sorted(rules).last?.id == catchAll.id, "it runs last")
        let merchant = try #require(rules.first { $0.name == "Restaurants" })
        #expect(!merchant.isCatchAll)
        #expect(RuleText.summary(merchant, categories: [], accounts: []).hasPrefix("When merchant category code starts with 581,"))
        let list = RuleCondition(field: "merchant_category_code", op: "in", value: .text("5812,5814"))
        #expect(RuleText.condition(list, accounts: []) == "merchant category code is one of 5812, 5814")
        let narrow = RuleCondition(field: "amount", op: "between", min: -100, max: 100)
        let rule = Rule(
            id: 1, name: "Small", conditions: .init(all: [narrow]), actions: [RuleAction(kind: "set_category")], isActive: true, priority: 0
        )
        #expect(!rule.isCatchAll, "an ordinary amount range isn't the catch-all")
    }

    @Test func merchantCategoryCodesReadAsNames() {
        #expect(MerchantCategory.label("5812") == "5812 \u{00B7} Restaurants")
        #expect(MerchantCategory.label("3400") == "3400 \u{00B7} Car rental")
        #expect(MerchantCategory.label("0001") == "0001")
        #expect(MerchantCategory.label(nil) == nil)
    }
}

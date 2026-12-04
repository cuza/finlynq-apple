import Foundation
import Testing
@testable import Finlynq

/// Bills figures and the bodies Track, Pause and Add bill send. Today is Monday, November 9, 2026, as in the fixtures.
struct BillsModelTests {
    private static let calendar = Calendar(identifier: .gregorian)
    private let today = Self.calendar.date(from: DateComponents(year: 2026, month: 11, day: 9))!

    static func bill(
        _ id: Int, _ name: String?, amount: Double, display: Double? = nil, currency: String = "USD", frequency: String = "monthly",
        next: String? = "2026-11-10", status: String = "active", categoryId: Int? = nil, notes: String? = nil
    ) -> Subscription {
        Subscription(id: id, name: name, amount: amount, currency: currency, frequency: frequency, categoryId: categoryId,
                     categoryName: nil, accountId: 4100, accountName: "Visa", nextDate: next, status: status,
                     cancelReminderDate: nil, notes: notes, displayCurrency: display == nil ? nil : "USD", displayAmount: display)
    }

    /// A month with one loan: $500 planned, $100 paid, due on the 20th.
    private func budget(planned: Double = 500, paid: Double = 100) throws -> BudgetMonth {
        try JSONDecoder().decode(BudgetMonth.self, from: Data("""
        {"month":"2026-11","currency":"USD","income":[],"spending":[],"debt":[{"accountId":267,"name":"Car loan",\
        "planned":\(planned),"paid":\(paid),"dueDates":["2026-11-20"]}],"summary":{"plannedIncome":0,"receivedIncome":0,\
        "plannedSpending":0,"spent":0,"plannedDebt":\(planned),"paidDebt":\(paid),"leftToPlan":0,"netCashFlow":0}}
        """.utf8))
    }

    static func json(_ value: some Encodable) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:]
    }

    @Test func perMonthCountsActiveBillsInTheDisplayCurrency() {
        let bills = [
            Self.bill(1, "Gym", amount: 10, display: 12, frequency: "weekly"),
            Self.bill(2, "Paused", amount: 99, status: "paused"),
            Self.bill(3, "Domain", amount: 120, frequency: "annual")
        ]
        #expect(BillsModel.active(bills).map(\.id) == [1, 3])
        // 12 a week is 52 a year over 12 months, plus 10 a month for the yearly bill.
        #expect(abs(BillsModel.perMonth(bills) - (12.0 * 52 / 12 + 10)) < 0.001)
        #expect(BillsModel.monthly(bills[0]) == 52)
    }

    @Test func upcomingCountsBillsAndTheUnpaidLoanPayment() throws {
        let bills = [Self.bill(1, "Netflix", amount: 16.49, next: "2026-11-10"), Self.bill(2, "Rent", amount: 1450, next: "2026-11-25"),
                     Self.bill(3, "Paused", amount: 50, next: "2026-11-12", status: "paused")]
        let month = try budget()
        let upcoming = BillsModel.upcoming(bills, budget: month, loanPayers: [267: (id: 4100, name: "Chequing")], today: today)
        #expect(upcoming.map(\.name) == ["Netflix", "Car loan", "Rent"])
        // The loan's remaining $400, paid from the account that pays it.
        #expect(upcoming[1].amount == 400 && upcoming[1].account == "Chequing" && upcoming[1].isLoan)
        #expect(abs(BillsModel.next30Days(bills, budget: month, today: today) - (16.49 + 400 + 1450)) < 0.001)
        // After this week through November: the loan on the 20th and rent on the 25th, not Netflix tomorrow.
        let later = BillsModel.laterThisMonth(bills, budget: month, loanPayers: [:], today: today)
        #expect(later.map(\.name) == ["Car loan", "Rent"])
        // A loan paid in full is left out.
        #expect(BillsModel.upcoming(bills, budget: try budget(paid: 500), today: today).map(\.name) == ["Netflix", "Rent"])
    }

    @Test func macPerMonthAddsThePlannedLoanPayments() throws {
        let bills = [Self.bill(1, "Netflix", amount: 16, display: 20)]
        #expect(BillsModel.perMonthWithLoans(bills, budget: try budget()) == 520)
        #expect(BillsModel.perMonthWithLoans(bills, budget: nil) == 20)
        #expect(BillsModel.plannedLoans(try budget(planned: 0, paid: 0)).isEmpty)
        #expect(BillsModel.unpaidLoans(try budget()) == 1)
        #expect(BillsModel.unpaidLoans(try budget(paid: 500)) == 0)
    }

    @Test func thePaneShowsThePickedBillElseTheBiggest() {
        let bills = [Self.bill(1, "Netflix", amount: 16), Self.bill(2, "Insurance", amount: 900, frequency: "annual"),
                     Self.bill(3, "Rent", amount: 1450), Self.bill(4, "Paused", amount: 5000, status: "paused")]
        #expect(BillsModel.selected(bills, id: nil)?.id == 3)
        #expect(BillsModel.selected(bills, id: 4)?.id == 4)
        #expect(BillsModel.selected(bills, id: 99)?.id == 3)
        #expect(BillsModel.selected([], id: nil) == nil)
    }

    @Test func aBillRowFindsItsSubscriptionByItsId() {
        let bills = [Self.bill(12, "Netflix", amount: 16), Self.bill(120, "Gym", amount: 40)]
        func row(_ id: String) -> Bill { Bill(id: id, name: "", date: today, amount: 0, category: nil, account: nil, accountId: nil) }
        #expect(BillsModel.subscription(of: row("s12-2026-11-10"), in: bills)?.displayName == "Netflix")
        #expect(BillsModel.subscription(of: row("s120"), in: bills)?.displayName == "Gym")
        #expect(BillsModel.subscription(of: row("l267-2026-11-20"), in: bills) == nil)
        #expect(BillsModel.subscription(of: row("s7"), in: bills) == nil)
    }

    @MainActor @Test func aBillInAnotherCurrencyShowsItsOwnAmount() {
        let spotify = Self.bill(1, "Spotify", amount: 11.99, display: 16.5, currency: "EUR")
        #expect(BillsModel.native(spotify, currency: "USD") == 11.99.money("EUR"))
        #expect(BillsModel.native(spotify, currency: "EUR") == nil)
        #expect(BillsModel.native(nil, currency: "USD") == nil)
        // Totals use the display amount, not the bill's own.
        #expect(BillsModel.amount(spotify) == 16.5 && BillsModel.amount(Self.bill(2, "Rent", amount: 1450)) == 1450)
        // A bill whose name the key can't read still gets a name.
        #expect(Self.bill(9, nil, amount: 5).displayName == "Subscription 9")
    }

    @Test func foundPayeesLeaveOutTrackedNamesTransfersAndSavings() throws {
        func found(_ payee: String, _ amount: Double, category: Int?, count: Int = 6) -> RecurringSuggestion {
            RecurringSuggestion(payee: payee, avgAmount: amount, currency: "USD", avgAmountDisplay: nil, frequency: "monthly",
                                count: count, lastDate: nil, nextDate: nil, accountId: 4100, categoryId: category)
        }
        let categories = try JSONDecoder().decode([Finlynq.Category].self, from: Data("""
        [{"id":1,"type":"E","group":"Food","name":"Groceries"},{"id":2,"type":"E","group":"Savings","name":"TFSA"},
         {"id":3,"type":"T","group":"Transfers","name":"Transfer"},{"id":4,"type":"I","group":"Income","name":"Salary"}]
        """.utf8))
        let suggestions = [found("Metro", -120, category: 1, count: 4), found("Netflix", -16, category: 1),
                           found("TFSA deposit", -500, category: 2), found("Card payment", -900, category: 3),
                           found("Payroll", 4000, category: 4), found("Costco", -210, category: 1, count: 9)]
        let tracked = [Self.bill(1, "Netflix", amount: 16)]
        let list = BillsModel.untracked(suggestions, subscriptions: tracked, categories: categories)
        #expect(list.map(\.payee) == ["Costco", "Metro"])
    }

    @Test func trackSendsThePayeesAverageInItsOwnCurrency() throws {
        let suggestion = RecurringSuggestion(payee: "Spotify", avgAmount: -11.99, currency: "EUR", avgAmountDisplay: -16.5,
                                             frequency: "monthly", count: 6, lastDate: "2026-10-12", nextDate: "2026-11-12",
                                             accountId: 4102, categoryId: 8490)
        let body = try Self.json(BillsModel.trackInput(suggestion))
        #expect(body["name"] as? String == "Spotify" && body["amount"] as? Double == 11.99 && body["currency"] as? String == "EUR")
        #expect(body["frequency"] as? String == "monthly" && body["nextDate"] as? String == "2026-11-12")
        #expect(body["accountId"] as? Int == 4102 && body["categoryId"] as? Int == 8490)
        #expect(body["status"] == nil && body["notes"] == nil)
    }

    @Test func trackingNeverStartsABillOverdue() throws {
        let today = APIDate.parse("2026-11-09")!
        #expect(BillsModel.nextDue("2026-11-07", frequency: "weekly", today: today) == "2026-11-14")
        #expect(BillsModel.nextDue("2026-09-30", frequency: "monthly", today: today) == "2026-11-30")
        #expect(BillsModel.nextDue("2026-11-09", frequency: "monthly", today: today) == "2026-11-09", "today is not overdue")
        #expect(BillsModel.nextDue("2026-12-01", frequency: "monthly", today: today) == "2026-12-01")
        #expect(BillsModel.nextDue(nil, frequency: "monthly", today: today) == nil)
        let ttc = RecurringSuggestion(payee: "TTC", avgAmount: -15.5, currency: "USD", avgAmountDisplay: nil, frequency: "weekly",
                                      count: 8, lastDate: "2026-10-31", nextDate: "2026-11-07", accountId: 4100, categoryId: 8488)
        #expect(try Self.json(BillsModel.trackInput(ttc, today: today))["nextDate"] as? String == "2026-11-14")
    }

    @Test func pauseAndResumeKeepTheBillAndSetItsStatus() throws {
        let netflix = Self.bill(12, "Netflix", amount: 16.49, display: 22, currency: "CAD", categoryId: 8490, notes: "Family plan")
        let paused = try Self.json(BillsModel.pauseInput(netflix, paused: true))
        #expect(paused["status"] as? String == "paused")
        // The bill's own amount and currency, not the display ones, so pausing never rewrites what it costs.
        #expect(paused["amount"] as? Double == 16.49 && paused["currency"] as? String == "CAD")
        #expect(paused["categoryId"] as? Int == 8490 && paused["notes"] as? String == "Family plan")
        #expect(paused["nextDate"] as? String == "2026-11-10" && paused["accountId"] as? Int == 4100)
        #expect(try Self.json(BillsModel.pauseInput(netflix, paused: false))["status"] as? String == "active")
    }

    @Test func addBillSendsTheAccountsCurrency() throws {
        let accounts = try JSONDecoder().decode([Account].self, from: Data("""
        [{"id":4100,"type":"A","group":"Banks","currency":"CAD","archived":false,"isInvestment":false,"name":"Chequing"},
         {"id":4102,"type":"L","group":"Cards","currency":"EUR","archived":false,"isInvestment":false,"name":"Visa"}]
        """.utf8))
        var draft = BillDraft(editing: nil, today: today)
        #expect(draft.frequency == "monthly" && draft.next == today && !draft.canSave)
        draft.name = "  Gym  "
        draft.amount = "0"
        #expect(draft.input(accounts: accounts, editing: nil, currency: "USD") == nil)
        draft.amount = "45"
        draft.accountId = 4102
        let body = try Self.json(try #require(draft.input(accounts: accounts, editing: nil, currency: "USD")))
        #expect(body["name"] as? String == "Gym" && body["amount"] as? Double == 45 && body["currency"] as? String == "EUR")
        #expect(body["nextDate"] as? String == "2026-11-09" && body["accountId"] as? Int == 4102 && body["categoryId"] == nil)
        // No account: the display currency.
        draft.accountId = nil
        #expect(try Self.json(try #require(draft.input(accounts: accounts, editing: nil, currency: "USD")))["currency"] as? String == "USD")
    }

    @Test func editBillKeepsItsCategoryNotesAndCurrency() throws {
        let netflix = Self.bill(12, "Netflix", amount: 16, currency: "CAD", categoryId: 8490, notes: "Family plan")
        var draft = BillDraft(editing: netflix, today: today)
        #expect(draft.name == "Netflix" && draft.amount == BudgetModel.draft(16) && draft.accountId == 4100)
        #expect(APIDate.string(draft.next) == "2026-11-10")
        draft.accountId = 999
        draft.frequency = "annual"
        let body = try Self.json(try #require(draft.input(accounts: [], editing: netflix, currency: "USD")))
        // The account isn't in the list (archived): the bill's own currency, and the link is kept.
        #expect(body["currency"] as? String == "CAD" && body["accountId"] as? Int == 999 && body["frequency"] as? String == "annual")
        #expect(body["categoryId"] as? Int == 8490 && body["notes"] as? String == "Family plan")
    }
}

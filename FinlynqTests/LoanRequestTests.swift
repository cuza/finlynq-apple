import Foundation
import Testing
@testable import Finlynq

/// What the loan page and the loan forms send, and the Debts summary's figures.
struct LoanRequestTests {
    private let today = APIDate.parse("2026-11-09")!

    private func loan(
        id: Int = 1, account: Int? = 4, payment: Double? = 1240, term: Int? = 76, extra: Double = 0, extras: String = ""
    ) throws -> Loan {
        let fields = [
            payment.map { "\"paymentAmount\":\($0)," }, term.map { "\"termMonths\":\($0)," }, account.map { "\"accountId\":\($0)," }
        ].compactMap { $0 }.joined()
        let json = """
        {\(fields)\(extras)"id":\(id),"name":"Car loan","type":"loan","currency":"USD","principal":73500,"annualRate":6.4,\
        "startDate":"2023-10-15","paymentFrequency":"monthly","paymentPerPeriod":1240,"extraPayment":\(extra),\
        "remainingBalance":45590}
        """
        return try JSONDecoder().decode(Loan.self, from: Data(json.utf8))
    }

    /// A schedule of 1,240 payments: each row's date and interest.
    private func schedule(_ rows: [(String, Double)], payoff: String = "2030-03-15") throws -> Amortization {
        let items = rows.enumerated().map { index, row in
            #"{"period":\#(index + 1),"date":"\#(row.0)","payment":1240,"principal":\#(1240 - row.1),"interest":\#(row.1),"#
                + #""balance":\#(46000 - 1000 * index)}"#
        }
        let json = #"{"monthlyPayment":1240,"totalInterest":0,"payoffDate":"\#(payoff)","schedule":[\#(items.joined(separator: ","))]}"#
        return try JSONDecoder().decode(Amortization.self, from: Data(json.utf8))
    }

    /// The message a form shows for `result`, or nil when it saves.
    private func refusal<Body>(_ result: Result<Body, LoanFormError>) -> String? {
        guard case .failure(let error) = result else { return nil }
        return error.message
    }

    // MARK: Record payment and Apply

    @Test func recordPaymentTransfersTheNextScheduledPayment() throws {
        let rows = try schedule([("2026-10-15", 250), ("2026-11-15", 245), ("2026-12-15", 240)])
        let car = try loan()
        let next = WealthModel.facts(car, schedule: rows, today: today).next
        let transfer = try #require(WealthModel.paymentTransfer(car, next: next, from: 4100))
        #expect(transfer.fromAccountId == 4100 && transfer.toAccountId == 4)
        #expect(transfer.enteredAmount == 1240 && transfer.date == "2026-11-15")
        #expect(transfer.note == "Car loan payment")
        // A loan without an account, or with nothing left to pay, records nothing.
        #expect(WealthModel.paymentTransfer(try loan(account: nil), next: next, from: 4100) == nil)
        #expect(WealthModel.paymentTransfer(car, next: nil, from: 4100) == nil)
    }

    @Test func applyAddsToTheSavedExtraPaymentAndSendsNothingElse() throws {
        let update = WealthModel.extraUpdate(try loan(extra: 50), adding: 200)
        #expect(update.id == 1 && update.extraPayment == 250)
        #expect(update.name == nil && update.annualRate == nil && update.paymentAmount == nil && update.termMonths == nil)
    }

    // MARK: Edit loan

    @Test func editLoanSendsOnlyTheChangedFields() throws {
        let car = try loan(payment: 1240, term: nil)
        let same = try WealthModel.loanChanges(car, name: "Car loan", rate: "6.4", payment: "1240", extra: "0").get()
        #expect(same.name == nil && same.annualRate == nil && same.paymentAmount == nil && same.extraPayment == nil)
        let changed = try WealthModel.loanChanges(car, name: " Truck ", rate: "5.9", payment: "1,300", extra: "100").get()
        #expect(changed.name == "Truck" && changed.annualRate == 5.9 && changed.paymentAmount == 1300 && changed.extraPayment == 100)
        #expect(changed.termMonths == nil)
    }

    @Test func aLoanSavedWithATermEditsTheTerm() throws {
        let byTerm = try loan(payment: nil, term: 76)
        #expect(WealthModel.editsTerm(byTerm))
        let update = try WealthModel.loanChanges(byTerm, name: "", rate: "6.4", payment: "60", extra: "").get()
        #expect(update.termMonths == 60 && update.paymentAmount == nil && update.name == nil)
        #expect(refusal(WealthModel.loanChanges(byTerm, name: "", rate: "6.4", payment: "5.5", extra: ""))
            == "Enter the term as a whole number of months.")
    }

    @Test func editLoanRefusesFieldsThatArentNumbers() throws {
        let car = try loan()
        #expect(refusal(WealthModel.loanChanges(car, name: "", rate: "abc", payment: "1240", extra: ""))
            == "Enter the annual rate as a number.")
        #expect(refusal(WealthModel.loanChanges(car, name: "", rate: "6", payment: "0", extra: "")) == "Enter the payment as a number.")
    }

    // MARK: Add loan

    @Test func addLoanSendsAMonthlyLoanInTheAccountsCurrency() throws {
        var draft = WealthModel.LoanDraft(name: " Car ", type: "lease", accountId: 4104, principal: "15,000", rate: "5.9",
                                          payment: "352")
        draft.start = APIDate.parse("2026-05-15")!
        let input = try WealthModel.newLoan(draft, currency: "CAD").get()
        #expect(input.name == "Car" && input.type == "lease" && input.accountId == 4104 && input.currency == "CAD")
        #expect(input.principal == 15000 && input.annualRate == 5.9 && input.paymentAmount == 352)
        #expect(input.startDate == "2026-05-15" && input.paymentFrequency == "monthly" && input.termMonths == nil)
    }

    @Test func addLoanNeedsAPaymentLargerThanTheFirstMonthsInterest() {
        var draft = WealthModel.LoanDraft(name: "Car", principal: "12000", rate: "12", payment: "120")
        // 12,000 at 12% a year is 120 of interest in the first month.
        #expect(refusal(WealthModel.newLoan(draft, currency: "USD"))
            == "Enter a monthly payment larger than the first month's interest.")
        draft.payment = "121"
        #expect((try? WealthModel.newLoan(draft, currency: "USD").get()) != nil)
        draft.principal = ""
        #expect(refusal(WealthModel.newLoan(draft, currency: "USD")) == "Enter the amount borrowed.")
    }

    // MARK: Debts summary

    @Test func theDebtsSummaryAddsEachLoanInTheDisplayCurrency() throws {
        // The second loan is in another currency: the server's converted remaining balance gives its rate, 1.5.
        let car = try loan(id: 1, extras: #""monthlyEquivalentPaymentDisplay":1300,"payoffDate":"2030-03-15","#)
        let euro = try loan(id: 2, payment: 400, extras: #""remainingBalanceDisplay":68385,"payoffDate":"2031-06-15","#)
        let schedules = [
            1: try schedule([("2026-10-15", 250), ("2026-11-15", 245), ("2027-01-15", 235)]),
            2: try schedule([("2026-12-15", 100)])
        ]
        let summary = WealthModel.debtSummary([car, euro], schedules: schedules, today: today)
        // Monthly: the server's display figure for the first, 1,240 x 1.5 for the second.
        #expect(summary.monthly == 1300 + 1860)
        #expect(summary.interestThisYear == 250 + 245 + 100 * 1.5)
        #expect(summary.interestLeft == 245 + 235 + 100 * 1.5)
        #expect(summary.debtFree == APIDate.parse("2031-06-15"))
        #expect(WealthModel.debtSummary([], schedules: [:], today: today) == WealthModel.DebtSummary())
    }

    @Test func monthlyTextNamesTheFrequency() throws {
        #expect(WealthModel.monthlyText(try loan()) == 1240.0.wholeMoney("USD") + " a month")
    }
}

extension APIClientTests {
    /// The loan page's writes, through the client, as the server receives them.
    struct LoanSendTests {
        private func client() -> APIClient {
            StubProtocol.statuses = []
            StubProtocol.sent = []
            StubProtocol.routes = [:]
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private func body() -> [String: Any] {
            (StubProtocol.sent.last?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }

        @Test func recordPaymentPostsATransfer() async throws {
            let api = client()
            let loan = try JSONDecoder().decode(Loan.self, from: Data(#"""
            {"id":267,"name":"Car loan","type":"loan","accountId":4104,"currency":"USD","principal":15000,"annualRate":5.9,
            "startDate":"2026-05-15"}
            """#.utf8))
            let next = try JSONDecoder().decode(Amortization.Row.self, from: Data(#"""
            {"period":7,"date":"2026-11-15","payment":351.59,"principal":290,"interest":61.59,"balance":13000}
            """#.utf8))
            try await api.createTransfer(try #require(WealthModel.paymentTransfer(loan, next: next, from: 4100)))
            #expect(StubProtocol.sent.last?.method == "POST")
            #expect(StubProtocol.sent.last?.path == "/api/transactions/transfer")
            let sent = body()
            #expect(sent["fromAccountId"] as? Int == 4100 && sent["toAccountId"] as? Int == 4104)
            #expect(sent["enteredAmount"] as? Double == 351.59 && sent["date"] as? String == "2026-11-15")
            #expect(sent["note"] as? String == "Car loan payment")
        }

        @Test func applyPutsOnlyTheExtraPayment() async throws {
            let api = client()
            let loan = try JSONDecoder().decode(Loan.self, from: Data(#"""
            {"id":267,"name":"Car loan","type":"loan","currency":"USD","principal":15000,"annualRate":5.9,"startDate":"2026-05-15",
            "extraPayment":25}
            """#.utf8))
            try await api.updateLoan(WealthModel.extraUpdate(loan, adding: 200))
            #expect(StubProtocol.sent.last?.method == "PUT" && StubProtocol.sent.last?.path == "/api/loans")
            let sent = body()
            #expect(Set(sent.keys) == ["id", "extraPayment"])
            #expect(sent["extraPayment"] as? Double == 225)
        }
    }
}

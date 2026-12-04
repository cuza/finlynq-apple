import Foundation
import Testing
@testable import Finlynq

/// New loan and Edit loan: the live summary, the length as the server stores it, and the bodies each sends.
@MainActor
struct LoanFormTests {
    private func day(_ text: String) -> Date { APIDate.parse(text)! }

    private func loan(_ fields: String, frequency: String = "monthly") throws -> Loan {
        let json = #"{"id":317,"name":"Model 3 lease","currency":"USD","principal":48000,"annualRate":4.9,"startDate":"2025-12-01","#
            + #""paymentFrequency":"\#(frequency)","extraPayment":0,\#(fields)}"#
        return try JSONDecoder().decode(Loan.self, from: Data(json.utf8))
    }

    /// A balloon lease set by its payment, as LoanEditorBalloon.dc.html shows it.
    private func lease() throws -> Loan {
        try loan(#""type":"Car lease","label":"Car lease","repayment":"balloon","residualValue":22000,"paymentAmount":780,"#
            + #""accountId":4104"#)
    }

    private func json(_ body: some Encodable) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: Any] ?? [:]
    }

    private func form(principal: String, rate: String, start: String = "2026-01-15") -> LoanForm {
        var form = LoanForm(today: day(start))
        (form.name, form.principal, form.rate) = ("Honda Civic", principal, rate)
        return form
    }

    // MARK: Summary

    @Test func theSummaryMatchesTheServersCalculator() throws {
        // LoanEditor.dc.html: $32,000 at 6.4% over 5 years.
        var form = form(principal: "32,000", rate: "6.4")
        (form.length, form.unit) = ("5", .years)
        let standard = try #require(form.summary).get()
        #expect(standard.payments == 60 && standard.payment == 624.62 && standard.totalInterest == 5477.14)
        #expect(standard.first == day("2026-02-15") && standard.payoff == day("2031-01-15"))
        #expect(LoanSummaryCard.lines(standard, frequency: "monthly", currency: "USD")
            == ["60 monthly payments of \(624.62.money("USD"))", "First Feb 15, 2026 \u{00B7} paid off Jan 2031",
                "\(5477.14.money("USD")) interest in total"])

        // MacLoanEditor.dc.html: a balloon of $14,500 after 48 payments at 4.9%.
        form.balloon = true
        (form.endPayment, form.rate, form.length, form.unit) = ("14500", "4.9", "48", .payments)
        let balloon = try #require(form.summary).get()
        #expect(balloon.payments == 48 && balloon.payment == 461.43 && balloon.totalInterest == 4648.58 && balloon.endPayment == 14500)

        // LoanEditorBalloon.dc.html: set by a $780 payment, so the length is worked out.
        var edit = LoanForm(loan: try lease(), today: day("2026-11-09"))
        #expect(edit.setBy == .amount && edit.payment == "780" && edit.balloon && edit.endPayment == 22000.0.formatted())
        let byPayment = try #require(edit.summary).get()
        #expect(byPayment.payments == 41 && byPayment.payment == 780 && byPayment.totalInterest == 5972.62)
        #expect(LoanSummaryCard.lines(byPayment, frequency: "monthly", currency: "USD")[1]
            == "Then \(22000.0.wholeMoney("USD")) at the end \u{00B7} paid off May 2029")

        // A payment that doesn't cover the first payment's interest never pays off.
        edit.payment = "100"
        #expect(throws: LoanFormError.self) { try #require(edit.summary).get() }
        // Nothing to show until there's a length or a payment.
        edit.payment = ""
        #expect(edit.summary == nil)
    }

    @Test func paymentDatesFollowTheFrequency() throws {
        let start = day("2026-01-31")
        #expect(LoanForm.paymentDate(start, 1, frequency: "monthly") == day("2026-02-28"), "months clamp to the last day")
        #expect(LoanForm.paymentDate(start, 2, frequency: "monthly") == day("2026-03-31"))
        #expect(LoanForm.paymentDate(start, 1, frequency: "biweekly") == day("2026-02-14"))
        #expect(LoanForm.paymentDate(start, 1, frequency: "semi_monthly") == day("2026-02-15"))
        #expect(LoanForm.paymentDate(start, 2, frequency: "semi_monthly") == day("2026-02-28"))
        #expect(LoanForm.paymentDate(start, 1, frequency: "quarterly") == day("2026-04-30"))
        // 78 payments every 2 weeks: 78 rows.
        var form = form(principal: "20000", rate: "5")
        (form.frequency, form.length, form.unit) = ("biweekly", "78", .payments)
        #expect(try #require(form.summary).get().payments == 78)
    }

    @Test func theLengthIsSentAsMonthsOrAnExactCount() {
        var form = form(principal: "1000", rate: "5")
        (form.length, form.unit) = ("5", .years)
        #expect(form.term == (60, nil))
        form.length = "2.5"
        #expect(form.term == (30, nil))
        // A fraction of a month becomes an exact count at the frequency.
        form.length = "0.3"
        #expect(form.term == (nil, 4))
        (form.length, form.unit) = ("78", .payments)
        #expect(form.term == (nil, 78))
        (form.length, form.unit) = ("18", .months)
        #expect(form.term == (18, nil))
        form.setBy = .amount
        #expect(form.term == (nil, nil))
    }

    // MARK: New loan

    @Test func aNewBalloonLoanSendsItsEndPaymentAndExactCount() throws {
        var form = form(principal: "32000", rate: "4.9", start: "2026-12-01")
        (form.label, form.accountId, form.balloon, form.endPayment) = (" Car  lease ", 4104, true, "14,500")
        (form.frequency, form.length, form.unit, form.interestCategoryId, form.note) = ("biweekly", "104", .payments, 8490, "Dealer")
        let body = try json(form.input(currency: "CAD").get())
        #expect(body["name"] as? String == "Honda Civic" && body["currency"] as? String == "CAD")
        #expect(body["label"] as? String == "Car lease" && body["type"] as? String == "Car lease", "older servers need type")
        #expect(body["repayment"] as? String == "balloon" && body["residualValue"] as? Double == 14500)
        #expect(body["paymentCount"] as? Int == 104 && body["termMonths"] as? Int == 48, "older servers read the months")
        #expect(body["paymentFrequency"] as? String == "biweekly" && body["startDate"] as? String == "2026-12-01")
        #expect(body["interestCategoryId"] as? Int == 8490 && body["note"] as? String == "Dealer")
        #expect(body["paymentAmount"] == nil && body["accountId"] as? Int == 4104)
    }

    @Test func aNewStandardLoanByPaymentSendsNoEndPayment() throws {
        var form = form(principal: "15000", rate: "5.9")
        (form.label, form.endPayment, form.setBy, form.payment) = ("", "4000", .amount, "352")
        let body = try json(form.input(currency: "USD").get())
        #expect(body["label"] as? String == "Loan" && body["repayment"] as? String == "standard")
        #expect(body["residualValue"] == nil && body["paymentAmount"] as? Double == 352)
        #expect(body["termMonths"] == nil && body["paymentCount"] == nil && body["note"] == nil)
    }

    @Test func theFormSaysWhatIsMissing() {
        var form = form(principal: "32000", rate: "6.4")
        form.length = "5"
        #expect(form.problem == nil)
        form.name = " "
        #expect(form.problem == "Give the loan a name.")
        form.name = "Car"
        (form.balloon, form.endPayment) = (true, "")
        #expect(form.problem == "Enter the end payment.")
        form.endPayment = "40000"
        #expect(form.problem == "The end payment must be less than the amount borrowed.")
        (form.balloon, form.length) = (false, "")
        #expect(form.problem == "Enter how long the loan runs.")
        (form.setBy, form.payment) = (.amount, "0")
        #expect(form.problem == "Enter the payment amount.")
        (form.payment, form.rate) = ("600", "120")
        #expect(form.problem == "The rate must be 100% or less.")
        if case .failure(let error) = form.input(currency: "USD") { #expect(error.message == "The rate must be 100% or less.") }
    }

    // MARK: Edit loan

    @Test func anEditSendsOnlyWhatChangedAndKeepsTheEndPayment() throws {
        let saved = try lease()
        let original = LoanForm(loan: saved, today: day("2026-11-09"))
        var form = original
        form.rate = "5.25"
        // No repayment and no residual: the server keeps the balloon and its end payment.
        #expect(Set(try json(form.update(id: 317, from: original).get()).keys) == ["id", "annualRate"])

        form = original
        form.endPayment = "20000"
        let end = try json(form.update(id: 317, from: original).get())
        #expect(Set(end.keys) == ["id", "residualValue"] && end["residualValue"] as? Double == 20000)

        form = original
        form.balloon = false
        let standard = try json(form.update(id: 317, from: original).get())
        #expect(Set(standard.keys) == ["id", "repayment"] && standard["repayment"] as? String == "standard")

        form = original
        (form.label, form.accountId, form.principal, form.start) = ("Lease", nil, "50000", day("2026-01-01"))
        let terms = try json(form.update(id: 317, from: original).get())
        #expect(terms["label"] as? String == "Lease" && terms["type"] as? String == "Lease")
        #expect(terms["accountId"] is NSNull, "unlinks the account")
        #expect(terms["principal"] as? Double == 50000 && terms["startDate"] as? String == "2026-01-01")
    }

    @Test func changingHowPaymentsAreSetClearsTheOtherWay() throws {
        let original = LoanForm(loan: try lease(), today: day("2026-11-09"))
        var form = original
        (form.setBy, form.length, form.unit) = (.length, "48", .payments)
        let count = try json(form.update(id: 317, from: original).get())
        #expect(count["paymentCount"] as? Int == 48 && count["paymentAmount"] is NSNull && count["termMonths"] == nil)
        form.unit = .years
        form.length = "4"
        let years = try json(form.update(id: 317, from: original).get())
        #expect(years["termMonths"] as? Int == 48 && years["paymentAmount"] is NSNull && years["paymentCount"] == nil)

        let threeYears = try loan(#""type":"Loan","label":"Loan","repayment":"standard","termMonths":36"#)
        let byTerm = LoanForm(loan: threeYears, today: day("2026-11-09"))
        #expect(byTerm.unit == .years && byTerm.length == "3")
        form = byTerm
        (form.setBy, form.payment) = (.amount, "900")
        let amount = try json(form.update(id: 317, from: byTerm).get())
        #expect(amount["paymentAmount"] as? Double == 900 && amount["termMonths"] is NSNull && amount["paymentCount"] is NSNull)
    }

    @Test func aLoanOpensWithItsLengthAsEntered() throws {
        let weekly = try loan(#""type":"Loan","paymentCount":52,"termMonths":12"#, frequency: "weekly")
        let form = LoanForm(loan: weekly, today: day("2026-11-09"))
        #expect(form.unit == .payments && form.length == "52" && form.frequency == "weekly" && !form.balloon)
        let months = LoanForm(loan: try loan(#""type":"Loan","termMonths":30"#), today: day("2026-11-09"))
        #expect(months.unit == .months && months.length == "30" && months.label == "Loan")
        // A loan with a schedule uploaded on the website keeps it: no summary, and the payments aren't sent.
        var manual = LoanForm(loan: try loan(#""type":"Loan","termMonths":30,"scheduleMode":"manual""#), today: day("2026-11-09"))
        #expect(manual.summary == nil)
        manual.length = "40"
        #expect(Set(try json(manual.update(id: 317, from: months).get()).keys).isDisjoint(with: ["termMonths", "paymentCount"]))
    }
}

import Foundation

/// The New loan and Edit loan form's fields, the request each sends and the live summary under the form
/// (LoanEditor.dc.html, LoanEditorBalloon.dc.html, MacLoanEditor.dc.html). The length is set the way people know it,
/// "5 years", "60 months" or "78 payments", at any frequency, or by the payment amount. A length in payments is sent as
/// an exact `paymentCount`; years and months as `termMonths`. Interest is always a yearly rate on the balance owed.
nonisolated struct LoanForm: Equatable {
    enum SetBy: Hashable { case length, amount }
    enum Unit: String, CaseIterable { case years = "Years", months = "Months", payments = "Payments" }

    /// The label suggestions under the Label field. The user may type anything.
    static let suggestions = ["Mortgage", "Car loan", "Car lease", "Student loan", "Personal loan"]
    /// Each frequency key with its menu title and the word for one payment ("60 monthly payments").
    static let frequencies = [
        ("weekly", "Weekly", "weekly"), ("biweekly", "Every 2 weeks", "every-2-week"),
        ("semi_monthly", "Twice a month", "twice-a-month"), ("monthly", "Monthly", "monthly"),
        ("quarterly", "Every 3 months", "quarterly"), ("annual", "Once a year", "yearly")
    ]

    var name = ""
    var label = ""
    var accountId: Int?
    var balloon = false
    var principal = ""
    /// A balloon loan's lump sum, paid with the last payment.
    var endPayment = ""
    var start: Date
    var frequency = "monthly"
    var setBy = SetBy.length
    var length = ""
    var unit = Unit.years
    var payment = ""
    var extra = "0"
    var rate = ""
    var interestCategoryId: Int?
    var note = ""
    /// The loan follows a schedule uploaded on the website, or interest set as a flat or total amount there. The form
    /// keeps those as they are and shows no summary.
    private(set) var setOnWeb = false

    private static let plain = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...4))
    private static func text(_ value: Double?) -> String { value.map { $0.formatted(plain) } ?? "" }

    /// A blank form starting `today`, or the saved loan's fields (as `loanFormFromLoan` seeds the web form).
    init(loan: Loan? = nil, today: Date) {
        start = today
        guard let loan else { return }
        name = loan.name ?? ""
        label = loan.label ?? loan.type
        accountId = loan.accountId
        balloon = loan.repayment == "balloon" || (loan.residualValue ?? 0) > 0
        principal = Self.text(loan.principal)
        endPayment = Self.text(loan.residualValue)
        start = APIDate.parse(loan.startDate) ?? today
        frequency = Self.frequencies.contains { $0.0 == loan.paymentFrequency } ? loan.paymentFrequency ?? "monthly" : "monthly"
        extra = Self.text(loan.extraPayment ?? 0)
        rate = Self.text(loan.annualRate)
        interestCategoryId = loan.interestCategoryId
        note = loan.note?.readable ?? ""
        setOnWeb = loan.scheduleMode == "manual" || ["flat", "total"].contains(loan.interestMethod ?? "rate")
        if let amount = loan.paymentAmount, amount > 0, loan.termMonths == nil, loan.paymentCount == nil {
            setBy = .amount
            payment = Self.text(amount)
        } else if let count = loan.paymentCount {
            (length, unit) = (String(count), .payments)
        } else if let months = loan.termMonths, months > 0, months % 12 == 0 {
            (length, unit) = (String(months / 12), .years)
        } else {
            (length, unit) = (loan.termMonths.map(String.init) ?? "", .months)
        }
    }

    static func periodsPerYear(_ frequency: String) -> Double {
        ["weekly": 52, "biweekly": 26, "semi_monthly": 24, "quarterly": 4, "annual": 1][frequency] ?? 12
    }

    private static func number(_ text: String) -> Double? {
        AddModel.number(text).map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    /// The label as the server stores it: trimmed, inner spaces folded, at most 60 characters, "Loan" when empty.
    var trimmedLabel: String {
        let words = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? "Loan" : String(words.prefix(60))
    }

    /// The length as the server stores it: whole months as `termMonths`, anything else as an exact `paymentCount`.
    var term: (months: Int?, count: Int?) {
        guard setBy == .length, let value = Self.number(length), value > 0 else { return (nil, nil) }
        switch unit {
        case .payments: return (nil, Int(value.rounded()))
        case .months: return (Int(value.rounded()), nil)
        case .years:
            let months = value * 12
            if abs(months - months.rounded()) < 0.001 { return (Int(months.rounded()), nil) }
            return (nil, max(1, Int((value * Self.periodsPerYear(frequency)).rounded())))
        }
    }

    /// The first field that isn't valid, as a sentence to show under the form.
    var problem: String? {
        let amount = Self.number(principal) ?? 0
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the loan a name." }
        if amount <= 0 { return "Enter the amount borrowed." }
        if balloon {
            let end = Self.number(endPayment) ?? 0
            if end <= 0 { return "Enter the end payment." }
            if end >= amount { return "The end payment must be less than the amount borrowed." }
        }
        if !setOnWeb {
            if setBy == .length, (Self.number(length) ?? 0) <= 0 { return "Enter how long the loan runs." }
            if setBy == .amount, (Self.number(payment) ?? 0) <= 0 { return "Enter the payment amount." }
        }
        if !extra.trimmingCharacters(in: .whitespaces).isEmpty, Self.number(extra) == nil { return "Extra must be 0 or more." }
        guard let annual = Self.number(rate) else { return "Enter the yearly rate." }
        if annual > 100 { return "The rate must be 100% or less." }
        return nil
    }

    // MARK: Requests

    /// New loan's `POST /api/loans` in `currency` (the linked account's), or why it can't be saved. The label goes as
    /// `type` too, which older servers require. A count of payments also sends its length in whole months, for older
    /// servers that don't know `paymentCount`; newer ones work the months out from the count.
    func input(currency: String) -> Result<LoanInput, LoanFormError> {
        if let problem { return .failure(.init(problem)) }
        let term = term
        let ppy = Self.periodsPerYear(frequency)
        return .success(LoanInput(
            name: name.trimmingCharacters(in: .whitespaces), type: trimmedLabel, label: trimmedLabel,
            repayment: balloon ? "balloon" : "standard", accountId: accountId, currency: currency,
            principal: Self.number(principal) ?? 0, annualRate: Self.number(rate) ?? 0,
            termMonths: term.months ?? term.count.map { max(1, Int((Double($0) * 12 / ppy).rounded())) },
            paymentCount: term.count, startDate: APIDate.string(start),
            paymentAmount: setBy == .amount ? Self.number(payment) : nil, paymentFrequency: frequency,
            extraPayment: Self.number(extra) ?? 0, residualValue: balloon ? Self.number(endPayment) : nil,
            interestCategoryId: interestCategoryId, note: note.isEmpty ? nil : note
        ))
    }

    /// Edit loan's `PUT /api/loans`: only what changed from `original`, the form as the loan opened, so fields edited
    /// on the website stay as they are. `repayment` goes only when Standard or Balloon changed: without it the server
    /// keeps the loan's repayment and end payment. Changing how payments are set clears the other way.
    func update(id: Int, from original: LoanForm) -> Result<LoanUpdate, LoanFormError> {
        if let problem { return .failure(.init(problem)) }
        var update = LoanUpdate(id: id)
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if trimmedName != original.name { update.name = trimmedName }
        if trimmedLabel != original.trimmedLabel { (update.label, update.type) = (trimmedLabel, trimmedLabel) }
        if accountId != original.accountId { update.accountId = .some(accountId) }
        if balloon != original.balloon { update.repayment = balloon ? "balloon" : "standard" }
        if balloon, balloon != original.balloon || endPayment != original.endPayment { update.residualValue = Self.number(endPayment) }
        if interestCategoryId != original.interestCategoryId { update.interestCategoryId = .some(interestCategoryId) }
        if note != original.note { update.note = note }
        addTermChanges(to: &update, from: original)
        return .success(update)
    }

    /// The amount, start, frequency, payments, extra and rate that changed from `original`.
    private func addTermChanges(to update: inout LoanUpdate, from original: LoanForm) {
        if principal != original.principal { update.principal = Self.number(principal) }
        if start != original.start { update.startDate = APIDate.string(start) }
        if frequency != original.frequency { update.paymentFrequency = frequency }
        let payments = (setBy, length, unit, payment)
        if !setOnWeb, payments != (original.setBy, original.length, original.unit, original.payment) {
            let term = term
            switch (setBy, term.count) {
            case (.amount, _):
                (update.paymentAmount, update.termMonths, update.paymentCount) = (Self.number(payment), .some(nil), .some(nil))
            case (.length, let count?):
                (update.paymentCount, update.paymentAmount) = (count, .some(nil))
            case (.length, nil):
                // A term alone also clears a saved count.
                (update.termMonths, update.paymentAmount) = (term.months, .some(nil))
            }
        }
        if extra != original.extra { update.extraPayment = Self.number(extra) ?? 0 }
        if rate != original.rate { update.annualRate = Self.number(rate) }
    }

    // MARK: Summary

    /// What the form will save: the number and size of payments, the end payment, the payoff date and the interest.
    struct Summary: Equatable {
        let payments: Int
        let payment: Double
        let endPayment: Double
        let totalInterest: Double
        let first: Date
        let payoff: Date
    }

    /// The summary, or why the terms don't work. Nil until the amount and a length or payment are filled in, and for a
    /// loan whose terms are set on the website.
    var summary: Result<Summary, LoanFormError>? {
        guard !setOnWeb, let amount = Self.number(principal), amount > 0, let annual = Self.number(rate) else { return nil }
        let term = term
        let ppy = Self.periodsPerYear(frequency)
        let periods = term.count.map { max(1, $0) } ?? term.months.map { max(1, Int((Double($0) * ppy / 12).rounded())) }
        let perPayment = setBy == .amount ? Self.number(payment).flatMap { $0 > 0 ? $0 : nil } : nil
        guard periods != nil || perPayment != nil else { return nil }
        return schedule(principal: amount, annualRate: annual, periods: periods, payment: perPayment,
                        residual: balloon ? max(0, Self.number(endPayment) ?? 0) : 0)
    }

    /// A port of the server's calculator (`buildLoanSchedule` with interest on the balance owed), so the summary
    /// shows what the server will save. The payment is the one that brings the loan to `residual` over the length,
    /// unless `payment` is given; each period's interest is the balance times the yearly rate over the periods a year.
    /// The form's frequency, extra payment and start date apply.
    private func schedule(
        principal: Double, annualRate: Double, periods: Int?, payment given: Double?, residual: Double
    ) -> Result<Summary, LoanFormError> {
        let ppy = Self.periodsPerYear(frequency)
        let extra = max(0, Self.number(extra) ?? 0)
        let rate = annualRate / 100 / ppy
        guard residual < principal else { return .failure(.init("The end payment must be less than the amount borrowed.")) }
        let payment: Double
        if let given {
            payment = given
            guard payment + extra > principal * rate else {
                return .failure(.init("The payment doesn't cover the first payment's interest, so the loan never gets paid off."))
            }
        } else {
            guard let periods else { return .failure(.init("Enter how long the loan runs.")) }
            payment = Self.periodPayment(principal, rate: rate, periods: periods, residual: residual)
        }
        var balance = principal
        var interestTotal = 0.0
        var dates: [Date] = []
        while balance - residual > 0.01 {
            guard dates.count < Int(ppy) * 100 else {
                return .failure(.init("The payment barely covers the interest, so the loan would take over 100 years."))
            }
            let interest = balance * rate
            balance -= min(payment - interest + extra, balance - residual)
            interestTotal += interest
            dates.append(Self.paymentDate(start, dates.count + 1, frequency: frequency))
        }
        guard let first = dates.first, let last = dates.last else { return .failure(.init("Enter the amount borrowed.")) }
        return .success(Summary(payments: dates.count, payment: Self.cents(payment), endPayment: residual,
                                totalInterest: Self.cents(interestTotal), first: first, payoff: last))
    }

    /// The level payment that takes `principal` down to `residual` over `periods` at `rate` a period.
    static func periodPayment(_ principal: Double, rate: Double, periods: Int, residual: Double) -> Double {
        let count = Double(periods)
        guard rate > 0 else { return (principal - residual) / count }
        return (principal - residual / pow(1 + rate, count)) * rate / (1 - pow(1 + rate, -count))
    }

    /// Payment `index` (1-based) after `start`, as the server dates it. Months clamp to the month's last day, and twice
    /// a month alternates 15 days after the start day with the start day of the next month.
    static func paymentDate(_ start: Date, _ index: Int, frequency: String) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        let months = { (count: Int) in calendar.date(byAdding: .month, value: count, to: start) ?? start }
        switch frequency {
        case "weekly": return calendar.date(byAdding: .day, value: 7 * index, to: start) ?? start
        case "biweekly": return calendar.date(byAdding: .day, value: 14 * index, to: start) ?? start
        case "semi_monthly":
            return index % 2 == 1 ? calendar.date(byAdding: .day, value: 15, to: months((index - 1) / 2)) ?? start : months(index / 2)
        case "quarterly": return months(3 * index)
        case "annual": return months(12 * index)
        default: return months(index)
        }
    }

    private static func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}

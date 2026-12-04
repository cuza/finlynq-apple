import Foundation

/// Words and labels for the forecast screens: months, lengths, money, and what each event and layer kind is called.
enum ForecastText {
    static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "Nov 2066" for `2066-11`.
    static func monthLong(_ month: String) -> String {
        let index = (Int(month.dropFirst(5).prefix(2)) ?? 1) - 1
        return "\(monthNames[max(0, min(11, index))]) \(month.prefix(4))"
    }

    static func monthName(_ month: String) -> String { monthNames[max(0, min(11, (Int(month.dropFirst(5).prefix(2)) ?? 1) - 1))] }

    static func year(_ month: String) -> Int { Int(month.prefix(4)) ?? 0 }

    /// "40 years", "1 year" or "3 months".
    static func horizon(_ months: Int) -> String {
        if months % 12 == 0 { return months == 12 ? "1 year" : "\(months / 12) years" }
        return months == 1 ? "1 month" : "\(months) months"
    }

    /// "40y" for the length chips.
    static func horizonShort(_ months: Int) -> String { months % 12 == 0 ? "\(months / 12)y" : "\(months) mo" }

    /// Whole units with a true minus sign.
    static func money(_ amount: Double, _ currency: String) -> String { MoneyText.format(amount, currency: currency, cents: false) }

    static func signed(_ amount: Double, _ currency: String) -> String {
        MoneyText.format(amount, currency: currency, signed: true, cents: false)
    }

    /// "Version 3", "Nov 28, 10:11 AM" from a server time stamp.
    static func stamp(_ iso: String, time: Bool = true) -> String {
        let formatter = ISO8601DateFormatter.forecast
        let date = formatter.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return String(iso.prefix(10)) }
        return time ? date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            : date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    // MARK: Events

    struct Kind {
        let kind: String
        let title: String
        let hint: String
        let help: String
        let symbol: String
    }

    static let kinds: [Kind] = [
        Kind(kind: "one_off", title: "One-off amount", hint: "A bonus, a gift, a big purchase",
             help: "Money in or out once: an inheritance, a wedding, a car bought in cash.", symbol: "arrow.up.arrow.down"),
        Kind(kind: "recurring_item", title: "New monthly cost or income", hint: "Daycare, a side job",
             help: "A new income or expense every month for a while: daycare, side income.", symbol: "repeat"),
        Kind(kind: "income_change", title: "Pay change", hint: "A raise, a new job, part time",
             help: "A raise, a pay cut, or no income for a few months.", symbol: "chart.line.uptrend.xyaxis"),
        Kind(kind: "extra_debt_payment", title: "Extra loan payment", hint: "Monthly or one time",
             help: "Pay more on one loan, once or every month.", symbol: "plus"),
        Kind(kind: "refinance", title: "Refinance", hint: "A new rate or term",
             help: "A new rate and term for one of your loans from a month.", symbol: "arrow.triangle.2.circlepath"),
        Kind(kind: "debt_strategy", title: "Debt payoff plan", hint: "Snowball or avalanche",
             help: "An extra amount every month at your loans, snowball or avalanche.", symbol: "list.number"),
        Kind(kind: "buy_home", title: "Buy a home", hint: "Down payment and mortgage",
             help: "Down payment, a mortgage, the home as an asset, yearly costs, rent stopping.", symbol: "house"),
        Kind(kind: "new_loan", title: "New loan", hint: "A car, a line of credit",
             help: "Borrow in this scenario (your real loans don't change).", symbol: "car"),
        Kind(kind: "move_money", title: "Save into investments", hint: "Move cash every month",
             help: "Save into investments (or take money out), once or every month.", symbol: "chart.bar"),
        Kind(kind: "retire", title: "Retire", hint: "Pay stops, pensions start, investments pay the rest. Shows how long your money lasts.",
             help: "Income stops, spending changes, pensions start, and investments pay for the rest.", symbol: "clock")
    ]

    static func kind(_ kind: String) -> Kind { kinds.first { $0.kind == kind } ?? kinds[0] }

    /// The picker's groups, as the web's Add event dialog has them. Retire stands apart below them.
    static let pickerGroups: [(String, [String])] = [
        ("Money in or out", ["one_off", "recurring_item", "income_change"]),
        ("Debt", ["extra_debt_payment", "refinance", "debt_strategy"]),
        ("Big moves", ["buy_home", "new_loan", "move_money"])
    ]

    /// A new event of `kind` with the web's starting amounts.
    static func newEvent(_ kind: String, month: String, loans: [String]) -> ForecastEvent {
        let loan = loans.first ?? "debt:0"
        let params: ForecastEvent.Params = switch kind {
        case "recurring_item": .recurringItem(.init(type: .expense, amount: 500, growthPct: 0))
        case "income_change": .incomeChange(.init(operation: "scale", value: 1.03))
        case "move_money": .moveMoney(.init(direction: "to_investments", amount: 500))
        case "extra_debt_payment": .extraDebtPayment(.init(loanKey: loan, amount: 200))
        case "new_loan": .newLoan(.init(principal: 20000, annualRatePct: 6, termMonths: 60))
        case "refinance": .refinance(.init(loanKey: loan, annualRatePct: 4, termMonths: 240))
        case "buy_home": .buyHome(.init(price: 500_000, downPayment: 100_000, mortgageRatePct: 5, mortgageTermMonths: 300))
        case "debt_strategy": .debtStrategy(.init(method: "avalanche", extraPerMonth: 300))
        case "retire": .retire(.init(spendingFactor: 0.8))
        default: .oneOff(.init(direction: "out", amount: 1000))
        }
        let id = "\(kind)-\(UUID().uuidString.prefix(6).lowercased())"
        return ForecastEvent(id: id, label: Self.kind(kind).title, month: month, params: params)
    }

    /// The row's second line: "$300 a month on Car loan", "$18,000 out, once", "Spending 70%, 2 pensions".
    static func summary(_ event: ForecastEvent, currency: String, loanName: (String) -> String) -> String {
        func cash(_ amount: Double) -> String { money(amount, currency) }
        func until(_ month: String?) -> String { month.map { " to \(monthLong($0))" } ?? "" }
        func often(_ frequency: String) -> String { frequency == "once" ? ", once" : " a month" }
        switch event.params {
        case .oneOff(let item): return "\(cash(item.amount)) \(item.direction == "in" ? "in" : "out"), once"
        case .recurringItem(let item): return "\(cash(item.amount)) a month\(item.type == .income ? " in" : "")\(until(item.toMonth))"
        case .incomeChange(let item):
            let what = item.operation == "scale" ? "Pay \(percentChange(item.value))" : "Pay \(cash(item.value)) a month"
            return what + until(item.toMonth)
        case .moveMoney(let item):
            let way = item.direction == "to_investments" ? "" : " out of investments"
            return "\(cash(item.amount))\(often(item.frequency))\(way)\(until(item.toMonth))"
        case .extraDebtPayment(let item): return "\(cash(item.amount))\(often(item.frequency)) on \(loanName(item.loanKey))"
        case .newLoan(let item): return "\(cash(item.principal)) at \(number(item.annualRatePct))% over \(horizon(item.termMonths))"
        case .refinance(let item): return "\(loanName(item.loanKey)) at \(number(item.annualRatePct))% over \(horizon(item.termMonths))"
        case .buyHome(let item): return "\(cash(item.price)) home, \(cash(item.downPayment)) down"
        case .debtStrategy(let item):
            return "\(item.method == "snowball" ? "Snowball" : "Avalanche"), \(cash(item.extraPerMonth)) extra a month"
        case .retire(let item):
            let count = item.pensions.count
            let pensions = count == 0 ? "" : ", \(count) pension\(count == 1 ? "" : "s")"
            return "Spending \(Int((item.spendingFactor * 100).rounded()))%\(pensions)"
        }
    }

    /// "+3%" for a factor of 1.03.
    static func percentChange(_ factor: Double) -> String {
        let pct = (factor - 1) * 100
        return (pct >= 0 ? "+" : "\u{2212}") + number(abs(pct)) + "%"
    }

    /// A number without trailing zeros: 2.5, 6, 0.25.
    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
}

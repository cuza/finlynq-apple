import SwiftUI

// Each event kind's own rows, with the web's fields.
extension ForecastEventEditor {
    /// A binding to the draft's params of one kind; the setter keeps the kind.
    private func params<T>(_ read: @escaping (ForecastEvent.Params) -> T?, _ write: @escaping (T) -> ForecastEvent.Params,
                           _ fallback: T) -> Binding<T> {
        Binding { read(draft.params) ?? fallback } set: { draft.params = write($0) }
    }

    @ViewBuilder var kindFields: some View {
        switch draft.params {
        case .oneOff: oneOff
        case .recurringItem: recurring
        case .incomeChange: incomeChange
        case .moveMoney: moveMoney
        case .extraDebtPayment: extraPayment
        case .newLoan: newLoan
        case .refinance: refinance
        case .buyHome: buyHome
        case .debtStrategy: strategy
        case .retire: ForecastRetireFields(editor: self, retire: params({ if case .retire(let item) = $0 { item } else { nil } },
                                                                        { .retire($0) }, .init()))
        }
    }

    private var oneOff: some View {
        let value = params({ if case .oneOff(let item) = $0 { item } else { nil } }, { .oneOff($0) }, .init(direction: "out", amount: 0))
        return Section("Amount") {
            Picker("Direction", selection: value.direction) { Text("Money out").tag("out"); Text("Money in").tag("in") }
                .pickerStyle(.segmented).labelsHidden()
            ForecastNumberRow(title: "Amount", value: value.amount, currency: currency)
        }
    }

    private var recurring: some View {
        let value = params({ if case .recurringItem(let item) = $0 { item } else { nil } }, { .recurringItem($0) },
                           .init(type: .expense, amount: 0))
        return Section {
            Picker("Type", selection: value.type) { Text("Cost").tag(ForecastLineType.expense); Text("Income")
                .tag(ForecastLineType.income) }
                .pickerStyle(.segmented).labelsHidden()
            ForecastNumberRow(title: "Per month", value: value.amount, currency: currency)
            ForecastOptionalMonthField(title: "To", month: value.toMonth, start: draft.month)
            Toggle("Grows with inflation", isOn: Binding { value.wrappedValue.growthPct == nil } set: {
                value.wrappedValue.growthPct = $0 ? nil : 0
            })
            .tint(Theme.positiveBar)
        } header: { Text("Amount") } footer: { Text("Off keeps the same amount every month.") }
    }

    private var incomeChange: some View {
        let value = params({ if case .incomeChange(let item) = $0 { item } else { nil } }, { .incomeChange($0) },
                           .init(operation: "scale", value: 1))
        let percent = Binding { (value.wrappedValue.value - 1) * 100 } set: { value.wrappedValue.value = 1 + $0 / 100 }
        return Group {
            Section("Change") {
                Picker("How", selection: value.operation) { Text("By a percent").tag("scale"); Text("To an amount").tag("set") }
                    .pickerStyle(.segmented).labelsHidden()
                if value.wrappedValue.operation == "scale" {
                    ForecastNumberRow(title: "Change", value: percent, unit: "%")
                } else {
                    ForecastNumberRow(title: "Per month", value: value.value, currency: currency)
                }
                ForecastOptionalMonthField(title: "To", month: value.toMonth, start: draft.month)
            }
            Section {
                ForecastLineChecklist(lines: incomeLines, keys: value.lineKeys)
            } header: { Text("Income that changes") } footer: { Text("None ticked changes all income. 0 to an amount is no income.") }
        }
    }

    private var moveMoney: some View {
        let value = params({ if case .moveMoney(let item) = $0 { item } else { nil } }, { .moveMoney($0) },
                           .init(direction: "to_investments", amount: 0))
        return Section("Amount") {
            Picker("Direction", selection: value.direction) {
                Text("Into investments").tag("to_investments"); Text("Out of them").tag("from_investments")
            }
            .pickerStyle(.segmented).labelsHidden()
            frequency(value.frequency)
            ForecastNumberRow(title: "Amount", value: value.amount, currency: currency)
            if value.wrappedValue.frequency == "monthly" {
                ForecastOptionalMonthField(title: "To", month: value.toMonth, start: draft.month)
            }
        }
    }

    private var extraPayment: some View {
        let value = params({ if case .extraDebtPayment(let item) = $0 { item } else { nil } }, { .extraDebtPayment($0) },
                           .init(loanKey: "", amount: 0))
        return Section("Payment") {
            loanPicker(value.loanKey)
            frequency(value.frequency)
            ForecastNumberRow(title: "Extra", value: value.amount, currency: currency)
            if value.wrappedValue.frequency == "monthly" {
                ForecastOptionalMonthField(title: "To", month: value.toMonth, start: draft.month)
            }
        }
    }

    private var newLoan: some View {
        let value = params({ if case .newLoan(let item) = $0 { item } else { nil } }, { .newLoan($0) },
                           .init(principal: 0, annualRatePct: 0, termMonths: 60))
        return Section {
            ForecastNumberRow(title: "Borrow", value: value.principal, currency: currency)
            ForecastNumberRow(title: "Rate", value: value.annualRatePct, unit: "% a year")
            term(value.termMonths)
            Toggle("Money goes into cash", isOn: value.cashIn).tint(Theme.positiveBar)
        } header: { Text("Loan") } footer: { Text("Off when the loan pays for something directly, such as a car.") }
    }

    private var refinance: some View {
        let value = params({ if case .refinance(let item) = $0 { item } else { nil } }, { .refinance($0) },
                           .init(loanKey: "", annualRatePct: 0, termMonths: 240))
        return Section("New terms") {
            loanPicker(value.loanKey)
            ForecastNumberRow(title: "Rate", value: value.annualRatePct, unit: "% a year")
            term(value.termMonths)
        }
    }

    private var buyHome: some View {
        let value = params({ if case .buyHome(let item) = $0 { item } else { nil } }, { .buyHome($0) },
                           .init(price: 0, downPayment: 0, mortgageRatePct: 0, mortgageTermMonths: 300))
        return Group {
            Section("Home") {
                ForecastNumberRow(title: "Price", value: value.price, currency: currency)
                ForecastNumberRow(title: "Down payment", value: value.downPayment, currency: currency)
                ForecastNumberRow(title: "Mortgage rate", value: value.mortgageRatePct, unit: "% a year")
                term(value.mortgageTermMonths)
                ForecastNumberRow(title: "Yearly costs", value: value.yearlyCostsPct, unit: "% of price")
            }
            Section {
                ForecastLineChecklist(lines: expenseLines, keys: value.stopLineKeys)
            } header: { Text("Costs that stop") } footer: { Text("Usually rent. Tax, insurance and upkeep grow with inflation.") }
        }
    }

    private var strategy: some View {
        let value = params({ if case .debtStrategy(let item) = $0 { item } else { nil } }, { .debtStrategy($0) },
                           .init(method: "avalanche", extraPerMonth: 0))
        return Section {
            ForecastChoiceRow(title: "Avalanche", detail: "Highest rate first, the least interest.",
                              selected: value.wrappedValue.method == "avalanche") { value.wrappedValue.method = "avalanche" }
            ForecastChoiceRow(title: "Snowball", detail: "Smallest balance first, quick wins.",
                              selected: value.wrappedValue.method == "snowball") { value.wrappedValue.method = "snowball" }
            ForecastNumberRow(title: "Extra a month", value: value.extraPerMonth, currency: currency)
        } header: { Text("Order") } footer: { Text("When a loan is paid off, its payment moves to the next one.") }
    }

    private func frequency(_ value: Binding<String>) -> some View {
        Picker("How often", selection: value) { Text("Every month").tag("monthly"); Text("Once").tag("once") }
            .pickerStyle(.segmented).labelsHidden()
    }

    private func loanPicker(_ key: Binding<String>) -> some View {
        Picker("Loan", selection: key) {
            ForEach(loans, id: \.key) { Text($0.label).tag($0.key) }
        }
    }

    /// A term in years and months.
    private func term(_ months: Binding<Int>) -> some View {
        let years = Binding { Double(months.wrappedValue) / 12 } set: { months.wrappedValue = max(1, Int(($0 * 12).rounded())) }
        return ForecastNumberRow(title: "Length", value: years, unit: "years")
    }
}

import Charts
import SwiftUI

/// Cash at the end of this month and the next two, to answer "will I have enough?". The forecast engine starts next
/// month, so what is left of this month comes from the budget page's figures.
nonisolated struct CashOutlook: Equatable {
    struct Month: Equatable, Identifiable {
        /// `YYYY-MM`.
        let id: String
        let cash: Double
    }

    let currency: String
    let today: Double
    /// Cards and other debts without a payment plan. Not taken out of the cash.
    let owed: Double
    let months: [Month]

    /// The first month that ends below zero.
    var short: Month? { months.first { $0.cash < 0 } }

    /// Nil when there is nothing to project: no cash account, or no income, spending or payment in any month.
    init?(_ run: ForecastRun, budget: BudgetMonth) {
        let inputs = run.inputs
        guard budget.currency == inputs.currency, budget.month < inputs.startMonth,
              inputs.accounts.contains(where: { $0.pool == .cash }) else { return nil }
        // The Baseline leaves a line without a budget blank, which would hide real spending: use its recent average.
        let history = ForecastLayer.History()
        var config = run.scenario
        config.horizonMonths = 2
        config.shortfall = .negative
        config.layers.append(ForecastLayer(id: "outlook-history", scope: .init(lineTypes: [.income, .expense]),
                                           operation: .fill, params: .history(history)))
        let result = ForecastEngine.runForecast(inputs, config)

        var figures: [String: any BudgetFigures] = [:]
        for group in budget.income + budget.spending {
            figures[group.key] = group
            for line in group.lines { figures[line.key] = line }
        }
        var rest = -budget.debt.reduce(0) { $0 + max(0, $1.planned - $1.paid) }
        for line in inputs.lines where line.type != .debt {
            guard let figure = figures[line.key] else { continue }
            let planned = figure.isBudgeted ? figure.available
                : ForecastLayers.historyValue(inputs, history, line.key, budget.month).value ?? 0
            let left = max(0, planned - figure.actual)
            rest += line.type == .income ? left : -left
        }
        guard rest != 0 || result.totals.income.contains(where: { $0 != 0 }) || result.totals.expense.contains(where: { $0 != 0 })
                || result.totals.debtPayment.contains(where: { $0 != 0 }) else { return nil }

        currency = inputs.currency
        today = result.opening.cash
        owed = result.opening.otherLiabilities
        months = [Month(id: budget.month, cash: today + rest)]
            + zip(result.months, result.balances.cash).map { Month(id: $0, cash: $1 + rest) }
    }
}

/// Home's "Cash outlook" card: whether cash lasts three months, and a bar for today and each month's end.
struct CashOutlookCard: View {
    let layout: HomeLayout
    let outlook: CashOutlook

    var body: some View {
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HomeCardHeader(title: "Cash outlook", link: ("Forecast", .forecast), layout: layout)
                headline
                chart
                Text(note).font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityIdentifier("cashOutlook")
    }

    private var headline: some View {
        let short = outlook.short
        let text = short.map {
            "Short by \(ForecastText.money(abs($0.cash), outlook.currency)) at the end of \(ForecastText.monthName($0.id))"
        } ?? "Covered through \(outlook.months.last.map { ForecastText.monthName($0.id) } ?? "")"
        return Label(text, systemImage: short == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(layout.rowTitle).monospacedDigit()
            .foregroundStyle(short == nil ? Theme.positive : Theme.negative)
    }

    private var chart: some View {
        let bars = [(label: "Today", cash: outlook.today)] + outlook.months.map { (label: ForecastText.monthName($0.id), cash: $0.cash) }
        return Chart(bars, id: \.label) { bar in
            BarMark(x: .value("End of", bar.label), y: .value("Cash", bar.cash), width: .ratio(0.55))
                .foregroundStyle(bar.cash < 0 ? Theme.overBar : Theme.positiveBar)
                .annotation(position: bar.cash < 0 ? .bottom : .top, spacing: 3) {
                    Text(bar.cash.compactMoney(outlook.currency)).font(.caption2.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(bar.cash < 0 ? Theme.negative : Theme.text)
                }
                .accessibilityLabel(bar.label == "Today" ? "Cash today" : "Cash at the end of \(bar.label)")
                .accessibilityValue(ForecastText.money(bar.cash, outlook.currency))
        }
        .chartXScale(domain: bars.map(\.label))
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks(position: .bottom) { AxisValueLabel() } }
        .frame(height: 140)
    }

    private var note: String {
        let source = "Month-end cash from your budgets, or your recent average where there is none, and loan payments."
        guard outlook.owed > 0 else { return source }
        return source + " Doesn't take out the \(ForecastText.money(outlook.owed, outlook.currency)) you owe on cards and other debts."
    }
}

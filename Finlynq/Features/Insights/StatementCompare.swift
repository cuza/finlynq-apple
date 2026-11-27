import Charts
import SwiftUI

/// iPad portrait (iPadPStatement.dc.html): the range's net savings over a chart of every column, then the category list
/// the iPad landscape and Mac layouts use. A wider `.medium` column, the iPhone Duo's open display in portrait
/// (DuoInnerStatement.dc.html), puts the figures to the left of the chart.
struct StatementCompare: View {
    let view: StatementView
    let statement: StatementView.Statement
    @Binding var quarterly: Bool
    @Binding var range: StatementView.Range

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SegmentBar("Range", options: [(StatementView.Range.thisYear, "This year"), (.lastYear, "Last year"), (.custom, "Custom")],
                           selection: $range)
                if range == .custom { Card(padding: 12) { view.customPickers } }
                summary
                if statement.income.isEmpty && statement.expenses.isEmpty {
                    EmptyState(title: "Nothing in this range", message: "No income or expenses between these dates.", symbol: "doc.text")
                } else {
                    StatementCategoryList(view: view, statement: statement).padding(.top, 4)
                    Text("Transfers between your accounts are left out.").font(.footnote).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }

    // MARK: Summary

    /// The summary card's width on iOS, measured. Nil until measured, and on the Mac.
    @State private var summaryWidth: CGFloat?
    /// The narrowest card that puts the figures beside the chart (DuoInnerStatement.dc.html, a 637pt card). iPad
    /// portrait's card (about 510pt) keeps them stacked.
    private static let splitWidth: CGFloat = 600

    private var summary: some View {
        let split = (summaryWidth ?? 0) >= Self.splitWidth
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack { rangeText; Spacer(); columnsToggle }
                if split {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 10) {
                            netLabel
                            net
                            Divider().padding(.vertical, 2)
                            VStack(alignment: .leading, spacing: 8) { figures }
                        }
                        .frame(maxWidth: 230, alignment: .leading)
                        VStack(alignment: .leading, spacing: 10) {
                            chart(height: 170)
                            legend
                        }
                    }
                } else {
                    netLabel
                    net
                    Divider().padding(.vertical, 2)
                    HStack(alignment: .top) {
                        figures
                        figure("A month", (statement.totalExpenses / Double(max(statement.months.count, 1))).wholeMoney(view.currency),
                               Theme.text, detail: "spent on average")
                    }
                    chart(height: 140)
                    HStack {
                        legend
                        Spacer()
                        if let partial = statement.columns.last, partial.isPartial {
                            Text("\(partialName(partial)) so far").font(.footnote).foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { summaryWidth = $0 }
        #endif
    }

    private var netLabel: some View {
        Text("Net savings").font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
    }

    /// "November" for a month column, "Q4" for a quarter.
    private func partialName(_ column: StatementModel.Column) -> String {
        column.months.count == 1 ? StatementModel.date(ofMonth: column.id).formatted(.dateTime.month(.wide)) : column.label
    }

    /// Month or Quarter. It sets the chart's bars and the list's average, so it sits on the card with the chart, as
    /// on iPhone.
    private var columnsToggle: some View {
        SegmentBar("Columns", options: [(false, "Month"), (true, "Quarter")], selection: $quarterly).fixedSize()
    }

    private var rangeText: some View {
        Text("\(view.rangeText) \u{00B7} \(view.currency)").font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit()
    }

    /// Net savings and the savings rate.
    @ViewBuilder private var net: some View {
        let net = statement.totalIncome - statement.totalExpenses
        let rate = StatementModel.savingsRate(income: statement.totalIncome, expenses: statement.totalExpenses)
        Text(MoneyText.format(net, currency: view.currency, signed: true, cents: false)).font(.system(size: 36, weight: .bold))
            .foregroundStyle(net >= 0 ? Theme.text : Theme.negative).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        if let rate {
            Chip(text: "Saved \(rate.formatted(.percent.precision(.fractionLength(0)))) of income",
                 tint: rate >= 0 ? Theme.positive : Theme.negative,
                 background: rate >= 0 ? Theme.positiveTint : Theme.negativeTint)
        }
    }

    /// Income and expenses, side by side or stacked by the caller's stack.
    @ViewBuilder private var figures: some View {
        figure("Income", MoneyText.format(statement.totalIncome, currency: view.currency, signed: true, cents: false), Theme.positive)
        figure("Expenses", MoneyText.format(-statement.totalExpenses, currency: view.currency, cents: false), Theme.text)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            swatch(Theme.positiveBar, "Income")
            swatch(Theme.spendBar, "Expenses")
        }
        .font(.footnote).foregroundStyle(Theme.secondary)
    }

    /// Every column's income and expenses. A column still in progress is drawn faded.
    private func chart(height: CGFloat) -> some View {
        Chart {
            ForEach(statement.columns) { column in
                let opacity = column.isPartial ? 0.45 : 1
                BarMark(x: .value("Period", column.id), y: .value("Amount", statement.income(in: column)), width: .ratio(0.75))
                    .foregroundStyle(Theme.positiveBar.opacity(opacity)).position(by: .value("Kind", "Income"))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                BarMark(x: .value("Period", column.id), y: .value("Amount", statement.expenses(in: column)), width: .ratio(0.75))
                    .foregroundStyle(Theme.spendBar.opacity(opacity)).position(by: .value("Kind", "Expenses"))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        }
        .chartXAxis {
            AxisMarks(values: statement.columns.map(\.id)) { value in
                AxisValueLabel {
                    Text(statement.columns.first { $0.id == value.as(String.self) }?.label ?? "").foregroundStyle(Theme.secondary)
                }
            }
        }
        .chartYAxis(.hidden)
        .barSelection(
            labels: statement.columns.map(\.id),
            tops: statement.columns.map { max(statement.income(in: $0), statement.expenses(in: $0)) }
        ) { index in
            let column = statement.columns[index]
            return [column.title, "Income \(statement.income(in: column).wholeMoney(view.currency))",
                    "Expenses \(statement.expenses(in: column).wholeMoney(view.currency))"]
        }
        .frame(height: height)
        .accessibilityLabel("Income and expenses by period")
    }

    private func figure(_ label: String, _ value: String, _ color: Color, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(Theme.secondary)
            Text(value).font(.title3.weight(.bold)).foregroundStyle(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func swatch(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8); Text(label) }
    }
}

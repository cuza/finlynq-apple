#if os(macOS)
import SwiftUI

/// MacInsights.dc.html: four totals, where the money went as a sortable table beside income and spending by month, and
/// net worth beside the reports. The two cards in each row are the same height. Double-clicking a category opens its
/// spending in the period.
struct MacInsights: View {
    let insights: InsightsView
    let data: InsightsView.Data
    @State private var selection: String?
    @State private var sortOrder = [KeyPathComparator(\InsightsView.Spend.amount, order: .reverse)]
    @State private var opened: AppRoute?

    private var currency: String { insights.currency }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                totals
                if insights.periodKind == .custom {
                    insights.customRange.frame(maxWidth: 520).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(alignment: .top, spacing: 14) {
                    whereCard
                    InsightsIncomeCard(insights: insights, data: data, months: insights.lastYear, axis: true, totals: false)
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 14) {
                    insights.netWorthOverview(data)
                    reports.frame(width: 420)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .navigationDestination(item: $opened) { RouteDestination(route: $0) }
    }

    // MARK: Totals

    private var totals: some View {
        // Every tile covers the picked period.
        let spent = insights.spends(data).total
        let (income, spending) = insights.model.periodTotals(year: data.year, custom: data.custom)
        let kept = income - spending
        let saved = StatementModel.savingsRate(income: income, expenses: spending)
        let months = insights.model.selection(year: data.year, custom: data.custom).months.count
        let day = Calendar(identifier: .gregorian).component(.day, from: Fixtures.today)
        let period = insights.periodLabel
        return HStack(spacing: 12) {
            MacKPI(label: "Spent \(period)", value: spent.wholeMoney(currency),
                   detail: insights.periodKind == .month ? "So far, \(day) days in"
                       : months > 1 ? "\((spent / Double(months)).wholeMoney(currency)) a month" : nil)
            MacKPI(label: "Income \(period)", value: income.wholeMoney(currency), color: Theme.positive,
                   detail: InsightsModel.incomeSources(data.custom ?? data.year))
            MacKPI(label: "Kept \(period)", value: kept.signedWhole(currency), color: kept >= 0 ? Theme.positive : Theme.negative,
                   detail: "Income less spending")
            MacKPI(label: "Saved", value: saved.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "\u{2013}",
                   color: (saved ?? 0) >= 0 ? Theme.positive : Theme.negative, detail: "Of income \(period)")
        }
    }

    // MARK: Where it went

    private var whereCard: some View {
        let (rows, total) = insights.spends(data)
        return Card(padding: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Where it went").fontWeight(.bold)
                    Spacer()
                    Text("\(total.wholeMoney(currency)) \(insights.periodLabel)").foregroundStyle(Theme.secondary).monospacedDigit()
                }
                .padding([.horizontal, .top], 16)
                if rows.isEmpty {
                    Text("No spending in this period.").foregroundStyle(Theme.secondary).padding(.horizontal, 16)
                } else {
                    CategoryBar(segments: rows.map { .init(id: $0.id, label: $0.name, amount: $0.amount, color: $0.color) },
                                total: total, height: 8, currency: currency)
                        .padding(.horizontal, 16)
                    table(rows, total: total)
                }
                Spacer(minLength: 0)
                Text("Double-click a category to see its spending.").foregroundStyle(Theme.secondary)
                    .padding([.horizontal, .bottom], 16)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func table(_ rows: [InsightsView.Spend], total: Double) -> some View {
        Table(rows.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Category", value: \.name) { row in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(row.color).frame(width: 9, height: 9)
                    Text(row.name).lineLimit(1)
                }
            }
            TableColumn("Share") { row in
                Text((total > 0 ? row.amount / total : 0).formatted(.percent.precision(.fractionLength(0))))
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 50, ideal: 60).alignment(.numeric)
            TableColumn("Vs usual") { row in
                let color = row.change.map { abs($0) < 0.05 ? Theme.secondary : $0 > 0 ? Theme.warning : Theme.positive }
                Text(row.change.map(StatementModel.usualLabel) ?? "").foregroundStyle(color ?? Theme.secondary).lineLimit(1)
            }
            .width(min: 100, ideal: 130).alignment(.numeric)
            TableColumn("Spent", value: \.amount) { row in
                Text(row.amount.wholeMoney(currency)).fontWeight(.semibold).monospacedDigit()
            }
            .width(min: 80, ideal: 90).alignment(.numeric)
        }
        .macCardTable()
        .scrollDisabled(true)
        // The header and every row, so the card doesn't scroll inside the page.
        .frame(height: 32 + CGFloat(rows.count) * 36)
        .contextMenu(forSelectionType: String.self) { ids in
            if let row = rows.first(where: { ids.contains($0.id) }) {
                Button(row.categoryId == nil ? "Open Income Statement" : "Show Spending") { opened = insights.route(row) }
            }
        } primaryAction: { ids in
            if let row = rows.first(where: { ids.contains($0.id) }) { opened = insights.route(row) }
        }
    }

    // MARK: Reports

    private var reports: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reports").fontWeight(.bold)
                DividedRows(items: InsightsReport.all) { report in
                    NavigationLink(value: report.route) { insights.reportRow(report).padding(.vertical, 10) }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}
#endif

#if os(macOS)
import SwiftUI

/// The web's table on the Mac (MacForecast.dc.html): lines down, years or months across, spending groups that fold,
/// and in months a click on an amount shows how it was worked out.
struct MacForecastTable: View {
    let model: ForecastModel
    @State private var openGroups: Set<String> = []
    @State private var traced: Cell?

    private struct Cell: Hashable, Identifiable {
        let key: String
        let month: String
        var id: String { key + month }
    }

    private enum RowStyle { case header, line, total, group }

    private struct Row: Identifiable {
        let id: String
        let label: String
        let style: RowStyle
        let values: [Double?]
        var lineKey: String?
        var group: String?
    }

    var body: some View {
        let periods = model.periods
        let currency = model.result?.currency ?? "USD"
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(model.period == .years ? "Year by year" : "Month by month").font(.headline)
                    if model.period == .years {
                        Picker("Years run", selection: Binding { model.yearMode } set: { model.yearMode = $0 }) {
                            Text("Rolling").tag(ForecastEngine.YearMode.rolling)
                            Text("Calendar").tag(ForecastEngine.YearMode.calendar)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    Spacer()
                    let unit = model.period == .years ? "years" : "months"
                    Text("\(currency), \(model.real ? "Today's $" : "Future $"). Scroll for later \(unit)."
                         + (model.period == .months ? " Click an amount to see how it was worked out." : ""))
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }
                ScrollView(.horizontal) {
                    Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
                        GridRow {
                            Text("Line").gridColumnAlignment(.leading)
                            ForEach(periods) { Text($0.label + ($0.age.map { " (\($0))" } ?? "")) }
                        }
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        ForEach(rows(periods)) { row in
                            Divider().gridCellUnsizedAxes(.horizontal)
                            gridRow(row, periods: periods, currency: currency)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
    }

    private func gridRow(_ row: Row, periods: [ForecastPeriod], currency: String) -> some View {
        GridRow {
            label(row).gridColumnAlignment(.leading)
            ForEach(periods.indices, id: \.self) { index in
                let text = row.values[index].map { ($0 < -0.5 ? "\u{2212}" : "") + abs($0)
                    .formatted(.number.precision(.fractionLength(0))) }
                if row.style == .header {
                    Text("")
                } else if let key = row.lineKey, let month = periods[index].month {
                    let cell = Cell(key: key, month: month)
                    Button(text ?? "\u{2013}") { traced = cell }.buttonStyle(.plain)
                        .popover(item: Binding { traced == cell ? cell : nil } set: { traced = $0 }) { cell in
                            ForecastTraceView(steps: model.trace(cell.key, month: cell.month), value: text ?? "", currency: currency)
                                .frame(width: 320).padding(8)
                        }
                } else {
                    Text(text ?? "\u{2013}")
                }
            }
        }
        .font(.system(size: 13, weight: row.style == .total || row.style == .header ? .semibold : .regular)).monospacedDigit()
    }

    private func label(_ row: Row) -> some View {
        Group {
            if row.style == .group || row.style == .header, let group = row.group {
                Button {
                    if openGroups.contains(group) { openGroups.remove(group) } else { openGroups.insert(group) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: openGroups.contains(group) ? "chevron.down" : "chevron.right").font(.system(size: 9,
                            weight: .bold))
                        Text(row.label)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(row.label).padding(.leading, row.style == .line ? 12 : 0)
            }
        }
        .frame(minWidth: 160, alignment: .leading)
    }

    /// Income lines, spending groups (folded), debt payments, then where it leaves you.
    private func rows(_ periods: [ForecastPeriod]) -> [Row] {
        guard let first = periods.first else { return [] }
        func values(_ pick: (ForecastPeriod) -> Double?) -> [Double?] { periods.map(pick) }
        func lineRows(_ type: ForecastLineType) -> [Row] {
            first.lines.indices.filter { first.lines[$0].type == type }.map { index in
                let line = first.lines[index]
                let traceable = type != .debt && !line.key.hasPrefix("ev:")
                return Row(id: line.key, label: line.label, style: .line, values: values { $0.lines[index].amount },
                           lineKey: traceable ? line.key : nil)
            }
        }
        var rows = [Row(id: "h-income", label: "Income", style: .header, values: values { _ in nil })]
        rows += lineRows(.income)
        rows.append(Row(id: "t-income", label: "Total income", style: .total, values: values(\.income)))
        rows.append(Row(id: "h-spending", label: "Spending", style: .header, values: values { _ in nil }))
        var groups: [String] = []
        for line in first.lines where line.type == .expense && !groups.contains(line.group) { groups.append(line.group) }
        let spending = lineRows(.expense)
        for group in groups {
            let members = first.lines.indices.filter { first.lines[$0].type == .expense && first.lines[$0].group == group }
            rows.append(Row(id: "g-\(group)", label: group, style: .group, values: values { period in
                let amounts = members.compactMap { period.lines[$0].amount }
                return amounts.isEmpty ? nil : amounts.reduce(0, +)
            }, group: group))
            if openGroups.contains(group) { rows += spending.filter { row in members.contains { first.lines[$0].key == row.id } } }
        }
        rows.append(Row(id: "t-spending", label: "Total spending", style: .total, values: values(\.expense)))
        rows += lineRows(.debt)
        rows.append(Row(id: "t-debt", label: "Total debt payments", style: .total, values: values(\.debtPayment)))
        rows.append(Row(id: "net", label: "Net cash flow", style: .total, values: values(\.net)))
        rows.append(Row(id: "cash", label: "Cash at end", style: .line, values: values(\.cash)))
        rows.append(Row(id: "inv", label: "Investments at end", style: .line, values: values(\.investments)))
        rows.append(Row(id: "loans", label: "Loans owed at end", style: .line, values: values(\.loans)))
        rows.append(Row(id: "nw", label: "Net worth at end", style: .total, values: values(\.netWorth)))
        return rows
    }
}
#endif

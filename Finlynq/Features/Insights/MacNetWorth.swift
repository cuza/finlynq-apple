import Charts
import SwiftUI

/// MacNetWorth.dc.html: the range in the toolbar, four totals, net worth with assets and debts over time, and each
/// account group's balance and change beside the change month by month. A `.wide` column on iOS gets the same page as
/// iPadNetWorth.dc.html: the dates beside the chart's legend, and the phone's group and month rows in the two cards.
struct MacNetWorth: View {
    let page: NetWorthView
    let series: [NetWorthHistory.Point]

    private var currency: String { page.currency }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let first = series.first, let last = series.last {
                    #if os(macOS)
                    Text(dates(first, last)).foregroundStyle(Theme.secondary)
                    #endif
                    totals(first, last)
                    chart(dates(first, last))
                    HStack(alignment: .top, spacing: Self.spacing) {
                        #if os(macOS)
                        groups
                        months
                        #else
                        page.groupsSection(series)
                        page.monthsSection(series)
                        #endif
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    EmptyState(title: "No history yet", message: "Net worth history appears after your first balances.",
                               symbol: "chart.xyaxis.line")
                }
            }
            .padding(.horizontal, Self.inset).padding(.vertical, 16)
        }
        .toolbar { ToolbarItem(placement: .primaryAction) { PeriodPicker(period: page.$period).frame(width: Self.pickerWidth) } }
    }

    #if os(macOS)
    private static let spacing: CGFloat = 14, inset: CGFloat = 20, pickerWidth: CGFloat = 190, chartHeight: CGFloat = 200
    #else
    private static let spacing: CGFloat = 16, inset: CGFloat = 28, pickerWidth: CGFloat = 260, chartHeight: CGFloat = 170
    #endif

    private func dates(_ first: NetWorthHistory.Point, _ last: NetWorthHistory.Point) -> String {
        "\(first.day.formatted(date: .abbreviated, time: .omitted)) to "
            + "\(last.day.formatted(date: .abbreviated, time: .omitted)) \u{00B7} \(currency)"
    }

    // MARK: Totals

    private func totals(_ first: NetWorthHistory.Point, _ last: NetWorthHistory.Point) -> some View {
        let now = NetWorthModel.split(last, liabilities: page.liabilities)
        let then = NetWorthModel.split(first, liabilities: page.liabilities)
        let change = last.value - first.value
        let percent = HomeModel.change(series)?.percent
            .map { $0.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always())) }
        let paid = then.debts - now.debts
        #if os(macOS)
        let assetsChange = HomeModel.signedChange(now.assets - then.assets, percent: nil, currency: currency)
        #else
        let assetsChange = HomeModel.signedChange(now.assets - then.assets, percent: nil, currency: currency) + " \(page.spanText(series))"
        #endif
        return HStack(spacing: 12) {
            MacKPI(label: "Net worth", value: last.value.wholeMoney(currency), detail: "Today")
            MacKPI(label: "Change", value: HomeModel.signedChange(change, percent: nil, currency: currency),
                   color: change >= 0 ? Theme.positive : Theme.negative,
                   detail: percent.map { "\($0) \(page.spanText(series))" })
            MacKPI(label: "Assets", value: now.assets.wholeMoney(currency), detail: assetsChange)
            MacKPI(label: "Debts", value: now.debts.wholeMoney(currency),
                   detail: paid >= 0 ? "\(paid.wholeMoney(currency)) less owed" : "\((-paid).wholeMoney(currency)) more owed")
        }
    }

    // MARK: Chart

    private struct Line {
        let name: String
        let color: Color
        let points: [ValuePoint]
    }

    /// `dates` is the series' first and last day, beside the legend on iOS.
    private func chart(_ dates: String) -> some View {
        let points = ChartMath.downsample(series, limit: 300) { $0.value }
        let splits = points.map { NetWorthModel.split($0, liabilities: page.liabilities) }
        let lines = [
            Line(name: "Net worth", color: Theme.accent, points: points.map { ValuePoint(day: $0.day, value: $0.value) }),
            Line(name: "Assets", color: Theme.positiveBar, points: zip(points, splits).map { ValuePoint(day: $0.day, value: $1.assets) }),
            Line(name: "Debts", color: Theme.spendBar, points: zip(points, splits).map { ValuePoint(day: $0.day, value: $1.debts) })
        ]
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                legend(lines, dates)
                Chart {
                    ForEach(lines[0].points) { point in
                        AreaMark(x: .value("Date", point.day), y: .value("Value", point.value))
                            .foregroundStyle(Theme.accent.opacity(0.08)).interpolationMethod(.monotone)
                    }
                    ForEach(lines, id: \.name) { line in
                        ForEach(line.points) { point in
                            LineMark(x: .value("Date", point.day), y: .value("Value", point.value), series: .value("Line", line.name))
                                .foregroundStyle(line.color).interpolationMethod(.monotone)
                                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: TimeSeriesChart.monthTicks(points.first?.day, points.last?.day, about: 12)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated)).foregroundStyle(Theme.secondary)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Theme.fill)
                        AxisValueLabel { Text((value.as(Double.self) ?? 0).compactMoney(currency)) }
                    }
                }
                .frame(height: Self.chartHeight)
                .accessibilityLabel("Net worth, assets and debts over time")
            }
        }
    }

    /// The title, a swatch per line and, on iOS, the dates.
    private func legend(_ lines: [Line], _ dates: String) -> some View {
        HStack(spacing: 16) {
            Text("Over time").fontWeight(.bold)
                #if os(iOS)
                .font(.headline)
                #endif
            Spacer()
            ForEach(lines, id: \.name) { line in
                HStack(spacing: 6) {
                    #if os(macOS)
                    RoundedRectangle(cornerRadius: 2).fill(line.color).frame(width: 12, height: 3)
                    #else
                    RoundedRectangle(cornerRadius: 3).fill(line.color).frame(width: 10, height: 10)
                    #endif
                    Text(line.name).foregroundStyle(Theme.secondary)
                }
            }
            #if os(iOS)
            Text(dates).foregroundStyle(Theme.secondary).monospacedDigit()
            #endif
        }
        #if os(iOS)
        .font(.footnote).lineLimit(1)
        #endif
    }

    // MARK: Groups and months

    #if os(macOS)
    private var groups: some View {
        let groups = NetWorthModel.groups(series, accounts: page.accounts)
        let span = page.spanText(series), range = span.prefix(1).uppercased() + span.dropFirst()
        return figures("By account group", columns: [("Balance", 120), (range, 110)]) {
            ForEach(groups) { group in
                Divider()
                HStack(spacing: 10) {
                    page.groupIcon(group, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.name).fontWeight(.semibold)
                        Text(group.accounts.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(MoneyText.format(group.balance, currency: currency, cents: false)).fontWeight(.semibold)
                        .frame(width: 120, alignment: .trailing)
                    Text(HomeModel.signedChange(group.change, percent: nil, currency: currency)).fontWeight(.medium)
                        .foregroundStyle(group.change >= 0 ? Theme.positive : Theme.negative)
                        .frame(width: 110, alignment: .trailing)
                }
                .monospacedDigit()
                .frame(height: 50).padding(.horizontal, 16)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var months: some View {
        let months = NetWorthModel.months(series, liabilities: page.liabilities, count: 6)
        let current = BudgetModel.monthKey(Fixtures.today)
        return figures("Month by month", columns: [("Assets", 100), ("Debts", 100), ("Net", 100)]) {
            ForEach(months) { month in
                Divider()
                HStack {
                    let name = StatementModel.date(ofMonth: month.key).formatted(.dateTime.month(.wide))
                    Text(month.key == current ? "\(name) so far" : name).fontWeight(.medium)
                    Spacer(minLength: 8)
                    Text(signed(month.assets)).foregroundStyle(Theme.secondary).frame(width: 100, alignment: .trailing)
                    // Debts as their effect on net worth (paying down is positive), so assets and debts add up to net.
                    Text(signed(-month.debts)).foregroundStyle(Theme.secondary).frame(width: 100, alignment: .trailing)
                    Text(signed(month.net)).fontWeight(.semibold).foregroundStyle(month.net >= 0 ? Theme.positive : Theme.negative)
                        .frame(width: 100, alignment: .trailing)
                }
                .monospacedDigit()
                .frame(height: 36).padding(.horizontal, 16)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func signed(_ amount: Double) -> String { HomeModel.signedChange(amount, percent: nil, currency: currency) }

    /// A card with a title row whose right side heads the figure columns under it.
    private func figures(_ title: String, columns: [(String, CGFloat)], @ViewBuilder rows: () -> some View) -> some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(title).fontWeight(.bold)
                    Spacer(minLength: 8)
                    ForEach(columns, id: \.0) { name, width in
                        Text(name).font(.caption).foregroundStyle(Theme.secondary).frame(width: width, alignment: .trailing)
                    }
                }
                .frame(height: 38).padding(.horizontal, 16)
                rows()
            }
        }
    }
#endif
}

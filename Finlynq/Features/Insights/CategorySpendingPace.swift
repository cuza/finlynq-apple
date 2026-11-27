import Charts
import SwiftUI

#if os(iOS)
/// A month of one category so far (iPadPSpending.dc.html, iPadCategorySpendingMonth.dc.html): what has been spent
/// day by day, the usual month's pace as a dashed line from nothing to its whole, and the budget.
struct CategorySpendingPace: View {
    let page: CategorySpendingView
    let data: CategorySpendingView.Data
    let usual: StatementModel.Usual
    /// "This month so far" and a legend over the chart, for the card of its own on the wide layout.
    var titled = false

    private static let calendar = Calendar(identifier: .gregorian)
    private var currency: String { page.currency }
    private var color: Color { page.isIncome ? Theme.positiveBar : Theme.positive }

    private var month: DateInterval {
        Self.calendar.dateInterval(of: .month, for: page.startDate) ?? DateInterval(start: page.startDate, end: page.endDate)
    }

    private var lastDay: Date { month.end.addingTimeInterval(-1) }

    /// The running total at the end of each day from the first of the month through the range's last day.
    private var spent: [(day: Date, total: Double)] {
        let byDay = Dictionary(grouping: data.rows.filter(ActivityModel.counts)) { Self.calendar.startOfDay(for: $0.day) }
        var total = 0.0
        var points: [(Date, Double)] = []
        var day = month.start
        let end = min(page.endDate, lastDay)
        while day <= end {
            total += (byDay[day] ?? []).reduce(0) { $0 + page.sign * $1.amount * (data.rates[$1.currency] ?? 0) }
            points.append((day, total))
            guard let next = Self.calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return points
    }

    /// The first, the 8th, 15th and 22nd, and the last day of the month.
    private var ticks: [Date] {
        [1, 8, 15, 22].compactMap { Self.calendar.date(byAdding: .day, value: $0 - 1, to: month.start) } + [lastDay]
    }

    var body: some View {
        let points = spent
        let today = points.last
        VStack(alignment: .leading, spacing: 10) {
            if titled {
                HStack {
                    Text("This month so far").font(.headline).foregroundStyle(Theme.text)
                    Spacer()
                    legendItem(color, "Spent")
                    legendItem(Theme.secondary, "Usual pace")
                    if data.budget != nil { legendItem(Theme.spendBar, "Budget") }
                }
                .font(.footnote)
            }
            Chart {
                ForEach(points, id: \.day) { point in
                    LineMark(x: .value("Day", point.day), y: .value("Spent", point.total), series: .value("Line", "Spent"))
                        .interpolationMethod(.stepEnd).foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2.5))
                }
                ForEach([(month.start, 0.0), (lastDay, usual.month)], id: \.0) { day, value in
                    LineMark(x: .value("Day", day), y: .value("Spent", value), series: .value("Line", "Usual"))
                        .foregroundStyle(Theme.secondary).lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                }
                if let budget = data.budget {
                    RuleMark(y: .value("Budget", budget)).foregroundStyle(Theme.spendBar).lineStyle(StrokeStyle(lineWidth: 1.2))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Budget \(budget.wholeMoney(currency))").font(.caption).foregroundStyle(Theme.spendBar)
                        }
                }
                if let today {
                    RuleMark(x: .value("Today", today.day)).foregroundStyle(Theme.hairline)
                    PointMark(x: .value("Today", today.day), y: .value("Spent", today.total)).foregroundStyle(color)
                        .annotation(position: .trailing, alignment: .leading, spacing: 6) {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(today.total.wholeMoney(currency)).font(.caption.weight(.semibold)).foregroundStyle(Theme.text)
                                Text("Usual by today \(usual.soFar.wholeMoney(currency))").font(.caption).foregroundStyle(Theme.secondary)
                            }
                            .monospacedDigit()
                            // A card-colored plate, so the dashed usual line doesn't strike through the labels.
                            .padding(.horizontal, 3)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 4))
                        }
                }
            }
            .chartYAxis(.hidden)
            .chartYScale(domain: 0...max(usual.month, data.budget ?? 0, today?.total ?? 0, 1) * 1.08)
            .chartXScale(domain: month.start...lastDay)
            .chartXAxis {
                AxisMarks(values: ticks) { value in
                    AxisValueLabel(anchor: anchor(value.as(Date.self))) {
                        if let date = value.as(Date.self) { Text(date.monthDay) }
                    }
                    .foregroundStyle(Theme.secondary)
                }
            }
            .frame(height: 140)
            .accessibilityElement()
            .accessibilityLabel("\(today?.total.wholeMoney(currency) ?? "Nothing") spent so far, against "
                + "\(usual.soFar.wholeMoney(currency)) usual by today")
        }
    }

    /// The first and last labels sit inside the plot, so neither is cut at the card's edge.
    private func anchor(_ date: Date?) -> UnitPoint {
        guard let date else { return .top }
        if date == month.start { return .topLeading }
        return date == lastDay ? .topTrailing : .top
    }

    private func legendItem(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(Theme.secondary)
        }
    }
}

/// A month of one category in a `.medium` column (iPadPSpending.dc.html): the total with its verdict, the usual figure
/// and the budget, the month's pace, every transaction in one card, then the payees.
struct CategorySpendingMonthPage: View {
    let page: CategorySpendingView
    let data: CategorySpendingView.Data

    private var currency: String { page.currency }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(page.subtitle).font(.subheadline).foregroundStyle(Theme.secondary)
                summary
                CategoryTransactionsCard(page: page, data: data, rows: data.rows)
                page.payeesCard(data)
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }

    private var summary: some View {
        let total = page.total(data)
        let usual = page.usual(data)
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(page.spentLabel).font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
                    Spacer()
                    Text("\(page.startDate.monthDay) to \(page.endDate.formatted(.dateTime.day()))")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                Text(total.wholeMoney(currency)).font(.system(size: 40, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if let usual, let change = usual.change, let verdict = page.verdict(usual) {
                    let tint = page.verdictColor(change)
                    Chip(text: verdict, tint: tint, background: tint == Theme.warning ? Theme.warningTint
                         : tint == Theme.positive ? Theme.positiveTint : Theme.fill)
                }
                Divider().padding(.vertical, 2)
                HStack(alignment: .top) {
                    if let usual {
                        let title = page.usualTitle(usual)
                        figure(title.label, usual.soFar.wholeMoney(currency), detail: title.detail)
                    } else {
                        figure("Transactions", "\(data.rows.count)", detail: nil)
                    }
                    if page.hasBudgetLink { budget(total) }
                }
                if let usual { CategorySpendingPace(page: page, data: data, usual: usual).padding(.top, 4) }
            }
        }
    }

    private func figure(_ label: String, _ value: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(Theme.secondary)
            Text(value).font(.title3.weight(.bold)).foregroundStyle(Theme.text).monospacedDigit()
            if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The budget, what is left of it and "See budget".
    private func budget(_ total: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Budget").font(.footnote).foregroundStyle(Theme.secondary)
            if let budget = data.budget {
                let left = budget - total
                Text(budget.wholeMoney(currency)).font(.title3.weight(.bold)).foregroundStyle(Theme.text).monospacedDigit()
                Text("\(abs(left).wholeMoney(currency)) \(left >= 0 ? "left" : "over")").font(.footnote)
                    .foregroundStyle(left >= 0 ? Theme.secondary : Theme.negative).monospacedDigit()
            } else {
                Text("Not set").font(.title3.weight(.bold)).foregroundStyle(Theme.secondary)
            }
            NavigationLink("See budget", value: AppRoute.category(page.categoryId))
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif

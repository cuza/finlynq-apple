import Charts
import SwiftUI

/// The four answers (Forecast.dc.html): net worth at the end, lowest cash, debt, and retirement. Two by two in one card
/// on iPhone, four tiles in a row on wider columns. With a comparison, each tile adds the compared forecast's figure.
struct ForecastAnswers: View {
    let model: ForecastModel
    let result: ForecastResult
    var tiles = false
    /// Off on a snapshot, which shows neither the compared forecast nor "Can I retire at…?".
    var live = true
    var onTryRetire: () -> Void = {}

    struct Answer {
        var label: String
        var value: String
        var valueColor = Theme.text
        var detail: String
        var detailColor = Theme.secondary
        var action: String?
        var compared: String?
    }

    var body: some View {
        let answers = Self.answers(result, real: model.real, compared: live ? model.compareResult : nil, comparedName: model.compareLabel)
        if tiles {
            HStack(alignment: .top, spacing: 12) {
                ForEach(answers.indices, id: \.self) { index in
                    Card(padding: 14) { cell(answers[index]) }.frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Card(padding: 0) {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { cell(answers[0]).padding(14); cell(answers[1]).padding(14).overlay(alignment: .leading) { rule } }
                    Divider()
                    GridRow { cell(answers[2]).padding(14); cell(answers[3]).padding(14).overlay(alignment: .leading) { rule } }
                }
            }
        }
    }

    private var rule: some View { Rectangle().fill(Theme.fill).frame(width: 1) }

    private func cell(_ answer: Answer) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(answer.label).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(answer.value).font(.title2.weight(.bold)).foregroundStyle(answer.valueColor).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            if let action = answer.action, live {
                Button(action, action: onTryRetire).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain)
            } else {
                Text(answer.detail).font(.footnote).foregroundStyle(answer.detailColor).monospacedDigit().lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            if let compared = answer.compared {
                Divider().padding(.vertical, 4)
                Text(compared).font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    static func answers(_ result: ForecastResult, real: Bool, compared: ForecastResult? = nil, comparedName: String? = nil) -> [Answer] {
        let currency = result.currency
        let last = result.months.count - 1
        func at(_ values: [Double], _ index: Int) -> Double { real ? values[index] / result.deflator[index] : values[index] }
        func money(_ value: Double) -> String { ForecastText.money(value, currency) }
        let end = at(result.balances.netWorth, last)
        let change = end - result.opening.netWorth
        let cash = result.balances.cash.indices.map { at(result.balances.cash, $0) }
        let lowest = cash.indices.min { cash[$0] < cash[$1] } ?? 0
        let negative = result.milestones.first { $0.kind == .cashNegative }
        let debtFree = result.milestones.first { $0.kind == .debtFree }
        var worth = Answer(label: "Net worth in \(ForecastText.monthLong(result.months[last]))", value: money(end),
                           detail: "\(change >= 0 ? "+" : "\u{2212}")\(money(abs(change))) from today",
                           detailColor: change >= 0 ? Theme.positive : Theme.negative)
        var low = Answer(label: "Lowest cash", value: money(cash[lowest]), valueColor: negative == nil ? Theme.text : Theme.negative,
                         detail: negative.map { "Below zero from \(ForecastText.monthLong($0.month))" }
                            ?? "in \(ForecastText.monthLong(result.months[lowest]))")
        var debt: Answer
        if result.loans.isEmpty {
            debt = Answer(label: "Debt", value: "No loans", detail: "nothing to pay off")
        } else if let debtFree {
            let interest = result.loans.reduce(0) { $0 + $1.interestTotal }
            debt = Answer(label: "Debt", value: "Free \(ForecastText.monthLong(debtFree.month))",
                detail: "\(money(interest)) interest until then")
        } else {
            debt = Answer(label: "Debt", value: money(at(result.balances.loans, last)), detail: "still owed at the end")
        }
        var retire = retirement(result)
        if let compared, let name = comparedName {
            let other = answers(compared, real: real)
            worth.compared = "\(name): \(other[0].value)"
            low.compared = "\(name): \(other[1].value)"
            debt.compared = "\(name): \(other[2].value == debt.value ? "same" : other[2].value)"
            retire.compared = "\(name): \(other[3].value)"
        }
        return [worth, low, debt, retire]
    }

    static func retirement(_ result: ForecastResult) -> Answer {
        guard let plan = result.retirement else {
            return Answer(label: "Retirement", value: "Not planned", detail: "no retire event", action: "Can I retire at…?")
        }
        let value = plan.runsOutMonth.map { month in plan.runsOutAge.map { "Lasts to age \($0)" }
            ?? "Lasts to \(ForecastText.monthLong(month))" }
            ?? plan.horizonEndAge.map { "Past age \($0)" } ?? "Past \(ForecastText.monthLong(plan.horizonEndMonth))"
        return Answer(label: "Retirement", value: value, valueColor: plan.runsOutMonth == nil ? Theme.positive : Theme.negative,
                      detail: "Retire \(ForecastText.monthLong(plan.month))\(plan.age.map { ", at \($0)" } ?? "")")
    }
}

/// Balances over time with numbered event markers and the compared forecast dotted, or cash flow as bars.
struct ForecastChart: View {
    enum Kind: String { case balances, cashFlow }

    let model: ForecastModel
    var kind = Kind.balances
    var height: CGFloat = 220

    static let series: [(String, Color)] = [("Net worth", Theme.accent), ("Investments", Color(red: 0.61, green: 0.48, blue: 0.94)),
                                           ("Cash", Theme.positiveBar), ("Loans", Theme.overBar)]

    private struct Point: Identifiable {
        let date: Date
        let series: String
        let value: Double
        var id: String { "\(series)\(date.timeIntervalSince1970)" }
    }

    static func date(_ month: String) -> Date {
        DateComponents(calendar: Calendar(identifier: .gregorian), year: ForecastText.year(month),
                       month: Int(month.dropFirst(5).prefix(2)) ?? 1, day: 1).date ?? .now
    }

    var body: some View {
        let periods = model.periods
        Group {
            if kind == .balances { balances(periods) } else { flows(periods) }
        }
        .frame(height: height)
        .padding(.top, model.markers.isEmpty ? 0 : 12)
        .accessibilityLabel(kind == .balances ? "Balances over time" : "Income, spending and debt payments")
    }

    private func balances(_ periods: [ForecastPeriod]) -> some View {
        let points = periods.flatMap { period in
            zip(Self.series.map(\.0), [period.netWorth, period.investments, period.cash, period.loans]).map {
                Point(date: Self.date(period.lastMonth), series: $0.0, value: $0.1)
            }
        }
        let compared = model.compareResult.map {
            ForecastModel.periods($0, period: model.period, yearMode: model.yearMode, real: model.real)
                .map { Point(date: Self.date($0.lastMonth), series: "Compared", value: $0.netWorth) }
        } ?? []
        return Chart {
            ForEach(points.filter { $0.series == "Net worth" }) {
                AreaMark(x: .value("Month", $0.date), y: .value("Amount", $0.value)).foregroundStyle(Theme.accent.opacity(0.08))
            }
            ForEach(points) { point in
                LineMark(x: .value("Month", point.date), y: .value("Amount", point.value), series: .value("Series", point.series))
                    .foregroundStyle(Self.series.first { $0.0 == point.series }?.1 ?? Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: point.series == "Net worth" ? 2.5 : 1.8))
            }
            ForEach(compared) { point in
                LineMark(x: .value("Month", point.date), y: .value("Amount", point.value), series: .value("Series", "Compared"))
                    .foregroundStyle(Theme.secondary).lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 4]))
            }
            ForEach(model.markers, id: \.event.id) { marker in
                RuleMark(x: .value("Event", Self.date(marker.event.month)))
                    .foregroundStyle(Theme.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, spacing: 2) { ForecastMarkerBadge(number: marker.number) }
            }
        }
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
            AxisGridLine()
            AxisValueLabel { if let amount = value.as(Double.self) { Text(amount.compactMoney(model.result?.currency)) } }
        } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { AxisValueLabel(format: .dateTime.year()) } }
    }

    private func flows(_ periods: [ForecastPeriod]) -> some View {
        Chart {
            ForEach(periods) { period in
                BarMark(x: .value("Period", Self.date(period.lastMonth), unit: model.period == .years ? .year : .month),
                        y: .value("Amount", period.income))
                    .foregroundStyle(by: .value("Flow", "Income")).position(by: .value("Flow", "Income"))
                BarMark(x: .value("Period", Self.date(period.lastMonth), unit: model.period == .years ? .year : .month),
                        y: .value("Amount", -(period.expense + period.debtPayment)))
                    .foregroundStyle(by: .value("Flow", "Spending and debt")).position(by: .value("Flow", "Income"))
            }
        }
        .chartForegroundStyleScale(["Income": Theme.positiveBar, "Spending and debt": Theme.spendBar])
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
            AxisGridLine()
            AxisValueLabel { if let amount = value.as(Double.self) { Text(amount.compactMoney(model.result?.currency)) } }
        } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { AxisValueLabel(format: .dateTime.year()) } }
    }
}

/// A numbered black circle for an event on the chart and in the lists.
struct ForecastMarkerBadge: View {
    let number: Int
    var color = Theme.text

    var body: some View {
        Text("\(number)").font(.caption2.weight(.bold)).foregroundStyle(Theme.card)
            .frame(width: 18, height: 18).background(color, in: Circle())
            .accessibilityLabel("Event \(number)")
    }
}

/// The chart's legend chips and, under them, the numbered events.
struct ForecastLegend: View {
    let model: ForecastModel
    var showsEvents = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlowLayout(spacing: 8) {
                ForEach(ForecastChart.series, id: \.0) { name, color in chip(name, color, dashed: false) }
                if let name = model.compareLabel, model.compareResult != nil { chip(name, Theme.secondary, dashed: true) }
            }
            if showsEvents, !model.markers.isEmpty {
                Divider()
                ForEach(model.markers, id: \.event.id) { marker in
                    HStack(spacing: 8) {
                        ForecastMarkerBadge(number: marker.number)
                        Text(marker.event.label).foregroundStyle(Theme.text)
                        Spacer()
                        Text(ForecastText.monthLong(marker.event.month)).foregroundStyle(Theme.secondary)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func chip(_ name: String, _ color: Color, dashed: Bool) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: dashed ? 6 : 14, height: 2)
            if dashed { Capsule().fill(color).frame(width: 6, height: 2) }
            Text(name).font(.footnote).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .overlay(Capsule().strokeBorder(Theme.fill))
    }
}

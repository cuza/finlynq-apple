import Charts
import SwiftUI

/// Insights (Insights.dc.html, iPadInsights.dc.html, iPadPInsights.dc.html; the Mac uses the iPad layout): where the
/// money went in a period against the usual, income and spending by month, net worth (iPad and Mac), and the reports.
struct InsightsView: View {
    enum Period: Hashable { case month, threeMonths, year, custom }

    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @State private var period = Period.month
    @State private var customStart = Calendar(identifier: .gregorian).date(byAdding: .month, value: -2, to: Fixtures.today)
        ?? Fixtures.today
    @State private var customEnd = Fixtures.today

    struct Data {
        /// The last 12 months, this one included.
        let year: Trends
        /// The custom range, when that period is picked.
        let custom: Trends?
        let netWorth: NetWorthHistory?
        let dashboard: Dashboard?
    }

    nonisolated struct Spend: Identifiable {
        let id: String
        /// Nil for the "N more" row, which opens the income statement.
        var categoryId: Int?
        let name: String
        let amount: Double
        let change: Double?
        let color: Color
    }

    private static let calendar = Calendar(identifier: .gregorian)
    private static let periods: [(Period, String)] = [(.month, "Month"), (.threeMonths, "3M"), (.year, "Year"), (.custom, "Custom")]
    private var today: Date { Fixtures.today }
    var currency: String { session.currency }
    /// The picked period, for MacInsights.
    var periodKind: Period { period }

    /// iPad landscape and a wide Mac window: cards side by side and the period in the toolbar. On the Mac the
    /// category table needs about 960pt; a narrower window gets the iPad portrait layout.
    var wide: Bool {
        #if os(macOS)
        LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.insights)
        #else
        width == .wide
        #endif
    }

    /// Every width but the iPhone's shows net worth and the axes.
    var roomy: Bool { width != .compact }

    var model: InsightsModel { InsightsModel(period: period, today: today, customStart: customStart, customEnd: customEnd) }

    /// The 12 month keys the overview loads, oldest first.
    var lastYear: [String] { model.lastYear }

    private var loadKey: String {
        let custom = period == .custom ? "\(APIDate.string(customStart))|\(APIDate.string(customEnd))" : ""
        return "\(session.revision)|\(roomy)|\(custom)"
    }

    var body: some View {
        Reloader(id: loadKey, source: "insights") { try await load() } content: { data in
            #if os(macOS)
            if wide { MacInsights(insights: self, data: data) } else { medium(data) }
            #else
            if wide { regular(data) } else if roomy { medium(data) } else { phone(data) }
            #endif
        }
        .background(Theme.page)
        .navigationTitle("Insights")
        #if os(iOS)
        .rootPageTitle()
        #endif
        .routeDestinations()
        .toolbar {
            if wide {
                ToolbarItem(placement: .primaryAction) { SegmentBar("Period", options: Self.periods, selection: $period).fixedSize() }
            }
        }
    }

    private func load() async throws -> Data {
        let api = session.api
        let months = lastYear
        let end = Self.calendar.dateInterval(of: .month, for: today).map { APIDate.string($0.end.addingTimeInterval(-1)) } ?? ""
        let start = APIDate.string(customStart), finish = APIDate.string(customEnd)
        let wide = roomy, custom = period == .custom
        async let year = api.trends(from: (months.first ?? "") + "-01", to: end)
        async let customTrends = custom ? optionalLoad("custom trends") { try await api.trends(from: start, to: finish) } : nil
        let netWorthPeriod = model.netWorthRequest
        async let netWorth = wide ? optionalLoad("net worth history") { try await api.netWorthHistory(period: netWorthPeriod) } : nil
        async let dashboard = wide ? optionalLoad("dashboard") { try await api.dashboard() } : nil
        return try await Data(year: year, custom: customTrends, netWorth: netWorth, dashboard: dashboard)
    }

    // MARK: Figures

    /// The period's first and last day, `YYYY-MM-DD`, for a category's spending page.
    var periodBounds: (start: String, end: String) { model.periodBounds }

    func route(_ row: Spend) -> AppRoute { model.route(row) }

    var periodLabel: String {
        switch period {
        case .month: return "in " + today.formatted(.dateTime.month(.wide))
        case .threeMonths: return "in 3 months"
        case .year: return "in " + today.formatted(.dateTime.year())
        case .custom:
            let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
            return "from \(customStart.formatted(day)) to \(customEnd.formatted(day))"
        }
    }

    func spends(_ data: Data) -> (rows: [Spend], total: Double) { model.spends(year: data.year, custom: data.custom) }

    func savedThisYear(_ data: Data) -> Double? { model.savedThisYear(data.year) }

    /// Net worth over the picked period, for every layout's overview card.
    func netWorthOverview(_ data: Data, stacked: Bool = false) -> NetWorthOverview {
        let trimmed = data.netWorth.map { model.netWorth($0.series) }
        return NetWorthOverview(series: trimmed?.points, span: trimmed?.since ?? periodLabel, dashboard: data.dashboard,
                                currency: currency, stacked: stacked)
    }

    // MARK: Layout

    private func phone(_ data: Data) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                SegmentBar("Period", options: Self.periods, selection: $period)
                if period == .custom { customRange }
                InsightsWhereCard(insights: self, data: data, style: .phone)
                InsightsIncomeCard(insights: self, data: data, months: Array(lastYear.suffix(6)), axis: false)
                Card(padding: 16) {
                    DividedRows(items: InsightsReport.all) { report in
                        NavigationLink(value: report.route) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(report.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                                    if let short = report.short { Text(short).font(.subheadline).foregroundStyle(Theme.secondary) }
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                            }
                            .padding(.vertical, 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 4)
        }
    }

    private func rangeChip(_ date: Date) -> some View {
        AddChip(text: date.formatted(.dateTime.month(.abbreviated).day().year()))
    }

    var customRange: some View {
        Card(padding: 12) {
            // "Sep 9, 2026" like the rest of the app; a compact DatePicker shows the region's numeric date, which is
            // "2026-09-09" in Canada.
            HStack(spacing: 8) {
                Text("From").foregroundStyle(Theme.secondary).accessibilityHidden(true)
                AddDateButton(date: $customStart, title: "From", range: .distantPast ... customEnd) { rangeChip(customStart) }
                Spacer(minLength: 8)
                Text("To").foregroundStyle(Theme.secondary).accessibilityHidden(true)
                AddDateButton(date: $customEnd, title: "To", range: customStart ... .distantFuture) { rangeChip(customEnd) }
            }
            .font(.subheadline)
        }
    }

    private func regular(_ data: Data) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if period == .custom { customRange.frame(maxWidth: 520).frame(maxWidth: .infinity, alignment: .leading) }
                // Equal halves: the chart card would otherwise take the room the table's columns need.
                HStack(alignment: .top, spacing: 16) {
                    InsightsWhereCard(insights: self, data: data, style: .table).frame(maxWidth: .infinity)
                    InsightsIncomeCard(insights: self, data: data, months: lastYear, axis: true).frame(maxWidth: .infinity)
                }
                HStack(alignment: .top, spacing: 16) {
                    netWorthOverview(data)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Reports").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.leading, 4)
                        ForEach(InsightsReport.besideNetWorth) { report in
                            NavigationLink(value: report.route) { reportCard(report) }.buttonStyle(.plain)
                        }
                    }
                    .frame(width: 290)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 12)
        }
    }

    /// iPadPInsights.dc.html: one column, the period on its own row, the reports in one card.
    private func medium(_ data: Data) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                SegmentBar("Period", options: Self.periods, selection: $period)
                if period == .custom { customRange }
                InsightsWhereCard(insights: self, data: data, style: .list)
                Card(padding: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Reports").font(.headline.weight(.bold)).foregroundStyle(Theme.text)
                        DividedRows(items: InsightsReport.besideNetWorth) { report in
                            NavigationLink(value: report.route) { reportRow(report).padding(.vertical, 10) }.buttonStyle(.plain)
                        }
                    }
                }
                InsightsIncomeCard(insights: self, data: data, months: lastYear, axis: true)
                netWorthOverview(data, stacked: true)
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    func reportRow(_ report: InsightsReport) -> some View {
        HStack(spacing: 14) {
            IconTile(symbol: report.symbol, tint: report.tint, background: report.tint.opacity(0.14), size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(report.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                Text(report.long).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
        }
        .contentShape(Rectangle())
    }

    private func reportCard(_ report: InsightsReport) -> some View {
        Card(padding: 16) { reportRow(report) }
    }
}

/// "Income and spending": income and spending bars by month. The running month is drawn lighter.
struct InsightsIncomeCard: View {
    let insights: InsightsView
    let data: InsightsView.Data
    let months: [String]
    /// iPad and Mac: totals, a y axis and a legend.
    let axis: Bool
    /// MacInsights shows the two totals as tiles over the card, so the card leaves them out and puts the saved share
    /// beside the legend.
    var totals = true
    @Environment(\.layoutWidth) private var width

    var body: some View {
        let byMonth = Dictionary(data.year.timeseries.map { ($0.period, $0) }) { first, _ in first }
        let saved = insights.savedThisYear(data)
        let current = BudgetModel.monthKey(Fixtures.today)
        let currency = insights.currency
        Card(padding: axis ? 18 : 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Income and spending").font(axis ? .headline.weight(.bold) : .subheadline.weight(.bold))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if axis {
                        Text("Last 12 months").font(.subheadline).foregroundStyle(Theme.secondary)
                    } else if let saved {
                        Text("Saved \(saved.formatted(.percent.precision(.fractionLength(0)))) this year")
                            .font(.footnote.weight(.semibold)).foregroundStyle(saved >= 0 ? Theme.positive : Theme.negative)
                    }
                }
                if axis && totals {
                    let (incomeTotal, spendingTotal) = InsightsModel.totals(data.year, months: months)
                    // The rate covers the same 12 months as the header and the two totals beside it.
                    let savedChip = StatementModel.savingsRate(income: incomeTotal, expenses: spendingTotal).map {
                        Chip(text: "Saved \($0.formatted(.percent.precision(.fractionLength(0))))",
                             tint: $0 >= 0 ? Theme.positive : Theme.negative, background: $0 >= 0 ? Theme.positiveTint : Theme.negativeTint)
                    }
                    let income = total("Income", incomeTotal)
                    let spending = total("Spending", spendingTotal)
                    if width == .medium {
                        // iPadPInsights.dc.html: the two totals split the card in half.
                        HStack(alignment: .bottom, spacing: 16) {
                            income.frame(maxWidth: .infinity, alignment: .leading)
                            spending.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        HStack(alignment: .bottom, spacing: 28) { income; spending; Spacer(); savedChip }
                    }
                    // iPadPInsights.dc.html: the chip goes under the totals.
                    if width == .medium { savedChip }
                }
                Chart {
                    ForEach(months, id: \.self) { key in
                        let point = byMonth[key]
                        let opacity = key == current ? 0.45 : 1
                        BarMark(x: .value("Month", key), y: .value("Amount", point?.income ?? 0), width: .ratio(0.8))
                            .foregroundStyle(Theme.positiveBar.opacity(opacity)).position(by: .value("Kind", "Income"))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .accessibilityLabel(StatementModel.monthTitle(key))
                            .accessibilityValue("Income \((point?.income ?? 0).wholeMoney(currency))")
                        BarMark(x: .value("Month", key), y: .value("Amount", point?.expenses ?? 0), width: .ratio(0.8))
                            .foregroundStyle(Theme.spendBar.opacity(opacity)).position(by: .value("Kind", "Spending"))
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                            .accessibilityLabel(StatementModel.monthTitle(key))
                            .accessibilityValue("Spending \((point?.expenses ?? 0).wholeMoney(currency))")
                    }
                }
                .chartXAxis {
                    AxisMarks(values: months) { value in
                        AxisValueLabel {
                            Text(StatementModel.date(ofMonth: value.as(String.self) ?? "").formatted(.dateTime.month(.abbreviated)))
                        }
                    }
                }
                .chartYAxis {
                    if axis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine().foregroundStyle(Theme.fill)
                            AxisValueLabel { Text((value.as(Double.self) ?? 0).compactMoney(currency)) }
                        }
                    } else {
                        AxisMarks { _ in }
                    }
                }
                .barSelection(labels: months, tops: months.map { max(byMonth[$0]?.income ?? 0, byMonth[$0]?.expenses ?? 0) }) { index in
                    let key = months[index]
                    return [StatementModel.monthTitle(key),
                            "Income \((byMonth[key]?.income ?? 0).wholeMoney(currency))",
                            "Spending \((byMonth[key]?.expenses ?? 0).wholeMoney(currency))"]
                }
                .frame(height: axis ? 200 : 110)
                .accessibilityLabel("Income and spending by month")
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // MacInsights stretches the card to the height of the one beside it, with the legend at the bottom.
                if !totals { Spacer(minLength: 0) }
                if axis {
                    HStack(spacing: 16) {
                        swatch(Theme.positiveBar, "Income")
                        swatch(Theme.spendBar, "Spending")
                        if !totals, let saved {
                            Spacer()
                            Text("Saved \(saved.formatted(.percent.precision(.fractionLength(0)))) this year")
                                .fontWeight(.semibold).foregroundStyle(saved >= 0 ? Theme.positive : Theme.negative)
                        }
                    }
                    .font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
            .frame(maxHeight: totals ? nil : .infinity, alignment: .top)
        }
    }

    private func total(_ label: String, _ amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(Theme.secondary)
            Text(amount.wholeMoney(insights.currency)).font(.title2.weight(.bold)).foregroundStyle(Theme.text).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    private func swatch(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9); Text(label) }
    }
}

/// The report links on Insights.
struct InsightsReport: Identifiable {
    let title: String
    let short: String?
    let long: String
    let symbol: String
    let tint: Color
    let route: AppRoute
    var id: String { title }

    static let all = [
        InsightsReport(title: "Income statement", short: nil, long: "Income and expenses by month", symbol: "doc.text",
                       tint: Theme.accent, route: .statement),
        InsightsReport(title: "Net worth over time", short: nil, long: "Assets and debts by month",
                       symbol: "chart.line.uptrend.xyaxis", tint: Theme.positiveBar, route: .netWorth),
        InsightsReport(title: "Tax time", short: "Dividends and realized gains", long: "Dividends and realized gains",
                       symbol: "dollarsign.circle", tint: Theme.spendBar, route: .tax)
    ]

    /// The reports beside the net worth card, whose Details already opens Net worth.
    static let besideNetWorth = all.filter { $0.route != .netWorth }
}

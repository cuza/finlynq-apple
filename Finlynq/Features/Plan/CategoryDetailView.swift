import Charts
import SwiftUI

/// One category's month (Category.dc.html, the right side of iPadPlan.dc.html, the inspector in MacPlan.dc.html):
/// what is left, the budget with an edit, a year of monthly spending, how this month compares, top payees and recent
/// transactions.
struct CategoryDetailView: View {
    enum Style { case page, pane, inspector }

    let categoryId: Int
    var month: Date = Calendar(identifier: .gregorian).dateInterval(of: .month, for: Fixtures.today)?.start ?? Fixtures.today
    var style = Style.page
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @Environment(Session.self) private var session
    /// Shows BudgetLineSheet and BudgetRulesPage.
    @State var editsBudget = false
    @State var showsRules = false
    @State private var saveError: String?
    /// The server's 3-month average as last loaded, for the Budget menu.
    @State private var average3: Double?
    /// Bumped by an inline Retry to load again.
    @State var attempt = 0

    typealias Data = CategoryDetailModel.Data

    private static let calendar = Calendar(identifier: .gregorian)
    var monthKey: String { BudgetModel.monthKey(month) }
    private var months: [String] { CategoryDetailModel.months(month) }
    var category: Category? { session.categories.first { $0.id == categoryId } }
    var currency: String { session.currency }

    var body: some View {
        Reloader(id: "\(categoryId)|\(monthKey)|\(session.revision)|\(attempt)", source: "category") { try await load() } content: { data in
            let figures = figures(data)
            content(data).onChange(of: figures.line?.average3, initial: true) { average3 = figures.line?.average3 }
        }
        #if os(macOS)
        .background(style == .inspector ? Theme.toolbar : Theme.page, ignoresSafeAreaEdges: style == .inspector ? [] : .all)
        #else
        .background(Theme.page)
        #endif
        // MacCategory has its own Budget popover in the toolbar.
        .modifier(PushedPageBar(enabled: style == .page, title: category?.displayName ?? "Category") { if !macDesign { menu } })
        .sheet(isPresented: $editsBudget) {
            BudgetLineSheet(categoryId: categoryId, name: category?.displayName ?? "Category", month: month)
        }
        .navigationDestination(isPresented: $showsRules) {
            BudgetRulesPage(categoryId: categoryId, name: category?.displayName ?? "Category", month: monthKey)
        }
        #if DEBUG
        .task {
            let route = DebugRoute.current?.name ?? ""
            guard !macDesign, style == .page else { return }
            if route.hasPrefix("budget-line:") { editsBudget = true }
            if route.hasPrefix("budget-rule") { showsRules = true }
        }
        #endif
        .alert("Couldn't save the budget", isPresented: Binding { saveError != nil } set: { if !$0 { saveError = nil } }) {
            Button("OK") {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private func load() async throws -> Data {
        let api = session.api
        let range = CategoryDetailModel.range(month)
        let query = CategoryDetailModel.transactionQuery(categoryId: categoryId, month: month)
        async let budget = api.budgetMonth(monthKey)
        async let trends = api.trends(from: range.start, to: range.end)
        async let transactions = optionalLoad("category transactions") { try await api.transactions(query).data }
        let line = try await BudgetLineData.load(api, categoryId: categoryId, month: monthKey, budget: budget)
        return try await Data(budget: budget, trends: trends, transactions: transactions, rules: line.rules)
    }

    func save(_ amount: Double?) async {
        do {
            try await session.api.setBudget(categoryId: categoryId, month: monthKey, amount: amount)
            await session.didSave()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// "…" with the 3-month average and Clear budget (iPadPlan.dc.html). MacCategory has no budget card, so Edit is here.
    private var menu: some View {
        Menu {
            #if os(macOS)
            Button("Edit Budget\u{2026}", systemImage: "pencil") { editsBudget = true }.keyboardShortcut("e")
            Divider()
            #endif
            if let average3, average3 > 0 {
                Button { Task { await save(average3.rounded()) } } label: {
                    Label { Text("Use 3-month average"); Text("\(average3.wholeMoney(currency)) a month") } icon: {
                        Image(systemName: "arrow.2.squarepath")
                    }
                }
            }
            Button(role: .destructive) { Task { await save(nil) } } label: {
                Label { Text("Clear budget"); Text("\(category?.displayName ?? "The category") stays tracked") } icon: {
                    Image(systemName: "trash")
                }
            }
        } label: {
            // "…" on iOS, in the bar or beside the pane's title; "Budget" beside it on the Mac.
            #if os(macOS)
            Label("Budget", systemImage: "ellipsis.circle").labelStyle(.titleAndIcon)
            #else
            Label("Budget", systemImage: "ellipsis.circle").labelStyle(.iconOnly).font(.title3)
            #endif
        }
    }

    // MARK: Figures
    typealias Figures = CategoryDetailModel.Figures

    func figures(_ data: Data) -> Figures {
        CategoryDetailModel.figures(data, categoryId: categoryId, group: category?.group, month: month, today: Fixtures.today)
    }

    // MARK: Layout
    private var macDesign: Bool {
        #if os(macOS)
        style == .page && LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.category)
        #else
        false
        #endif
    }

    @ViewBuilder
    private func content(_ data: Data) -> some View {
        let figures = figures(data)
        switch style {
        #if os(macOS)
        case .page where macDesign:
            MacCategory(page: self, data: data, figures: figures)
        #endif
        case .page:
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    subtitle
                    leftCard(figures)
                    // iPadPCategory keeps the three figures inside the spending card.
                    spendingCard(figures, stats: width != .compact)
                    if width == .compact { Card(padding: 16) { statsRow(figures) } }
                    payeesCard(data)
                    recentCard(data)
                }
                .padding(.horizontal, 20).padding(.bottom, 24)
            }
        case .pane:
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) { header(size: 30); Spacer(); menu }
                    leftCard(figures)
                    spendingCard(figures, stats: true)
                    HStack(alignment: .top, spacing: 14) { payeesCard(data); recentCard(data) }
                }
                .padding(.leading, 24).padding(.trailing, 28).padding(.vertical, 12)
            }
        case .inspector:
            inspector(data, figures)
        }
    }

    private func header(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(category?.displayName ?? "Category").font(.system(size: size, weight: .bold)).foregroundStyle(Theme.text)
            subtitle
        }
    }

    /// "Food · November 2026", under the title.
    private var subtitle: some View {
        Text([category?.group, month.formatted(.dateTime.month(.wide).year())].compactMap { $0 }.joined(separator: " \u{00B7} "))
            .font(.subheadline).foregroundStyle(Theme.secondary)
    }

    private func status(_ figures: Figures) -> BudgetModel.LineStatus {
        BudgetModel.lineStatus(spent: figures.spent, budget: figures.available)
    }

    func statusColor(_ figures: Figures) -> Color {
        switch status(figures) {
        case .over: Theme.overBar
        case .warn: Theme.spendBar
        case .ok: Theme.accent
        }
    }

    private func usedLine(_ figures: Figures, font: Font) -> some View {
        let left = figures.left
        let days = BudgetModel.daysRemaining(today: Fixtures.today, month: month)
        let perDay = BudgetModel.leftPerDay(left: left, today: Fixtures.today, month: month)
        let state = status(figures)
        return HStack {
            Text("\((figures.spent / figures.available).formatted(.percent.precision(.fractionLength(0)))) used")
                .fontWeight(state == .ok ? .regular : .semibold)
                .foregroundStyle(state == .over ? Theme.negative : state == .warn ? Theme.warning : Theme.secondary)
            Spacer()
            if days > 0 {
                Text("\(days) \(days == 1 ? "day" : "days") left \u{00B7} \(perDay.money(currency))/day").foregroundStyle(Theme.secondary)
            }
        }
        .font(font).monospacedDigit()
    }

    private func leftCard(_ figures: Figures) -> some View {
        let left = figures.left
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                if figures.hasBudget {
                    Text(left >= 0 ? "Left this month" : "Over this month").font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
                    let hero = Text(abs(left).wholeMoney(currency)).font(.system(size: 36, weight: .bold)).monospacedDigit()
                        .foregroundStyle(left >= 0 ? Theme.text : Theme.negative)
                    let spent = Text("\(figures.spent.wholeMoney(currency)) of \(figures.available.wholeMoney(currency)) spent")
                        .font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit()
                    // Under the hero, as iPadPCategory draws it: beside it, the figure wraps to two lines.
                    hero
                    spent
                    ProgressLine(value: figures.spent / figures.available, color: statusColor(figures), height: 8, meaning: "used")
                    usedLine(figures, font: .subheadline)
                } else {
                    Text("Spent this month").font(.footnote.weight(.medium)).foregroundStyle(Theme.secondary)
                    Text(figures.spent.wholeMoney(currency)).font(.system(size: 36, weight: .bold)).monospacedDigit()
                        .foregroundStyle(Theme.text)
                }
                Divider().padding(.vertical, 4)
                budgetRows(figures)
            }
        }
    }

    /// "Use 3-month average": sets the budget to the server's average of the three months before this one. On a month
    /// that rules make, the server keeps it as "only this amount" for that month.
    @ViewBuilder
    func averageButton(_ figures: Figures) -> some View {
        if let average = CategoryDetailModel.averageToOffer(figures) {
            let detail = figures.line?.plan?.ruleMade == true ? "\(month.formatted(.dateTime.month(.wide))) only, instead of the rule" : nil
            UseAverageButton(average: average, currency: currency, small: style == .inspector, detail: detail) {
                Task { await save(average.rounded()) }
            }
        }
    }
}

extension CategoryDetailView {
    // MARK: Monthly spending

    private func spendingCard(_ figures: Figures, stats: Bool) -> some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HomeCardHeader(title: "Monthly spending", detail: "12 months", layout: .phone)
                chart(figures, height: style == .inspector ? 100 : 170, wideLabels: style == .pane || (style == .page && width != .compact))
                legend(figures)
                if stats {
                    Divider()
                    statsRow(figures)
                }
            }
        }
    }

    func chart(_ figures: Figures, height: CGFloat, wideLabels: Bool) -> some View {
        Chart {
            ForEach(months, id: \.self) { key in
                BarMark(x: .value("Month", key), y: .value("Spent", figures.byMonth[key] ?? 0), width: .ratio(0.7))
                    .foregroundStyle(key == monthKey ? Theme.spendBar : Theme.spendBar.opacity(0.42))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .accessibilityLabel(StatementModel.monthTitle(key))
                    .accessibilityValue("Spent \((figures.byMonth[key] ?? 0).wholeMoney(currency))")
            }
            if figures.budgeted > 0 {
                RuleMark(y: .value("Budget", figures.budgeted)).foregroundStyle(Theme.warning).lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            if let average = figures.usual?.month {
                RuleMark(y: .value("Usual", average)).foregroundStyle(Theme.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: months) { value in
                AxisValueLabel {
                    let key = value.as(String.self) ?? ""
                    let date = StatementModel.date(ofMonth: key)
                    Text(wideLabels ? date.formatted(.dateTime.month(.abbreviated)) : String(date.formatted(.dateTime.month(.narrow))))
                        .font(.caption.weight(key == monthKey ? .bold : .regular))
                        .foregroundStyle(key == monthKey ? Theme.text : Theme.secondary)
                }
            }
        }
        .barSelection(labels: months, tops: months.map { figures.byMonth[$0] ?? 0 }) { index in
            [StatementModel.monthTitle(months[index]), "Spent \((figures.byMonth[months[index]] ?? 0).wholeMoney(currency))"]
        }
        .frame(height: height)
        .accessibilityLabel("Spending by month")
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func legend(_ figures: Figures) -> some View {
        // The Mac inspector is too narrow for the amounts, and its figures under the chart give them anyway.
        let amounts = style != .inspector
        return HStack(spacing: 14) {
            HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(Theme.spendBar).frame(width: 9, height: 9); Text("Spent") }
            if figures.budgeted > 0 {
                HStack(spacing: 5) {
                    Capsule().fill(Theme.warning).frame(width: 14, height: 2)
                    Text(amounts ? "Budget \(figures.budgeted.wholeMoney(currency))" : "Budget")
                }
            }
            if let average = figures.usual?.month {
                HStack(spacing: 5) {
                    Text("- -").fontWeight(.bold)
                    Text(amounts ? "Usual \(average.wholeMoney(currency))" : "Usual")
                }
            }
        }
        .font(style == .inspector ? .caption : .footnote).foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(1)
    }

    // MARK: Stats

    private struct Stat {
        let label: String
        let value: String
        let detail: String?
        let color: Color
    }

    private func statItems(_ figures: Figures) -> [Stat] {
        var items: [Stat] = []
        let change = figures.usual?.change
        let changeColor = (change ?? 0) > 0.05 ? Theme.warning : (change ?? 0) < -0.05 ? Theme.positive : Theme.secondary
        items.append(Stat(label: "This month", value: figures.spent.wholeMoney(currency), detail: change.map(StatementModel.usualLabel),
                          color: changeColor))
        if let usual = figures.usual {
            let span = usual.soFar < usual.month ? "\(usual.soFar.wholeMoney(currency)) by \(Fixtures.today.monthDay)" : "6 months before"
            items.append(Stat(label: "Usual month", value: usual.month.wholeMoney(currency), detail: span, color: Theme.secondary))
        }
        if let lastYear = figures.lastYear, let date = Self.calendar.date(byAdding: .year, value: -1, to: month) {
            items.append(Stat(
                label: date.formatted(.dateTime.month(.abbreviated).year()), value: lastYear.wholeMoney(currency),
                detail: "same month", color: Theme.secondary
            ))
        }
        return items
    }

    private func statsRow(_ figures: Figures) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(statItems(figures), id: \.label) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label).font(.footnote).foregroundStyle(Theme.secondary)
                    Text(item.value).font(.title3.weight(.bold)).foregroundStyle(Theme.text).monospacedDigit()
                    if let detail = item.detail {
                        Text(detail).font(.footnote.weight(item.color == Theme.secondary ? .regular : .semibold))
                            .foregroundStyle(item.color)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension CategoryDetailView {
    // MARK: Mac inspector

    private func inspector(_ data: Data, _ figures: Figures) -> some View {
        let left = figures.left
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(category?.displayName ?? "Category").font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                        Text([category?.group, month.formatted(.dateTime.month(.wide).year())].compactMap { $0 }
                            .joined(separator: " \u{00B7} "))
                            .font(.callout).foregroundStyle(Theme.secondary)
                    }
                    if figures.hasBudget {
                        HStack(alignment: .firstTextBaseline) {
                            Text(abs(left).wholeMoney(currency)).font(.system(size: 24, weight: .bold))
                                .foregroundStyle(left >= 0 ? Theme.text : Theme.negative)
                            Text(left >= 0 ? "left" : "over").foregroundStyle(Theme.secondary)
                            Spacer()
                            Text("\(figures.spent.wholeMoney(currency)) of \(figures.available.wholeMoney(currency))")
                                .foregroundStyle(Theme.secondary)
                        }
                        .monospacedDigit()
                        ProgressLine(value: figures.spent / figures.available, color: statusColor(figures), height: 6, meaning: "used")
                        usedLine(figures, font: .callout)
                    }
                    Card(padding: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            HomeCardHeader(title: "Monthly spending", detail: "12 months", layout: .phone)
                            chart(figures, height: 100, wideLabels: false)
                            legend(figures)
                        }
                    }
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(statItems(figures), id: \.label) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.label).font(.caption).foregroundStyle(Theme.secondary)
                                Text(item.value).font(.body.weight(.bold)).foregroundStyle(Theme.text).monospacedDigit()
                                if let detail = item.detail { Text(detail).font(.caption.weight(.medium)).foregroundStyle(item.color) }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
                        }
                    }
                    payeesCard(data)
                }
                .padding(18)
            }
            averageButton(figures).padding(.horizontal, 18).padding(.bottom, 18)
        }
    }
}

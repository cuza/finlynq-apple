import SwiftUI

/// "Budget rules" (BudgetRules board): a category's rules, the ended ones, and what the next 12 months come to.
/// Tapping a rule or Add rule opens BudgetRuleEditor. iPhone and iPad; the Mac design uses MacBudgetRules.
struct BudgetRulesPage: View {
    let categoryId: Int
    let name: String
    /// The month the page was opened from, `YYYY-MM`.
    let month: String
    @Environment(Session.self) private var session
    @State private var editing: BudgetRuleDraft?

    private var key: String { "c:\(categoryId)" }
    private var currency: String { session.currency }
    private var current: String { BudgetModel.monthKey(Fixtures.today) }

    var body: some View {
        Reloader(id: "\(key)|\(month)|\(session.revision)", source: "budget rules") {
            try await session.api.budgetRules(key: key, month: month)
        } content: { view in
            content(view)
        }
        .navigationTitle("Budget rules")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add rule", systemImage: "plus") { editing = BudgetRuleDraft(start: max(month, current)) }.pageActionLabel()
            }
        }
        .sheet(item: $editing) { draft in BudgetRuleEditor(key: key, draft: draft) }
        #if DEBUG
        .task { if DebugRoute.current?.name.hasPrefix("budget-rule:") == true { editing = Self.debugDraft } }
        #endif
    }

    private func content(_ view: BudgetRulesView) -> some View {
        let open = view.rules.filter { !BudgetRuleModel.hasEnded($0.input, current: current) }
        let ended = view.rules.filter { BudgetRuleModel.hasEnded($0.input, current: current) }
        return Form {
            Section {
                if open.isEmpty {
                    Text("No rules yet. A rule sets this budget for every month it covers.").foregroundStyle(Theme.secondary)
                }
                ForEach(open) { rule in row(rule, from: view.from) }
            } header: {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(name) \u{00B7} a budget for every month a rule covers").font(.subheadline).foregroundStyle(Theme.secondary)
                        .textCase(nil)
                    Text("Rules")
                }
            }
            if !ended.isEmpty {
                Section("Ended") { ForEach(ended) { rule in row(rule, from: view.from).opacity(0.6) } }
            }
            Section {
                monthGrid(view)
            } header: {
                HStack {
                    Text("Next 12 months")
                    Spacer()
                    Text("\(view.months.compactMap(\.total).reduce(0, +).wholeMoney(currency)) in all").textCase(nil)
                }
            } footer: {
                Text("Rules add up when more than one covers a month. To change one month, edit the budget on the category page.")
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ rule: BudgetRule, from: String) -> some View {
        let input = rule.input
        let increase = BudgetRuleModel.increaseText(rule.increase) { $0.wholeMoney(currency) }
        let detail = [BudgetRuleModel.range(input), increase].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
        let trailing: String? = if let now = rule.fromMonthAmount {
            "\(now.wholeMoney(currency)) now"
        } else if rule.startMonth > from {
            "Starts \(BudgetRuleModel.name(rule.startMonth).prefix(3))"
        } else {
            nil
        }
        return Button { editing = BudgetRuleDraft(rule: rule) } label: {
            HStack(spacing: 12) {
                IconTile(symbol: "repeat", size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(rule.amount.wholeMoney(currency)) a month").fontWeight(.semibold).foregroundStyle(Theme.text)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 8)
                if let trailing { Text(trailing).font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit().fixedSize() }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Three tiles a row: the month, its budget, and an adjustment, "only", or a rule's step that month.
    private func monthGrid(_ view: BudgetRulesView) -> some View {
        let rules = view.rules.map(\.input)
        let money = { (value: Double) in value.wholeMoney(currency) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(view.months) { item in
                let tag: String? = item.override ? "only"
                    : item.adjustment != 0 ? (item.adjustment > 0 ? "+" : "") + money(item.adjustment)
                    : BudgetRuleModel.stepTag(rules, month: item.month, money: money)
                // The tag sits beside the month, so a long amount keeps the tile's full width.
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(BudgetRuleModel.name(item.month).prefix(3)).font(.footnote).foregroundStyle(Theme.secondary)
                        if let tag { Text(tag).font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent) }
                    }
                    Text(item.total.map(money) ?? "\u{2013}").font(.headline).foregroundStyle(Theme.text).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(item.month == view.from ? Theme.accentTint : Theme.page, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.vertical, 4)
    }

    #if DEBUG
    /// The rule the `budget-rule:<id>` debug route opens: the fixture's first rule.
    private static let debugDraft = BudgetRuleDraft(rule: .init(
        id: 41, key: "", amount: 30000, currency: "", startMonth: "2026-01", endMonth: nil,
        increase: .init(mode: "percent", value: 3, every: "year", stepMonth: 1), fromMonthAmount: nil
    ))
    #endif
}

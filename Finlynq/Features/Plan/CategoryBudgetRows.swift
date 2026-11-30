import SwiftUI

/// The budget under "Left this month" (Category, CategoryRules boards): the month's budget with Edit, how rules,
/// an adjustment and carried-in money make it up, the 3-month average, and the line's rules.
extension CategoryDetailView {
    @ViewBuilder
    func budgetRows(_ figures: Figures) -> some View {
        let plan = figures.line?.plan
        let ruleMade = plan?.ruleMade ?? false
        let monthName = month.formatted(.dateTime.month(.wide))
        HStack {
            Text("Budget").foregroundStyle(Theme.text)
            Spacer()
            Text(figures.budgeted > 0 || ruleMade
                ? "\(figures.budgeted.wholeMoney(currency)) \(ruleMade ? "in \(monthName)" : "/ month")" : "Not budgeted")
                .fontWeight(figures.budgeted > 0 ? .semibold : .regular)
                .foregroundStyle(figures.budgeted > 0 ? Theme.text : Theme.secondary)
            Button(figures.budgeted > 0 || ruleMade ? "Edit" : "Set") { editsBudget = true }
                .buttonStyle(.plain).foregroundStyle(Theme.accent).padding(.leading, 14)
        }
        .font(.body).monospacedDigit()
        Group {
            if let plan, ruleMade { ruleRows(plan, figures: figures) }
            if let carried = figures.line?.carriedIn, abs(carried) >= 0.5 {
                let previous = (Calendar(identifier: .gregorian).date(byAdding: .month, value: -1, to: month) ?? month)
                figureRow("Carried in from \(previous.formatted(.dateTime.month(.wide)))", signed(carried))
            }
        }
        .font(.subheadline).foregroundStyle(Theme.text).monospacedDigit()
        averageButton(figures)
        if let plan, plan.ruleCount > 0 {
            Divider().padding(.vertical, 4)
            Button { showsRules = true } label: {
                HStack {
                    Text("Budget rules").foregroundStyle(Theme.text)
                    Spacer()
                    Text("\(plan.ruleCount) \(plan.ruleCount == 1 ? "rule" : "rules")").foregroundStyle(Theme.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// "From your rule ↻ $412" with the rule's words under it, then the adjustment, or the amount used instead.
    @ViewBuilder
    private func ruleRows(_ plan: BudgetLinePlan, figures: Figures) -> some View {
        let data = BudgetLineData(line: figures.line, rules: figures.rules)
        let count = figures.rules == nil ? plan.ruleCount : data.active(in: monthKey).count
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(count == 1 ? "From your rule" : "From your rules")
                    Image(systemName: "repeat").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                Text(data.rulesTitle(month: monthKey, currency: currency)).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Text((plan.fromRules ?? 0).wholeMoney(currency)).strikethrough(plan.override)
                .foregroundStyle(plan.override ? Theme.secondary : Theme.text)
        }
        if plan.override {
            figureRow("Only this amount", figures.budgeted.wholeMoney(currency))
        } else if plan.adjustment != 0 {
            figureRow("Adjustment", signed(plan.adjustment))
        }
    }

    private func figureRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
        }
    }

    /// "+$20" or "−$20".
    func signed(_ value: Double) -> String { CategoryDetailModel.signed(value, currency: currency) }
}

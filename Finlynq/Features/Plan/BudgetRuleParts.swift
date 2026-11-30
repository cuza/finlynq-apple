import SwiftUI

/// The marker beside a budget that rules make (PlanRules, MacPlan boards): a repeat sign when the line follows its
/// rules this month, an amber pin when the month uses only its own amount. Nothing otherwise.
struct BudgetRuleMarker: View {
    let plan: BudgetLinePlan?

    var body: some View {
        if let plan, plan.ruleMade {
            Image(systemName: plan.override ? "pin.fill" : "repeat")
                .font(.caption.weight(.semibold))
                .foregroundStyle(plan.override ? Theme.warning : Theme.accent)
                .accessibilityLabel(plan.override ? "Only this amount this month" : "Follows a budget rule")
        }
    }
}

extension BudgetMonth.Line {
    /// "Includes $40 carried in", or the overspending a rollover line brought, for the line's row. Nil without any.
    func carriedText(_ currency: String) -> String? {
        guard let carried = carriedIn, abs(carried) >= 0.5 else { return nil }
        if carried > 0 { return "Includes \(carried.wholeMoney(currency)) carried in" }
        return "Less \((-carried).wholeMoney(currency)) overspent last month"
    }
}

/// A budget row's name with its rule marker and, under it, the money carried in (PlanRules board).
struct BudgetLineTitle: View {
    let line: BudgetMonth.Line
    let currency: String
    var lineLimit = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(line.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(lineLimit)
                BudgetRuleMarker(plan: line.plan)
            }
            if let carried = line.carriedText(currency) {
                Text(carried).font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit()
            }
        }
    }
}

/// What the row markers mean, under the filter chips (PlanRules) or the Mac table (MacPlan). Empty when no line has a
/// marker or carried money.
struct BudgetRulesLegend: View {
    let lines: [BudgetMonth.Line]
    var mac = false
    var month = Date()

    var body: some View {
        let rules = lines.contains { $0.plan?.ruleMade == true && $0.plan?.override == false }
        let only = lines.contains { $0.plan?.ruleMade == true && $0.plan?.override == true }
        let carried = lines.contains { abs($0.carriedIn ?? 0) >= 0.5 }
        if rules || only || carried {
            if mac {
                HStack(spacing: 16) {
                    if rules { Label("Follows a budget rule", systemImage: "repeat").labelStyle(Tinted(tint: Theme.accent)) }
                    if only { Label("Only this amount this month", systemImage: "pin.fill").labelStyle(Tinted(tint: Theme.warning)) }
                    if carried { Text("Left counts money carried in from \(previousMonth).") }
                }
                .font(.callout).foregroundStyle(Theme.secondary)
            } else {
                phoneText(rules: rules, only: only, carried: carried)
                    .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var previousMonth: String {
        (Calendar(identifier: .gregorian).date(byAdding: .month, value: -1, to: month) ?? month).formatted(.dateTime.month(.wide))
    }

    /// "↻ Follows a budget rule. Carried in is last month's leftover."
    private func phoneText(rules: Bool, only: Bool, carried: Bool) -> Text {
        let repeatIcon = Text(Image(systemName: "repeat")).foregroundStyle(Theme.accent)
        let pin = Text(Image(systemName: "pin.fill")).foregroundStyle(Theme.warning)
        return Text("""
        \(rules ? Text("\(repeatIcon) Follows a budget rule. ") : Text(""))\
        \(only ? Text("\(pin) Only this amount this month. ") : Text(""))\
        \(carried ? "Carried in is last month's leftover." : "")
        """)
    }

    private struct Tinted: LabelStyle {
        let tint: Color
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 5) { configuration.icon.foregroundStyle(tint); configuration.title }
        }
    }
}

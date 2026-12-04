import SwiftUI

/// One year or month with every line (ForecastMonth.dc.html): income, spending by group, debt payments and where it
/// leaves you. In months, a spending or income line opens how its amount was worked out.
struct ForecastPeriodSheet: View {
    let model: ForecastModel
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var openGroups: Set<String> = []
    @State private var traced: String?

    var body: some View {
        let periods = model.periods
        NavigationStack {
            if periods.indices.contains(index) {
                content(periods[index], count: periods.count)
            } else {
                ProgressView()
            }
        }
    }

    private func content(_ period: ForecastPeriod, count: Int) -> some View {
        let currency = model.result?.currency ?? "USD"
        let lines = period.lines
        return Form {
            Section {
                HStack {
                    Button("Previous", systemImage: "chevron.left") { step(-1) }.disabled(index == 0)
                    Spacer()
                    let unit = model.period == .years ? "Year" : "Month"
                    Text("\(unit) \(index + 1) of \(count) · \(model.real ? "Today's $" : "Future $")")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                    Spacer()
                    Button("Next", systemImage: "chevron.right") { step(1) }.disabled(index >= count - 1)
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            .listRowBackground(Color.clear)
            Section("Income") {
                ForEach(lines.filter { $0.type == .income }, id: \.key) { lineRow($0, period: period, currency: currency) }
                total("Total income", period.income, currency)
            }
            Section("Spending") {
                let spending = lines.filter { $0.type == .expense }
                ForEach(groups(spending), id: \.self) { group in
                    groupRows(group, spending.filter { $0.group == group }, period: period, currency: currency)
                }
                total("Total spending", period.expense, currency)
            }
            Section {
                ForEach(lines.filter { $0.type == .debt }, id: \.key) { lineRow($0, period: period, currency: currency) }
                total("Total debt payments", period.debtPayment, currency)
            } header: { Text("Debt payments") } footer: { Text("Interest is inside the payment.") }
            Section("Where it leaves you") {
                total("Net cash flow", period.net, currency, signed: true)
                amount("Moved to investments", period.toInvestments, currency)
                amount("Cash at end", period.cash, currency)
                amount("Investments at end", period.investments, currency)
                amount("Loans owed at end", period.loans, currency)
                total("Net worth at end", period.netWorth, currency)
            }
        }
        .forecastSheetForm()
        .navigationTitle(period.label)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { title(period) } }
        #endif
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private func title(_ period: ForecastPeriod) -> some View {
        VStack(spacing: 0) {
            Text(period.label).font(.headline)
            let retire = model.result?.retirement.map { plan in plan.age.map { "Retire at \($0)" }
                ?? "Retire \(ForecastText.monthLong(plan.month))" }
            let parts = [period.age.map { "Age \($0)" }, retire].compactMap { $0 }
            if !parts.isEmpty { Text(parts.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.secondary) }
        }
        .accessibilityElement(children: .combine)
    }

    private func step(_ delta: Int) {
        index += delta
        traced = nil
    }

    private func groups(_ lines: [ForecastPeriod.Line]) -> [String] {
        var seen: [String] = []
        for line in lines where !seen.contains(line.group) { seen.append(line.group) }
        return seen
    }

    @ViewBuilder
    private func groupRows(_ group: String, _ lines: [ForecastPeriod.Line], period: ForecastPeriod, currency: String) -> some View {
        let open = openGroups.contains(group)
        Button {
            if open { openGroups.remove(group) } else { openGroups.insert(group) }
        } label: {
            HStack {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(group).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                Spacer()
                let sum = lines.compactMap(\.amount)
                Text(sum.isEmpty ? "\u{2013}" : ForecastText.money(sum.reduce(0, +), currency)).font(.body.weight(.semibold))
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        if open { ForEach(lines, id: \.key) { lineRow($0, period: period, currency: currency).padding(.leading, 18) } }
    }

    @ViewBuilder
    private func lineRow(_ line: ForecastPeriod.Line, period: ForecastPeriod, currency: String) -> some View {
        let canTrace = period.month != nil && line.type != .debt && !line.key.hasPrefix("ev:")
        let value = line.amount.map { ForecastText.money($0, currency) } ?? "\u{2013}"
        if canTrace, let month = period.month {
            Button { traced = traced == line.key ? nil : line.key } label: {
                HStack {
                    Text(line.label).foregroundStyle(Theme.text)
                    Spacer()
                    Text(value).monospacedDigit().foregroundStyle(line.amount == nil ? Theme.secondary : Theme.text)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary.opacity(0.6))
                        .rotationEffect(.degrees(traced == line.key ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(traced == line.key ? Theme.accentTint : nil)
            if traced == line.key { ForecastTraceView(steps: model.trace(line.key, month: month), value: value, currency: currency) }
        } else {
            LabeledContent(line.label) {
                Text(value).monospacedDigit().foregroundStyle(line.amount == nil ? Theme.secondary : Theme.text)
            }
        }
    }

    private func amount(_ title: String, _ value: Double, _ currency: String) -> some View {
        LabeledContent(title) { Text(ForecastText.money(value, currency)).monospacedDigit().foregroundStyle(Theme.text) }
    }

    private func total(_ title: String, _ value: Double, _ currency: String, signed: Bool = false) -> some View {
        LabeledContent {
            Text(signed ? ForecastText.signed(value, currency) : ForecastText.money(value, currency)).monospacedDigit()
                .foregroundStyle(signed ? (value < 0 ? Theme.negative : Theme.positive) : Theme.text)
        } label: { Text(title) }
        .font(.body.weight(.semibold))
    }
}

/// "How $826 was worked out": each layer's step, from blank or the amount before it to the amount after it.
struct ForecastTraceView: View {
    let steps: [ForecastTraceStep]
    let value: String
    let currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How \(value) was worked out").font(.subheadline.weight(.semibold))
            if steps.isEmpty { Text("No layer applies to this line.").font(.footnote).foregroundStyle(Theme.secondary) }
            ForEach(steps.indices, id: \.self) { index in
                let step = steps[index]
                HStack(alignment: .top, spacing: 8) {
                    Text("\(index + 1)").foregroundStyle(Theme.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(step.label)
                        Text(step.detail ?? ForecastText.operationNames[step.operation] ?? "").foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Text("\(text(step.before)), then \(text(step.after))").monospacedDigit().multilineTextAlignment(.trailing)
                }
                .font(.footnote)
            }
        }
        .padding(12)
        .background(Theme.page, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func text(_ value: Double?) -> String { value.map { ForecastText.money($0, currency) } ?? "blank" }
}

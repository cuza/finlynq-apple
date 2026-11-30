import SwiftUI

/// A category's line in a month's budget, with its rules when it has any.
struct BudgetLineData {
    let line: BudgetMonth.Line?
    let rules: BudgetRulesView?

    /// `budget` is the month when the caller already has it.
    static func load(_ api: APIClient, categoryId: Int, month: String, budget: BudgetMonth? = nil) async throws -> Self {
        let budget = if let budget { budget } else { try await api.budgetMonth(month) }
        let line = budget.spending.flatMap(\.lines).first { $0.categoryId == categoryId || $0.key == "c:\(categoryId)" }
        guard (line?.plan?.ruleCount ?? 0) > 0 else { return .init(line: line, rules: nil) }
        let rules = await optionalLoad("budget rules") { try await api.budgetRules(key: "c:\(categoryId)", month: month) }
        return .init(line: line, rules: rules)
    }

    /// The rules covering `month`, as the sheet and the Mac card list them.
    func active(in month: String) -> [BudgetRule] {
        (rules?.rules ?? []).filter { BudgetRuleModel.isActive($0.input, in: month) }
    }

    /// "$400 a month, +3% every January" for one rule, "2 rules" for more.
    func rulesTitle(month: String, currency: String) -> String {
        let list = active(in: month)
        if list.count == 1 { return BudgetRuleModel.summary(list[0].input) { $0.wholeMoney(currency) } }
        let count = list.isEmpty ? line?.plan?.ruleCount ?? 0 : list.count
        return "\(count) \(count == 1 ? "rule" : "rules")"
    }

    /// The month's budget plus what was carried in: "Plus $24 carried in from October, so $456 to spend."
    static func carriedSentence(_ carried: Double, total: Double, month: String, currency: String) -> String? {
        guard abs(carried) >= 0.5 else { return nil }
        let previous = BudgetRuleModel.name(BudgetRuleModel.shift(month, by: -1))
        let amount = abs(carried).wholeMoney(currency)
        let lead = carried > 0 ? "Plus \(amount) carried in from" : "Less \(amount) overspent in"
        return "\(lead) \(previous), so \((total + carried).wholeMoney(currency)) to spend."
    }
}

/// "Dining budget" (BudgetLine, BudgetLineOnly boards): the month's budget from rules with an adjustment or "only this
/// amount", or a plain budget, and the rollover switches. iPhone and iPad; the Mac design uses MacBudgetPopover.
struct BudgetLineSheet: View {
    let categoryId: Int
    let name: String
    let month: Date
    @Environment(Session.self) private var session

    private var monthKey: String { BudgetModel.monthKey(month) }

    var body: some View {
        NavigationStack {
            Reloader(id: "\(categoryId)|\(monthKey)|\(session.revision)", source: "budget line") {
                try await BudgetLineData.load(session.api, categoryId: categoryId, month: monthKey)
            } content: { data in
                BudgetLineForm(categoryId: categoryId, name: name, month: monthKey, data: data)
            }
            .navigationTitle("\(name) budget")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }
}

private struct BudgetLineForm: View {
    let categoryId: Int
    let name: String
    let month: String
    let data: BudgetLineData
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BudgetLineDraft
    @State private var saving = false
    @State private var error: String?

    init(categoryId: Int, name: String, month: String, data: BudgetLineData) {
        (self.categoryId, self.name, self.month, self.data) = (categoryId, name, month, data)
        _draft = State(initialValue: BudgetLineDraft(line: data.line))
    }

    private var currency: String { session.currency }
    private var monthName: String { BudgetRuleModel.name(month) }

    var body: some View {
        Form {
            if draft.usesRules { rulesSection }
            Section {
                amountRows
            } header: {
                Text(BudgetRuleModel.long(month))
            } footer: {
                if let footer { Text(footer) }
            }
            Section {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(monthName) budget").fontWeight(.semibold)
                        if let total = draft.total,
                           let sentence = BudgetLineData.carriedSentence(draft.carriedIn, total: total, month: month, currency: currency) {
                            Text(sentence).font(.footnote).foregroundStyle(Theme.secondary)
                        }
                    }
                    Spacer()
                    Text(draft.total.map { $0.wholeMoney(currency) } ?? "\u{2013}").font(.title2.weight(.bold)).monospacedDigit()
                }
            }
            if data.line != nil {
                Section("Leftover") {
                    Toggle("Roll leftover into next month", isOn: $draft.rollover)
                    Toggle("Carry overspending too", isOn: $draft.carryOverspending).disabled(!draft.rollover)
                }
            }
            if let error { Text(error).foregroundStyle(Theme.negative) }
        }
        .formStyle(.grouped)
        .onChange(of: BudgetLineDraft(line: data.line)) { _, seed in draft = seed }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }.disabled(saving)
            }
        }
    }

    private var rulesSection: some View {
        Section("From rules") {
            HStack(spacing: 12) {
                IconTile(symbol: "repeat", tint: draft.only ? Theme.secondary : Theme.accent,
                         background: draft.only ? Theme.fill : Theme.accentTint, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(data.rulesTitle(month: month, currency: currency)).fontWeight(.medium)
                        .foregroundStyle(draft.only ? Theme.secondary : Theme.text)
                    Text(rulesDetail).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Text(draft.fromRules.wholeMoney(currency)).fontWeight(.semibold).monospacedDigit()
                    .strikethrough(draft.only).foregroundStyle(draft.only ? Theme.secondary : Theme.text)
            }
            NavigationLink { BudgetRulesPage(categoryId: categoryId, name: name, month: month) } label: {
                Text("Edit rules").foregroundStyle(Theme.accent)
            }
        }
    }

    /// "Since Jan 2026 · no end" for one rule, "Not used in November" while only this amount counts.
    private var rulesDetail: String {
        if draft.only { return "Not used in \(monthName)" }
        let list = data.active(in: month)
        return list.count == 1 ? BudgetRuleModel.range(list[0].input).replacingOccurrences(of: "From ", with: "Since ") : "Added together"
    }

    @ViewBuilder
    private var amountRows: some View {
        if draft.usesRules {
            if !draft.only { field("Adjustment", text: $draft.adjustment, prompt: "+0") }
            Toggle("Use only this amount", isOn: $draft.only)
            if draft.only { field("Amount", text: $draft.budget, prompt: "0") }
        } else {
            field("Budget", text: $draft.budget, prompt: "No budget")
            if let average = data.line?.average3, average > 0 {
                Button("Use 3-month average (\(average.wholeMoney(currency)))") { draft.budget = BudgetModel.draft(average.rounded()) }
            }
            NavigationLink { BudgetRulesPage(categoryId: categoryId, name: name, month: month) } label: {
                Text("Add a budget rule").foregroundStyle(Theme.accent)
            }
        }
    }

    private func field(_ label: String, text: Binding<String>, prompt: String) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(prompt))
                .multilineTextAlignment(.trailing).fontWeight(.semibold).monospacedDigit()
            #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
            #endif
        }
    }

    private var footer: String? {
        guard draft.usesRules else { return nil }
        if !draft.only {
            return "An adjustment adds to the rule amount in \(monthName) only. Type a minus sign to take some off."
        }
        let next = BudgetRuleModel.shift(month, by: 1)
        let back = data.rules?.months.first { $0.month == next }.map { " (\(($0.total ?? $0.fromRules).wholeMoney(currency)))" } ?? ""
        return "\(monthName) ignores the rules. \(BudgetRuleModel.name(next)) goes back to them\(back)."
    }

    private func save() async {
        if let problem = draft.problem { error = problem; return }
        saving = true
        defer { saving = false }
        do {
            try await draft.save(session.api, categoryId: categoryId, month: month)
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

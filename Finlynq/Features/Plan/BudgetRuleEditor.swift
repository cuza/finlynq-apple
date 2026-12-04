import SwiftUI

/// "Edit rule" and "New rule" (BudgetRuleEditor board): the amount a month, the months it covers, and an increase
/// every month or every year. Saving rewrites this month and later; months that have ended keep their budgets.
struct BudgetRuleEditor: View {
    let key: String
    @State private var draft: BudgetRuleDraft
    /// The rule as it was opened, for End this rule.
    @State private var original: BudgetRuleInput?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?
    @State private var confirmEnd = false

    init(key: String, draft: BudgetRuleDraft) {
        self.key = key
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft.id == nil ? nil : draft.input)
    }

    private var currency: String { session.currency }
    private var current: String { BudgetModel.monthKey(Fixtures.today) }
    private var money: (Double) -> String { { [currency] in $0.wholeMoney(currency) } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Amount a month") { amountField($draft.amount, prompt: "0") }
                    Picker("From", selection: $draft.start) { monthOptions(after: nil) }
                    Picker("Until", selection: $draft.end) {
                        Text("No end").tag(String?.none)
                        monthOptions(after: draft.start)
                    }
                }
                Section("Increase") {
                    Picker("Increase", selection: $draft.increase) {
                        ForEach(BudgetRuleDraft.Increase.allCases) { Text($0.title).tag($0) }
                    }
                        .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Increase")
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                if draft.increase != .none { increaseSection }
                if let input = draft.input { preview(input) }
                if draft.id != nil, let rule = original, !BudgetRuleModel.hasEnded(rule, current: current) {
                    Section {
                        Button("End this rule", role: .destructive) { confirmEnd = true }
                    } footer: {
                        Text("\(BudgetRuleModel.long(current)) and later stop getting its amount. "
                            + "Months that have ended keep their budgets.")
                    }
                }
                if let error { Text(error).foregroundStyle(Theme.negative) }
            }
            .formStyle(.grouped)
            .navigationTitle(draft.id == nil ? "New rule" : "Edit rule")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(saving) }
            }
            .confirmationDialog("End this rule?", isPresented: $confirmEnd, titleVisibility: .visible) {
                Button("End Rule", role: .destructive) { Task { await end() } }
            } message: {
                Text("Months that have ended keep their budgets.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }

    private var increaseSection: some View {
        Section {
            LabeledContent(draft.increase == .percent ? "Percent" : "Amount") {
                amountField($draft.step, prompt: draft.increase == .percent ? "3" : "25")
            }
            LabeledContent("Every") {
                Picker("Every", selection: $draft.every) { Text("Month").tag("month"); Text("Year").tag("year") }
                    .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Every").fixedSize()
            }
            if draft.every == "year" {
                Picker("In", selection: $draft.stepMonth) {
                    ForEach(1...12, id: \.self) { Text(BudgetRuleModel.monthNames[$0 - 1]).tag($0) }
                }
            }
        }
    }

    private func preview(_ input: BudgetRuleInput) -> some View {
        let summary = Text("\(BudgetRuleModel.summary(input, money: money)).").fontWeight(.semibold)
        return Section {
            Label {
                Text("\(summary) \(BudgetRuleModel.preview(input, current: current, money: money))")
            } icon: {
                Image(systemName: "repeat")
            }
            .font(.subheadline).foregroundStyle(Theme.accent)
            .listRowBackground(Theme.accentTint)
        }
    }

    private func amountField(_ text: Binding<String>, prompt: String) -> some View {
        TextField("Amount", text: text, prompt: Text(prompt))
            .multilineTextAlignment(.trailing).fontWeight(.semibold).monospacedDigit()
        #if os(iOS)
            .keyboardType(.numbersAndPunctuation)
        #endif
    }

    /// The editor's months, from `start` on when given.
    @ViewBuilder
    private func monthOptions(after start: String?) -> some View {
        let months = BudgetRuleModel.monthOptions(current: current, keeping: [draft.start, draft.end]).filter { $0 >= (start ?? "") }
        ForEach(months, id: \.self) { month in
            if start == nil { Text(BudgetRuleModel.long(month)).tag(month) } else { Text(BudgetRuleModel.long(month)).tag(Optional(month)) }
        }
    }

    private func save() async {
        guard draft.input != nil else { error = draft.problem; return }
        await run { try await draft.save(session.api, key: key) }
    }

    private func end() async {
        guard let id = draft.id, let rule = original else { return }
        await run { try await BudgetRuleDraft.end(session.api, id: id, rule: rule, current: current) }
    }

    private func run(_ work: () async throws -> Void) async {
        saving = true
        defer { saving = false }
        do {
            try await work()
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

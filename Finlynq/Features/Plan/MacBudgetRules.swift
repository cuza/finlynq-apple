#if os(macOS)
import SwiftUI

/// "Budget rules for Groceries" (MacBudgetRules board): the rules beside an editor for the selected one, and what the
/// next 12 months come to.
struct MacBudgetRules: View {
    let categoryId: Int
    let name: String
    let month: String
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Reloader(id: "\(categoryId)|\(month)|\(session.revision)", source: "budget rules") {
                try await session.api.budgetRules(key: "c:\(categoryId)", month: month)
            } content: { view in
                MacBudgetRulesContent(key: "c:\(categoryId)", name: name, view: view)
            }
            Divider()
            HStack {
                Text("Ending a rule stops it from this month on. Ended months keep their budgets.").foregroundStyle(Theme.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 660, height: 610)
    }
}

private struct MacBudgetRulesContent: View {
    let key: String
    let name: String
    let view: BudgetRulesView
    @Environment(Session.self) private var session
    @State private var selection: Int?
    @State private var draft: BudgetRuleDraft
    @State private var saving = false
    @State private var error: String?
    @State private var confirmEnd = false

    init(key: String, name: String, view: BudgetRulesView) {
        (self.key, self.name, self.view) = (key, name, view)
        let first = view.rules.first
        _selection = State(initialValue: first?.id)
        _draft = State(initialValue: first.map(BudgetRuleDraft.init(rule:)) ?? BudgetRuleDraft(start: view.from))
    }

    private var currency: String { session.currency }
    private var current: String { BudgetModel.monthKey(Fixtures.today) }
    private var money: (Double) -> String { { [currency] in $0.wholeMoney(currency) } }
    private var selected: BudgetRule? { view.rules.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Budget rules for \(name)").fontWeight(.bold)
                Text("Each month's budget is the rules active that month plus any adjustment you type. Rules fill this month and "
                    + "later. Months that have ended keep their budgets.")
                    .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 16) {
                ruleList.frame(width: 250, height: 238)
                editor
            }
            monthsTable
        }
        .padding(20)
        .onChange(of: selection) { _, id in
            error = nil
            draft = BudgetRuleDraft.editing(view.rules.first { $0.id == id }, from: view.from, current: current)
        }
        .confirmationDialog("End this rule?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End Rule", role: .destructive) { Task { await end() } }
        } message: {
            Text("\(BudgetRuleModel.long(current)) and later stop getting its amount. Months that have ended keep their budgets.")
        }
    }

    private var ruleList: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(view.rules) { rule in
                    let ended = BudgetRuleModel.hasEnded(rule.input, current: current)
                    let increase = BudgetRuleModel.increaseText(rule.increase, money: money)
                    let range = BudgetRuleModel.listRange(rule.input)
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(money(rule.amount)) a month").fontWeight(.semibold)
                            Text([increase, range].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")).font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "repeat")
                    }
                    .opacity(ended ? 0.55 : 1)
                    .tag(rule.id)
                }
            }
            .listStyle(.bordered)
            HStack(spacing: 0) {
                Button { selection = nil } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                    .help("New rule")
                Button { confirmEnd = true } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                    .disabled(!canEnd).help("End this rule")
                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(.top, 4)
        }
    }

    private var canEnd: Bool { selected.map { !BudgetRuleModel.hasEnded($0.input, current: current) } ?? false }

    private var editor: some View {
        let months = BudgetRuleModel.monthOptions(current: current, keeping: [draft.start, draft.end])
        return Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                label("Amount a month:")
                TextField("Amount", text: $draft.amount).multilineTextAlignment(.trailing).frame(width: 110).labelsHidden()
            }
            GridRow {
                label("From:")
                Picker("From", selection: $draft.start) { ForEach(months, id: \.self) { Text(BudgetRuleModel.short($0)).tag($0) } }
                    .labelsHidden().fixedSize()
            }
            GridRow {
                label("To:")
                Picker("To", selection: $draft.end) {
                    Text("No end").tag(String?.none)
                    ForEach(months.filter { $0 >= draft.start }, id: \.self) { Text(BudgetRuleModel.short($0)).tag(Optional($0)) }
                }
                .labelsHidden().fixedSize()
            }
            GridRow {
                label("Increase:")
                HStack {
                    Picker("Increase", selection: $draft.increase) {
                        ForEach(BudgetRuleDraft.Increase.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    if draft.increase != .none {
                        TextField("Step", text: $draft.step).multilineTextAlignment(.trailing).frame(width: 50).labelsHidden()
                        if draft.increase == .percent { Text("%") }
                    }
                }
            }
            if draft.increase != .none {
                GridRow {
                    label("Every:")
                    HStack {
                        Picker("Every", selection: $draft.every) { Text("Month").tag("month"); Text("Year").tag("year") }
                            .labelsHidden().fixedSize()
                        if draft.every == "year" {
                            Text("in").foregroundStyle(Theme.secondary)
                            Picker("In", selection: $draft.stepMonth) {
                                ForEach(1...12, id: \.self) { Text(BudgetRuleModel.monthNames[$0 - 1]).tag($0) }
                            }
                            .labelsHidden().fixedSize()
                        }
                    }
                }
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Text(error ?? draft.input.map { BudgetRuleModel.macPreview($0, current: current, money: money) } ?? "")
                    .font(.callout).foregroundStyle(error == nil ? Theme.secondary : Theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GridRow {
                Button("End Rule\u{2026}") { confirmEnd = true }.foregroundStyle(Theme.negative).disabled(!canEnd)
                HStack {
                    Spacer()
                    Button("Revert") { revert() }
                    Button(draft.id == nil ? "Add Rule" : "Save Rule") { Task { await save() } }
                        .buttonStyle(.borderedProminent).disabled(saving)
                }
            }
        }
        .monospacedDigit()
    }

    private func label(_ text: String) -> some View {
        Text(text).foregroundStyle(Theme.secondary).gridColumnAlignment(.trailing)
    }

    private var monthsTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Next 12 months").fontWeight(.semibold)
                Spacer()
                Text("Adjust a month from the Budget button on its page").font(.callout).foregroundStyle(Theme.secondary)
            }
            Table(view.months) {
                TableColumn("Month") { Text(BudgetRuleModel.short($0.month)) }
                TableColumn("Rules") { Text(money($0.fromRules)).frame(maxWidth: .infinity, alignment: .trailing) }
                TableColumn("Adjustment") { item in
                    let adjustment = item.adjustment == 0 ? "" : (item.adjustment > 0 ? "+" : "") + money(item.adjustment)
                    let text = item.override ? "only this amount" : adjustment
                    Text(text).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                }
                TableColumn("Budget") { item in
                    Text(item.total.map(money) ?? "\u{2013}").fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .tableStyle(.bordered(alternatesRowBackgrounds: false))
            .monospacedDigit()
        }
    }

    private func revert() {
        error = nil
        draft = BudgetRuleDraft.editing(selected, from: view.from, current: current)
    }

    private func save() async {
        guard draft.input != nil else { error = draft.problem; return }
        await run { try await draft.save(session.api, key: key) }
    }

    private func end() async {
        guard let rule = selected else { return }
        await run { try await BudgetRuleDraft.end(session.api, id: rule.id, rule: rule.input, current: current) }
    }

    private func run(_ work: () async throws -> Void) async {
        saving = true
        error = nil
        defer { saving = false }
        do {
            try await work()
            await session.didSave()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif

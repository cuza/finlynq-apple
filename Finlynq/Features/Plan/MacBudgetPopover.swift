#if os(macOS)
import SwiftUI

/// The category's Budget button on the Mac (MacCategory board): a popover with the rules' amount, an adjustment or
/// "only this amount", what was carried in, and the rollover switches. A line without rules gets a plain budget field.
/// Rules… opens MacBudgetRules.
struct MacBudgetButton: View {
    let categoryId: Int
    let name: String
    let month: Date
    let data: BudgetLineData
    @State private var showsPopover = false
    @State private var showsRules = false

    var body: some View {
        Button { showsPopover = true } label: {
            Label("Budget", systemImage: "pencil").labelStyle(.titleAndIcon)
        }
        .help("Edit this month's budget")
        .keyboardShortcut("e")
        .popover(isPresented: $showsPopover, arrowEdge: .bottom) {
            MacBudgetPopover(categoryId: categoryId, month: BudgetModel.monthKey(month), data: data, isPresented: $showsPopover) {
                showsPopover = false
                showsRules = true
            }
        }
        .sheet(isPresented: $showsRules) { MacBudgetRules(categoryId: categoryId, name: name, month: BudgetModel.monthKey(month)) }
        #if DEBUG
        .task {
            let route = DebugRoute.current?.name ?? ""
            if route.hasPrefix("budget-line:") { showsPopover = true }
            if route.hasPrefix("budget-rules:") || route.hasPrefix("budget-rule:") { showsRules = true }
        }
        #endif
    }
}

private struct MacBudgetPopover: View {
    let categoryId: Int
    let month: String
    let data: BudgetLineData
    @Binding var isPresented: Bool
    let openRules: () -> Void
    @Environment(Session.self) private var session
    @State private var draft: BudgetLineDraft
    @State private var saving = false
    @State private var error: String?

    init(categoryId: Int, month: String, data: BudgetLineData, isPresented: Binding<Bool>, openRules: @escaping () -> Void) {
        (self.categoryId, self.month, self.data, self.openRules) = (categoryId, month, data, openRules)
        _isPresented = isPresented
        _draft = State(initialValue: BudgetLineDraft(line: data.line))
    }

    private var currency: String { session.currency }
    private var monthName: String { BudgetRuleModel.name(month) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(monthName) budget").fontWeight(.bold)
            if draft.usesRules {
                figure("From rules (\(draft.plan?.ruleCount ?? 0))", draft.fromRules.wholeMoney(currency), struck: draft.only)
                if !draft.only { field("Adjustment (+ adds, \u{2212} takes off)", text: $draft.adjustment) }
                Toggle(isOn: $draft.only) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use only this amount this month")
                        Text("Ignores the rules for \(monthName).").font(.callout).foregroundStyle(Theme.secondary)
                    }
                }
                if draft.only { field("Amount", text: $draft.budget) }
            } else {
                field("Budget", text: $draft.budget)
            }
            Divider().padding(.vertical, 2)
            figure("\(monthName) budget", draft.total.map { $0.wholeMoney(currency) } ?? "\u{2013}").fontWeight(.semibold)
            if abs(draft.carriedIn) >= 0.5 {
                let previous = BudgetRuleModel.name(BudgetRuleModel.shift(month, by: -1))
                figure("Carried in from \(previous)", (draft.carriedIn > 0 ? "+" : "") + draft.carriedIn.wholeMoney(currency),
                       tint: draft.carriedIn > 0 ? Theme.positive : Theme.negative)
                figure("Available to spend", draft.available.wholeMoney(currency))
            }
            if data.line != nil {
                Toggle("Roll leftover into next month", isOn: $draft.rollover).padding(.top, 4)
                Toggle("Carry overspending too", isOn: $draft.carryOverspending).disabled(!draft.rollover)
            }
            if let error { Text(error).foregroundStyle(Theme.negative).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Rules\u{2026}", action: openRules).buttonStyle(.link)
                Spacer()
                Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button("Save") { Task { await save() } }.keyboardShortcut(.defaultAction).disabled(saving)
            }
            .padding(.top, 4)
        }
        .toggleStyle(.checkbox)
        .monospacedDigit()
        .padding(14)
        .frame(width: 300)
    }

    private func figure(_ label: String, _ value: String, struck: Bool = false, tint: Color = Theme.text) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.secondary)
            Spacer()
            Text(value).fontWeight(.semibold).strikethrough(struck).foregroundStyle(struck ? Theme.secondary : tint)
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout).foregroundStyle(Theme.secondary)
            TextField(label, text: text).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).labelsHidden()
        }
    }

    private func save() async {
        if let problem = draft.problem { error = problem; return }
        saving = true
        defer { saving = false }
        do {
            try await draft.save(session.api, categoryId: categoryId, month: month)
            isPresented = false
            await session.didSave()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif

import SwiftUI

/// "New goal" and "Edit goal": name, type, target, how progress is measured, an optional target month, linked
/// accounts and a note (GoalEditorGrowth.dc.html; the Mac keeps this grouped form). A growth goal counts what the
/// linked accounts gained since its start date. The server picks a new goal's currency from its first linked account,
/// else the display currency.
struct GoalEditor: View {
    /// Nil for a new goal.
    let goal: Goal?
    /// Runs after a delete, before the sheet closes. A goal's own page sets a flag here and closes itself once the sheet
    /// is gone, instead of showing "Goal not found". Popping while the sheet is still dismissing can be dropped.
    let onDelete: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var draft: GoalDraft
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDelete = false

    static let types = [("savings", "Savings"), ("emergency_fund", "Emergency fund"), ("debt_payoff", "Debt payoff"),
                        ("investment", "Investment")]

    init(goal: Goal? = nil, onDelete: @escaping () -> Void = {}) {
        self.goal = goal
        self.onDelete = onDelete
        _draft = State(initialValue: GoalDraft(goal: goal, today: Fixtures.today))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("e.g. Emergency fund"))
                    Picker("Type", selection: $draft.type) { ForEach(Self.types, id: \.0) { Text($0.1).tag($0.0) } }
                    TextField(growth ? "Grow by" : "Target", text: $draft.target, prompt: Text("Target amount"))
                    #if os(iOS)
                        .keyboardType(.decimalPad)
                    #endif
                }
                measureBy
                Section {
                    Toggle("Target date", isOn: $draft.hasDeadline)
                    if draft.hasDeadline { DatePicker("By", selection: $draft.deadline, displayedComponents: .date) }
                }
                Section {
                    ForEach(session.accounts.filter { !$0.archived }) { account in
                        Toggle(account.displayName, isOn: Binding {
                            draft.accountIds.contains(account.id)
                        } set: { linked in
                            if linked { draft.accountIds.insert(account.id) } else { draft.accountIds.remove(account.id) }
                        })
                    }
                } header: {
                    Text("Linked accounts")
                } footer: {
                    if growth { Text("Growth adds up across every linked account. A growth goal needs at least one.") }
                }
                Section { TextField("Note", text: $draft.note, axis: .vertical) }
                if let error { Text(error).foregroundStyle(Theme.negative) }
                if goal != nil {
                    Button("Delete goal", role: .destructive) { confirmDelete = true }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(goal == nil ? "New goal" : "Edit goal")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(!draft.canSave || saving)
                }
            }
            .confirmationDialog("Delete this goal?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await delete() } }
            } message: {
                Text("Your accounts and transactions are not affected.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 480)
        #endif
    }

    private var growth: Bool { draft.growth }

    /// Reach a balance or grow by an amount, with the growth goal's start date. The server refuses a start date in the
    /// future, so the picker ends today.
    @ViewBuilder
    private var measureBy: some View {
        Section {
            Picker("Measure by", selection: $draft.mode) {
                Text("Reach a balance").tag("balance")
                Text("Grow by an amount").tag("growth")
            }
            .pickerStyle(.segmented)
            #if os(iOS)
            .labelsHidden().listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            #endif
        } header: {
            #if os(iOS)
            Text("Measure by")
            #endif
        }
        if growth {
            Section {
                DatePicker("Start date", selection: $draft.startDate, in: ...Fixtures.today, displayedComponents: .date)
            } footer: {
                Text("Counts how much the linked accounts grew since the start date. Money already in them doesn't count. "
                    + "Money you move in does.")
            }
        }
    }

    private func save() async {
        let accounts = session.accounts.map(\.id)
        guard let input = draft.input(accounts: accounts) else { return }
        saving = true
        defer { saving = false }
        // The server checks a growth goal's start date and accounts, and its 400 message shows under the form.
        do {
            if let goal, let update = draft.update(id: goal.id, accounts: accounts) {
                try await session.api.updateGoal(update)
            } else {
                try await session.api.createGoal(input)
            }
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() async {
        guard let goal else { return }
        do {
            try await session.api.deleteGoal(id: goal.id)
            onDelete()
            dismiss()
            await session.didSave()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

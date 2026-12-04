import SwiftUI

/// "New goal" and "Edit goal": name, type, target, how progress is measured, an optional target month, linked
/// accounts with how much of each the goal counts, and a note (GoalEditorGrowth.dc.html, GoalEditorPart.dc.html,
/// MacGoalEditor.dc.html). A growth goal counts what the linked accounts gained since its start date. Each linked
/// account counts in full, up to an amount or a percent; a note warns when the goals claim more of an account than it
/// holds, and never stops Save. The server picks a new goal's currency from its first linked account, else the display
/// currency.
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
    /// Each account's balance now, for the claim line under a linked account. Empty until loaded.
    @State private var balances: [Int: Double] = [:]
    /// Every goal, whose claims on a shared account the claim line adds up.
    @State private var goals: [Goal] = []

    static let types = [("savings", "Savings"), ("emergency_fund", "Emergency fund"), ("debt_payoff", "Debt payoff"),
                        ("investment", "Investment")]
    private static let sharedNote = "When goals share an account, count an amount or a percent of it so its money isn't counted twice."

    init(goal: Goal? = nil, onDelete: @escaping () -> Void = {}) {
        self.goal = goal
        self.onDelete = onDelete
        _draft = State(initialValue: GoalDraft(goal: goal, today: Fixtures.today))
    }

    private var growth: Bool { draft.growth }
    private var accounts: [Account] { session.accounts.filter { !$0.archived } }
    /// The currency an amount is counted in: the goal's, else the first linked account's, as the server picks it.
    private var currency: String {
        goal?.currency ?? GoalDraft.ordered(draft.accountIds, accounts: accounts.map(\.id)).first
            .flatMap { id in accounts.first { $0.id == id }?.currency } ?? session.currency
    }

    var body: some View {
        content
            .confirmationDialog("Delete this goal?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await delete() } }
            } message: {
                Text("Your accounts and transactions are not affected.")
            }
            .task {
                async let dashboard = optionalLoad("goal editor balances") { try await session.api.dashboard().balances }
                async let all = optionalLoad("goal editor goals") { try await session.api.goals() }
                balances = Dictionary(((await dashboard) ?? []).map { ($0.accountId, $0.balance) }) { first, _ in first }
                goals = await all ?? []
            }
    }

    // MARK: iPhone and iPad

    #if os(iOS)
    private var content: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("e.g. Emergency fund"))
                    Picker("Type", selection: $draft.type) { ForEach(Self.types, id: \.0) { Text($0.1).tag($0.0) } }
                    TextField(growth ? "Grow by" : "Target", text: $draft.target, prompt: Text("Target amount"))
                        .keyboardType(.decimalPad)
                }
                Section {
                    modePicker.pickerStyle(.segmented).labelsHidden()
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                } header: {
                    Text("Measure by")
                }
                if growth {
                    Section {
                        DatePicker("Start date", selection: $draft.startDate, in: ...Fixtures.today, displayedComponents: .date)
                    } footer: {
                        Text("Counts how much the linked accounts grew since the start date. Money already in them doesn't count. "
                            + "Money you move in does.")
                    }
                }
                Section {
                    Toggle("Target date", isOn: $draft.hasDeadline)
                    if draft.hasDeadline { DatePicker("By", selection: $draft.deadline, displayedComponents: .date) }
                }
                Section {
                    ForEach(accounts) { account in
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(account.displayName, isOn: linked(account.id))
                            if draft.accountIds.contains(account.id) { allocation(account) }
                        }
                    }
                } header: {
                    Text("Linked accounts")
                } footer: {
                    Text(growth ? "Growth adds up across every linked account. A growth goal needs at least one. " + Self.sharedNote
                        : "Whole counts the full balance. When goals share an account, count an amount or a percent of it "
                            + "instead. A warning never stops you saving.")
                }
                Section { TextField("Note", text: $draft.note, axis: .vertical) }
                if let error { Text(error).foregroundStyle(Theme.negative) }
                if goal != nil {
                    Button("Delete goal", role: .destructive) { confirmDelete = true }
                }
            }
            .formStyle(.grouped)
            .keyboardDoneButton()
            .navigationTitle(goal == nil ? "New goal" : "Edit goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(!draft.canSave || saving)
                }
            }
        }
    }

    /// Whole, Amount or Percent, the value, and the claim line (GoalEditorPart.dc.html).
    private func allocation(_ account: Account) -> some View {
        let kind = allocationKind(account.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                kindPicker(account).pickerStyle(.segmented).labelsHidden().fixedSize()
                if kind.wrappedValue != .whole {
                    HStack(spacing: 2) {
                        TextField(kind.wrappedValue == .percent ? "50" : "0", text: allocationValue(account.id))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                            .accessibilityLabel(kind.wrappedValue == .percent ? "Percent of \(account.displayName)"
                                                : "Amount of \(account.displayName)")
                        Text(kind.wrappedValue == .percent ? "%" : currency).foregroundStyle(Theme.secondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Theme.fill.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            if growth && kind.wrappedValue != .whole { Text("of its growth").font(.footnote).foregroundStyle(Theme.secondary) }
            claimLine(account)
        }
    }
    #endif

    // MARK: Mac

    #if os(macOS)
    private var content: some View {
        VStack(spacing: 0) {
            Text(goal == nil ? "New goal" : "Edit goal").font(.headline).padding(.top, 18).padding(.bottom, 10)
            FitOrScroll {
                Form {
                    TextField("Name", text: $draft.name, prompt: Text("e.g. Emergency fund")).frame(maxWidth: 300)
                    Picker("Type", selection: $draft.type) { ForEach(Self.types, id: \.0) { Text($0.1).tag($0.0) } }.frame(width: 260)
                    LabeledContent("Measure by") {
                        VStack(alignment: .leading, spacing: 4) {
                            modePicker.pickerStyle(.segmented).labelsHidden().fixedSize()
                            MacNote(growth ? "Counts only what the linked accounts grow from the start date. Money already in "
                                + "them, or saved there for other goals, isn't counted." : "Counts what the linked accounts hold.")
                        }
                    }
                    TextField(growth ? "Grow by" : "Target", text: $draft.target, prompt: Text("Target amount")).frame(width: 200)
                    if growth {
                        LabeledContent("Start date") {
                            VStack(alignment: .leading, spacing: 4) {
                                DatePicker("Start date", selection: $draft.startDate, in: ...Fixtures.today, displayedComponents: .date)
                                    .labelsHidden().fixedSize()
                                MacNote("Growth is measured from the linked balance the day before. It can't be in the future.")
                            }
                        }
                    }
                    Toggle("Set a target date", isOn: $draft.hasDeadline)
                    if draft.hasDeadline {
                        DatePicker("Target date", selection: $draft.deadline, displayedComponents: .date).fixedSize()
                    }
                    LabeledContent("Linked accounts") {
                        VStack(alignment: .leading, spacing: 6) {
                            macAccounts
                            MacNote((growth ? "Growth adds up across every linked account. A growth goal needs at least one. "
                                : "Whole account counts the full balance. ") + Self.sharedNote)
                        }
                    }
                    TextField("Note", text: $draft.note, prompt: Text("Optional")).frame(maxWidth: 300)
                }
                .formStyle(.columns)
                .padding(.horizontal, 20).padding(.bottom, 14)
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.negative).padding(.bottom, 8) }
            Divider()
            HStack {
                if goal != nil { Button("Delete Goal\u{2026}", role: .destructive) { confirmDelete = true } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { Task { await save() } }.keyboardShortcut(.defaultAction).disabled(!draft.canSave || saving)
            }
            .padding(16)
        }
        .frame(width: 560)
    }

    /// Each account with a checkbox and its balance; a linked one adds Counts, the value and the claim line
    /// (MacGoalEditor.dc.html).
    private var macAccounts: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(accounts) { account in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle(account.displayName, isOn: linked(account.id))
                        Spacer()
                        if let balance = balances[account.id] {
                            Text(balance.money(account.currency)).foregroundStyle(Theme.secondary).monospacedDigit()
                        }
                    }
                    if draft.accountIds.contains(account.id) {
                        let kind = allocationKind(account.id)
                        HStack(spacing: 6) {
                            Text("Counts").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            kindPicker(account).labelsHidden().fixedSize()
                            if kind.wrappedValue != .whole {
                                TextField(kind.wrappedValue == .percent ? "Percent" : "Amount", text: allocationValue(account.id))
                                    .labelsHidden().frame(width: 80).multilineTextAlignment(.trailing)
                                Text(kind.wrappedValue == .percent ? "%" : currency).foregroundStyle(Theme.secondary)
                                if growth { Text("of its growth").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                            }
                        }
                        .padding(.leading, 20)
                        claimLine(account).padding(.leading, 20)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                if account.id != accounts.last?.id { Divider() }
            }
        }
        .frame(maxWidth: 360, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.cardBorder))
    }
    #endif

    // MARK: Shared controls

    private var modePicker: some View {
        Picker("Measure by", selection: $draft.mode) {
            #if os(macOS)
            Text("Whole balance").tag("balance")
            Text("Growth from a date").tag("growth")
            #else
            Text("Reach a balance").tag("balance")
            Text("Grow by an amount").tag("growth")
            #endif
        }
    }

    private func kindPicker(_ account: Account) -> some View {
        Picker("How much of \(account.displayName) counts", selection: allocationKind(account.id)) {
            ForEach(GoalAllocation.Kind.allCases, id: \.self) { kind in
                #if os(macOS)
                Text(kind == .whole ? "Whole account" : kind.rawValue).tag(kind)
                #else
                Text(kind.rawValue).tag(kind)
                #endif
            }
        }
    }

    /// Under a linked account: what's wrong with the value, the amber over-claim note, or its balance and what no goal
    /// counts yet. Nothing until the balances load.
    @ViewBuilder
    private func claimLine(_ account: Account) -> some View {
        let allocation = draft.allocations[account.id]
        if let problem = allocation?.problem {
            Text(problem).font(.footnote).foregroundStyle(Theme.negative)
        } else if let balance = balances[account.id] {
            let claim = GoalModel.claim(account: account.id, balance: balance, draft: draft, editing: goal?.id, goals: goals)
            if claim.over {
                let whole = (allocation?.kind ?? .whole) == .whole
                let claimed = claim.percent > 100.0001
                    ? "\(claim.percent.formatted(.number.precision(.fractionLength(0...2))))% of \(account.displayName)"
                    : "\(claim.claimed.money(account.currency)) of \(max(balance, 0).money(account.currency))"
                SharedBalanceNote(text: "Goals claim \(claimed) (\(claim.goals) goals). "
                    + (whole ? "Count an amount or a percent here." : "Lower one so the same money isn't counted twice."))
            } else {
                Text("Balance \(balance.money(account.currency)) \u{00B7} no goal counts \(claim.unclaimed.money(account.currency)) of it")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func linked(_ id: Int) -> Binding<Bool> {
        Binding { draft.accountIds.contains(id) } set: { linked in
            if linked { draft.accountIds.insert(id) } else { draft.accountIds.remove(id) }
        }
    }

    private func allocationKind(_ id: Int) -> Binding<GoalAllocation.Kind> {
        Binding { draft.allocations[id]?.kind ?? .whole } set: { kind in
            draft.allocations[id, default: GoalAllocation()].kind = kind
        }
    }

    private func allocationValue(_ id: Int) -> Binding<String> {
        Binding { draft.allocations[id]?.value ?? "" } set: { draft.allocations[id, default: GoalAllocation()].value = $0 }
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

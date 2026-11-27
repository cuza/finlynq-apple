import SwiftUI

/// "Add bill": a subscription with a name, amount, how often and the next payment date. With `editing`, the same
/// form edits that bill and can delete it.
struct AddBillSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let editing: Subscription?
    @State private var name: String
    @State private var amount: String
    @State private var frequency: String
    @State private var next: Date
    @State private var accountId: Int?
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDelete = false

    init(editing: Subscription? = nil) {
        self.editing = editing
        _name = State(initialValue: editing?.name ?? "")
        _amount = State(initialValue: editing.map { BudgetModel.draft($0.amount) } ?? "")
        _frequency = State(initialValue: editing?.frequency ?? "monthly")
        _next = State(initialValue: editing?.nextDate.flatMap(APIDate.parse) ?? Fixtures.today)
        _accountId = State(initialValue: editing?.accountId)
    }

    static let frequencies = [
        ("weekly", "Weekly"), ("biweekly", "Every 2 weeks"), ("monthly", "Monthly"), ("quarterly", "Quarterly"),
        ("semi-annual", "Twice a year"), ("annual", "Yearly")
    ]

    /// "Monthly", "Every 2 weeks".
    static func frequencyLabel(_ frequency: String) -> String {
        frequencies.first { $0.0 == frequency }?.1 ?? frequency.capitalized
    }

    private var value: Double? { BudgetModel.amount(amount).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name, prompt: Text("e.g. Netflix, car insurance"))
                TextField("Amount", text: $amount, prompt: Text("Amount per payment"))
                #if os(iOS)
                    .keyboardType(.decimalPad)
                #endif
                Picker("How often", selection: $frequency) {
                    ForEach(Self.frequencies, id: \.0) { Text($0.1).tag($0.0) }
                }
                DatePicker("Next payment", selection: $next, displayedComponents: .date)
                Picker("Paid from", selection: $accountId) {
                    Text("None").tag(Int?.none)
                    ForEach(session.accounts.filter { !$0.archived }) { Text($0.displayName).tag(Int?.some($0.id)) }
                }
                if let error { Text(error).foregroundStyle(Theme.negative) }
                if editing != nil {
                    Section { Button("Delete bill", role: .destructive) { confirmDelete = true }.disabled(saving) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(editing == nil ? "Add bill" : "Edit bill")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || value == nil || saving)
                }
            }
            .confirmationDialog("Delete this bill?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await delete() } }
            } message: {
                Text("Finlynq stops tracking it. Past transactions stay.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 340)
        #endif
    }

    private func save() async {
        guard let value else { return }
        saving = true
        defer { saving = false }
        let account = session.accounts.first { $0.id == accountId }
        let input = SubscriptionInput(
            name: name.trimmingCharacters(in: .whitespaces), amount: value,
            currency: account?.currency ?? editing?.currency ?? session.currency,
            frequency: frequency, categoryId: editing?.categoryId, accountId: accountId, nextDate: APIDate.string(next),
            notes: editing?.notes
        )
        do {
            if let editing {
                try await session.api.updateSubscription(id: editing.id, input)
            } else {
                try await session.api.createSubscription(input)
            }
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() async {
        guard let editing else { return }
        saving = true
        defer { saving = false }
        do {
            try await session.api.deleteSubscription(id: editing.id)
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

import SwiftUI

/// Changes a loan's name, rate, payment (or term) and extra payment. Only the fields the user changed are sent, so
/// edits made on the website to anything else stay as they are.
struct EditLoanSheet: View {
    let loan: Loan
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rate = ""
    /// The payment for a loan saved with one, else the term in months.
    @State private var payment = ""
    @State private var extra = ""
    @State private var saving = false
    @State private var error: String?

    /// Loans saved with a term let the server work out the payment, so the sheet edits the term instead.
    private var byTerm: Bool { WealthModel.editsTerm(loan) }
    private static let plain = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...4)).grouping(.never)

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Annual rate (%)", text: $rate).numberPad()
                TextField(byTerm ? "Term (months)" : "Payment", text: $payment).numberPad()
                TextField("Extra each payment", text: $extra).numberPad()
                if let error { Text(error).foregroundStyle(Theme.negative) }
            }
            .formStyle(.grouped)
            .navigationTitle("Edit loan")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(saving) }
            }
            .onAppear {
                name = loan.displayName
                rate = loan.annualRate.formatted(Self.plain)
                payment = byTerm ? loan.termMonths.map(String.init) ?? "" : loan.paymentAmount.map { $0.formatted(Self.plain) } ?? ""
                extra = (loan.extraPayment ?? 0).formatted(Self.plain)
            }
        }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 300)
        #endif
    }

    private func save() async {
        let update: LoanUpdate
        switch WealthModel.loanChanges(loan, name: name, rate: rate, payment: payment, extra: extra) {
        case .failure(let failure):
            error = failure.message
            return
        case .success(let value): update = value
        }
        saving = true
        defer { saving = false }
        do {
            try await session.api.updateLoan(update)
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Adds a loan with `POST /api/loans` (Debts and the Mac debts list). Linking an account makes its balance the
/// loan's balance; the loan takes that account's currency.
struct AddLoanSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var draft = WealthModel.LoanDraft()
    @State private var saving = false
    @State private var error: String?

    private var liabilities: [Account] { WealthModel.loanAccounts(session.accounts) }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $draft.name)
                Picker("Type", selection: $draft.type) {
                    Text("Loan").tag("loan")
                    Text("Mortgage").tag("mortgage")
                    Text("Student loan").tag("student")
                    Text("Lease").tag("lease")
                }
                Picker("Account", selection: $draft.accountId) {
                    Text("None").tag(Int?.none)
                    ForEach(liabilities) { Text($0.displayName).tag(Int?.some($0.id)) }
                }
                TextField("Amount borrowed", text: $draft.principal).numberPad()
                TextField("Annual rate (%)", text: $draft.rate).numberPad()
                TextField("Monthly payment", text: $draft.payment).numberPad()
                DatePicker("Start date", selection: $draft.start, displayedComponents: .date)
                if let error { Text(error).foregroundStyle(Theme.negative) }
            }
            .formStyle(.grouped)
            .navigationTitle("New loan")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await save() } }.disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 400)
        #endif
    }

    private func save() async {
        let currency = session.accounts.first { $0.id == draft.accountId }?.currency ?? session.currency
        let input: LoanInput
        switch WealthModel.newLoan(draft, currency: currency) {
        case .failure(let failure):
            error = failure.message
            return
        case .success(let value): input = value
        }
        saving = true
        defer { saving = false }
        do {
            try await session.api.createLoan(input)
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

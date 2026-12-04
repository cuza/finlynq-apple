import SwiftUI

/// New loan and Edit loan in one form (LoanEditor.dc.html, LoanEditorBalloon.dc.html, MacLoanEditor.dc.html): what it
/// is, how it's repaid, the payments, the interest and a summary that updates as you type. Linking an account makes its
/// balance the loan's balance, and a new loan takes that account's currency. An edit sends only the fields that
/// changed, so what was set on the website stays as it is.
struct LoanEditor: View {
    /// Nil for a new loan.
    var loan: Loan?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var form: LoanForm
    @State private var saving = false
    @State private var error: String?
    /// The form as it opened, which an edit compares against.
    private let original: LoanForm

    init(loan: Loan? = nil) {
        self.loan = loan
        let form = LoanForm(loan: loan, today: Fixtures.today)
        original = form
        _form = State(initialValue: form)
    }

    private var title: String { loan == nil ? "New loan" : "Edit loan" }
    private var saveTitle: String { loan == nil ? "Add" : "Save" }
    private var canSave: Bool { !form.name.trimmingCharacters(in: .whitespaces).isEmpty && !saving }
    private var liabilities: [Account] {
        // A loan already on an archived account keeps it in the menu.
        session.accounts.filter { ($0.type == "L" && !$0.archived) || $0.id == loan?.accountId }
    }
    private var expenseCategories: [Category] { session.categories.filter { $0.type == "E" } }
    private var currency: String {
        loan?.currency ?? session.accounts.first { $0.id == form.accountId }?.currency ?? session.currency
    }
    private var repaymentNote: String {
        form.balloon ? "Payments leave a lump sum at the end, like a lease buyout or residual."
            : "Level payments bring it to 0, with more interest early on."
    }
    private var paymentsNote: String {
        if form.setBy == .amount {
            return form.balloon ? "Finlynq works out how long it takes to reach the end payment."
                : "Finlynq works out how long it takes to pay off."
        }
        return "Finlynq works out each payment. Pick Payments to enter an exact count, such as 78 payments every 2 weeks."
    }
    #if os(macOS)
    private static let isMac = true
    #else
    private static let isMac = false
    #endif
    private static let rateNote = "Charged on the balance still owed, so it falls as you pay."
    private static let webNote = "This loan's payments follow a schedule or interest set on the Finlynq website, so they stay as they are."

    var body: some View { content }

    // MARK: iPhone and iPad

    #if os(iOS)
    private var content: some View {
        NavigationStack {
            Form {
                Section {
                    field("Name") { TextField("Name", text: $form.name, prompt: Text("e.g. Honda Civic")) }
                    field("Label") { TextField("Label", text: $form.label, prompt: Text("Loan")) }
                    suggestions
                    Picker("Account", selection: $form.accountId) { accountChoices }
                } header: {
                    Text("What it is")
                } footer: {
                    Text("Any label you like. It names and groups the loan. Linking an account makes its balance the loan's balance.")
                }
                segmented("How it's repaid", note: repaymentNote) { repaymentPicker }
                Section {
                    amount("Amount borrowed", $form.principal)
                    if form.balloon { amount("End payment", $form.endPayment) }
                    DatePicker("Start date", selection: $form.start, displayedComponents: .date)
                    Picker("How often", selection: $form.frequency) { frequencyChoices }
                } footer: {
                    Text("The first payment is one period after the start date.")
                }
                if form.setOnWeb {
                    Section { amount("Extra each payment", $form.extra) } footer: { Text(Self.webNote) }
                } else {
                    segmented("Set the payments by", note: nil) { setByPicker }
                    Section {
                        if form.setBy == .length {
                            HStack(spacing: 10) {
                                Text("Length")
                                TextField("Length", text: $form.length, prompt: Text("0")).numberPad().multilineTextAlignment(.center)
                                    .frame(width: 52).padding(.vertical, 5)
                                    .background(Theme.fill.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                Spacer(minLength: 0)
                                unitPicker.pickerStyle(.segmented).fixedSize()
                            }
                        } else {
                            amount("Payment", $form.payment)
                        }
                        amount("Extra each payment", $form.extra)
                    } footer: {
                        Text(paymentsNote)
                    }
                }
                Section {
                    LabeledContent("Annual rate") {
                        HStack(spacing: 2) {
                            TextField("Annual rate", text: $form.rate, prompt: Text("0")).numberPad().multilineTextAlignment(.trailing)
                            Text("%").foregroundStyle(Theme.secondary)
                        }
                    }
                    Picker("Interest category", selection: $form.interestCategoryId) { categoryChoices }
                } header: {
                    Text("Interest")
                } footer: {
                    Text(Self.rateNote)
                }
                Section("Note") { TextField("Optional", text: $form.note, axis: .vertical) }
                if let error { Text(error).foregroundStyle(Theme.negative) }
            }
            .formStyle(.grouped)
            .keyboardDoneButton()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let summary = form.summary {
                    LoanSummaryCard(summary: summary, frequency: form.frequency, currency: currency)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .background(Theme.page.opacity(0.94))
                        .overlay(alignment: .top) { Divider() }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveTitle) { Task { await save() } }.disabled(!canSave)
                }
            }
        }
    }

    /// A label in a fixed column with its field beside it, as the design lines up Name and Label.
    private func field(_ label: String, @ViewBuilder _ field: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 74, alignment: .leading)
            field()
        }
    }

    private func amount(_ label: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) { TextField(label, text: text, prompt: Text("0")).numberPad().multilineTextAlignment(.trailing) }
    }

    /// A full-width segmented control under a section header, with its note under it.
    private func segmented(_ header: String, note: String?, @ViewBuilder _ picker: () -> some View) -> some View {
        Section {
            picker().pickerStyle(.segmented).labelsHidden()
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        } header: {
            Text(header)
        } footer: {
            if let note { Text(note) }
        }
    }
    #endif

    // MARK: Mac

    #if os(macOS)
    private var content: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline).padding(.top, 18).padding(.bottom, 10)
            FitOrScroll {
                Form {
                    TextField("Name", text: $form.name, prompt: Text("e.g. Honda Civic")).frame(maxWidth: 300)
                    LabeledContent("Label") {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Label", text: $form.label, prompt: Text("Loan")).labelsHidden().frame(width: 200)
                            suggestions
                            MacNote("Any name you like. It only labels and groups the loan.")
                        }
                    }
                    // A picker with its label hidden still keeps room for it, so the note goes on a row of its own.
                    Picker("Linked account", selection: $form.accountId) { accountChoices }.frame(width: 360)
                    LabeledContent("") { MacNote("Its balance becomes the loan's balance.") }
                    Divider()
                    LabeledContent("Repayment") {
                        VStack(alignment: .leading, spacing: 4) {
                            repaymentPicker.pickerStyle(.segmented).labelsHidden().fixedSize()
                            MacNote(form.balloon ? "A lump sum at the end, like a lease or a balloon mortgage." : repaymentNote)
                        }
                    }
                    macAmount("Amount borrowed", $form.principal)
                    if form.balloon {
                        LabeledContent("End payment") {
                            VStack(alignment: .leading, spacing: 4) {
                                macAmountField("End payment", $form.endPayment)
                                MacNote("The buyout or residual, paid with the last payment.")
                            }
                        }
                    }
                    LabeledContent("Start date") {
                        HStack(spacing: 10) {
                            DatePicker("Start date", selection: $form.start, displayedComponents: .date).labelsHidden()
                            let first = LoanForm.paymentDate(form.start, 1, frequency: form.frequency)
                            Text("First payment \(first.formatted(date: .abbreviated, time: .omitted))")
                                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                    }
                    Picker("How often", selection: $form.frequency) { frequencyChoices }.frame(width: 260)
                    if form.setOnWeb {
                        LabeledContent("Payments") { MacNote(Self.webNote) }
                    } else {
                        LabeledContent("Set payments by") {
                            VStack(alignment: .leading, spacing: 4) {
                                setByPicker.pickerStyle(.segmented).labelsHidden().fixedSize()
                                MacNote(paymentsNote)
                            }
                        }
                        if form.setBy == .length {
                            LabeledContent("Length") {
                                HStack(spacing: 6) {
                                    TextField("Length", text: $form.length).labelsHidden().frame(width: 70)
                                    unitPicker.labelsHidden().fixedSize()
                                }
                            }
                        } else {
                            macAmount("Payment", $form.payment)
                        }
                    }
                    macAmount("Extra each payment", $form.extra)
                    Divider()
                    LabeledContent("Annual rate") {
                        HStack(spacing: 4) {
                            TextField("Annual rate", text: $form.rate).labelsHidden().frame(width: 70)
                            Text("%").foregroundStyle(Theme.secondary)
                        }
                    }
                    Picker("Interest category", selection: $form.interestCategoryId) { categoryChoices }.frame(width: 360)
                    LabeledContent("") { MacNote("Used when you book interest entries.") }
                    TextField("Note", text: $form.note, prompt: Text("Optional")).frame(maxWidth: 300)
                    if let summary = form.summary {
                        LabeledContent("") { LoanSummaryCard(summary: summary, frequency: form.frequency, currency: currency) }
                    }
                }
                .formStyle(.columns)
                .padding(.horizontal, 20).padding(.bottom, 14)
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.negative).padding(.bottom, 8) }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saveTitle) { Task { await save() } }.keyboardShortcut(.defaultAction).disabled(!canSave)
            }
            .padding(16)
        }
        .frame(width: 600)
    }

    private func macAmountField(_ label: String, _ text: Binding<String>) -> some View {
        TextField(label, text: text, prompt: Text("0")).labelsHidden().frame(width: 160)
    }

    private func macAmount(_ label: String, _ text: Binding<String>) -> some View {
        LabeledContent(label) { macAmountField(label, text) }
    }
    #endif
}

extension LoanEditor {
    // MARK: Shared controls

    /// The web's label suggestions. Picking one fills Label; the one matching it is filled in.
    private var suggestions: some View {
        FlowLayout(spacing: 6) {
            ForEach(LoanForm.suggestions, id: \.self) { suggestion in
                let selected = form.label.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(suggestion) == .orderedSame
                Button { form.label = suggestion } label: {
                    Text(suggestion).font(.footnote.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.card : Theme.text)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(selected ? Theme.text : Theme.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? .clear : Theme.fill, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var accountChoices: some View {
        Text(Self.isMac ? "None, track it here" : "None").tag(Int?.none)
        ForEach(liabilities) { Text($0.displayName).tag(Int?.some($0.id)) }
    }

    @ViewBuilder private var categoryChoices: some View {
        Text("None").tag(Int?.none)
        ForEach(expenseCategories) { Text($0.displayName).tag(Int?.some($0.id)) }
    }

    @ViewBuilder private var frequencyChoices: some View {
        ForEach(LoanForm.frequencies, id: \.0) { Text($0.1).tag($0.0) }
    }

    private var repaymentPicker: some View {
        Picker("How it's repaid", selection: $form.balloon) {
            Text("Standard").tag(false)
            Text("Balloon").tag(true)
        }
    }

    private var setByPicker: some View {
        Picker("Set the payments by", selection: $form.setBy) {
            Text(Self.isMac ? "Length" : "How long").tag(LoanForm.SetBy.length)
            Text("Payment amount").tag(LoanForm.SetBy.amount)
        }
    }

    private var unitPicker: some View {
        Picker("Unit", selection: $form.unit) { ForEach(LoanForm.Unit.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            if let loan {
                switch form.update(id: loan.id, from: original) {
                case .failure(let failure): error = failure.message; return
                case .success(let update): try await session.api.updateLoan(update)
                }
            } else {
                switch form.input(currency: currency) {
                case .failure(let failure): error = failure.message; return
                case .success(let input): try await session.api.createLoan(input)
                }
            }
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The form's live summary: "60 monthly payments of $624.62", the first payment or the end payment with the payoff
/// month, and the total interest. A refusal shows its message instead.
struct LoanSummaryCard: View {
    let summary: Result<LoanForm.Summary, LoanFormError>
    let frequency: String
    let currency: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: "calendar", size: 34)
            VStack(alignment: .leading, spacing: 2) {
                switch summary {
                case .success(let value):
                    let lines = Self.lines(value, frequency: frequency, currency: currency)
                    Text(lines[0]).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    ForEach(lines.dropFirst(), id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.secondary) }
                case .failure(let failure):
                    Text(failure.message).font(.footnote).foregroundStyle(Theme.negative)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardBorder))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("loanSummary")
    }

    /// The summary's three lines: "60 monthly payments of $624.62", then "First Feb 15, 2026 · paid off Jan 2031" (or
    /// "Then $22,000 at the end · paid off May 2029" for a balloon loan), then "$5,477.14 interest in total".
    static func lines(_ summary: LoanForm.Summary, frequency: String, currency: String) -> [String] {
        let word = LoanForm.frequencies.first { $0.0 == frequency }?.2 ?? "monthly"
        let count = "\(summary.payments) \(word) \(summary.payments == 1 ? "payment" : "payments")"
        let start = summary.endPayment > 0
            ? "Then \(summary.endPayment.wholeMoney(currency)) at the end"
            : "First \(summary.first.formatted(.dateTime.month(.abbreviated).day().year()))"
        return ["\(count) of \(summary.payment.money(currency))", "\(start) \u{00B7} paid off \(summary.payoff.monthYear)",
                "\(summary.totalInterest.money(currency)) interest in total"]
    }
}

#if os(iOS)
extension View {
    /// Done above the keyboard, and a scroll that hides it: the number pad has no return key, and on a short screen
    /// (iPhone Duo closed or on its side) the keyboard covers the next field.
    func keyboardDoneButton() -> some View {
        scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
    }
}
#endif

#if os(macOS)
/// A sheet's form at its own height, or scrolling when the window is too short for it.
struct FitOrScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }
}
#endif

extension View {
    /// Runs `open` once, when `ready` turns true, if the debug launch route is `route`: a screenshot route that opens an
    /// editor or a question over a page once the page has loaded. Does nothing in release builds.
    func debugOpen(_ route: String, when ready: Bool, _ open: @escaping () -> Void) -> some View {
        #if DEBUG
        modifier(DebugOpen(route: route, ready: ready, open: open))
        #else
        self
        #endif
    }
}

#if DEBUG
private struct DebugOpen: ViewModifier {
    let route: String
    let ready: Bool
    let open: () -> Void
    @State private var opened = false

    func body(content: Content) -> some View {
        content.onChange(of: ready, initial: true) {
            guard ready, !opened, DebugRoute.current?.name == route else { return }
            opened = true
            open()
        }
    }
}
#endif

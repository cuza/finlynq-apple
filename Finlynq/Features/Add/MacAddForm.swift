#if os(macOS)
import SwiftUI

/// The Mac Add sheet (MacAdd.dc.html, MacAddInvest.dc.html): a 520pt form with its labels on the left, the kind on
/// top, and Cancel (Escape) and the default button (Return) together at the bottom right. Amounts carry their
/// account's currency, with the display-currency figure under them when the two differ. Category is a popup plus a
/// row of recent categories.
struct MacAddForm: View {
    @Environment(Session.self) private var session
    @Bindable var model: AddModel
    /// The recent categories for this kind, most used first.
    let recent: [Category]
    let error: String?
    let save: () -> Void
    let cancel: () -> Void
    @State private var rates: ActivityModel.Rates = [:]
    /// The payee menu is open with a row highlighted: Return picks that row, so the default button gives up Return.
    @State private var payeeMenuOpen = false

    private var accounts: [Account] { session.accounts.filter { !$0.archived } }
    private var account: Account? { session.accounts.first { $0.id == model.accountId } }
    private var categories: [Category] { session.categories.filter { $0.type == model.kind.categoryType } }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Type", selection: $model.kind) {
                ForEach(AddModel.Kind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Type").fixedSize()
            .padding(.top, 18).padding(.bottom, 18)
            .accessibilityIdentifier("addKind")
            Group {
                if model.kind == .invest {
                    MacInvestFields(model: model, rates: rates)
                } else {
                    transactionFields
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 18)
            if let error {
                Text(error).foregroundStyle(Theme.negative).padding(.horizontal, 24).padding(.bottom, 10)
                    .accessibilityIdentifier("addError")
            }
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction).tint(.primary)
                Button(buttonTitle, action: save)
                    .keyboardShortcut(payeeMenuOpen ? nil : .defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canSave || model.isSaving)
                    .accessibilityIdentifier("addSave")
            }
            .controlSize(.large)
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        .font(.system(size: 13))
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .task { rates = (try? await session.api.fxRates(target: session.currency)) ?? [:] }
    }

    private var buttonTitle: String {
        model.kind == .invest ? "Record \(model.operation.title)" : "Add \(model.kind.title)"
    }

    // MARK: Expense, income and transfer

    private var transactionFields: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                MacAddParts.label("Amount")
                VStack(alignment: .leading, spacing: 4) {
                    MacAddParts.moneyField($model.amountText, currency: account?.currency ?? session.currency, large: true)
                        .accessibilityIdentifier("addAmount")
                    if let note = conversionNote { Text(note).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                }
            }
            if model.kind == .transfer {
                GridRow {
                    MacAddParts.label("From")
                    MacAddParts.accountPicker("From", selection: $model.accountId, options: accounts)
                }
                GridRow {
                    MacAddParts.label("To")
                    MacAddParts.accountPicker("To", selection: $model.toAccountId, options: accounts)
                }
            } else {
                GridRow {
                    MacAddParts.label("Payee")
                    PayeeField(text: $model.payee, options: $model.payeeOptions, prompt: model.kind.payeePrompt,
                               menuOpen: $payeeMenuOpen) {
                        model.pickPayee($0, categories: session.categories)
                    }
                    .textFieldStyle(.roundedBorder).frame(width: 300)
                }
                // The suggestion menu hangs over the rows below.
                .zIndex(1)
                GridRow {
                    MacAddParts.label("Category")
                    Picker("Category", selection: $model.categoryId) {
                        Text("Choose a category").tag(Int?.none)
                        ForEach(categories) { Text($0.displayName).tag(Int?.some($0.id)) }
                    }
                    .modifier(MacAddParts.Popup())
                }
                if !recent.isEmpty {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        recentRow.fixedSize()
                    }
                }
                GridRow {
                    MacAddParts.label("Account")
                    MacAddParts.accountPicker("Account", selection: $model.accountId, options: accounts)
                }
            }
            GridRow {
                MacAddParts.label("Date")
                MacAddParts.datePicker($model.date)
            }
            GridRow {
                MacAddParts.label("Note")
                TextField("Note", text: $model.note, prompt: Text("Optional")).textFieldStyle(.roundedBorder).frame(width: 300)
            }
        }
    }

    /// "Recent  Groceries  Dining  Fuel": a click picks the category.
    private var recentRow: some View {
        HStack(spacing: 6) {
            Text("Recent").font(.system(size: 12)).foregroundStyle(Theme.secondary)
            // As many as fit beside the labels in 520pt.
            ForEach(recent.prefix(4)) { category in
                let selected = model.categoryId == category.id
                Button { model.categoryId = category.id } label: {
                    Text(category.displayName).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .foregroundStyle(selected ? Theme.accent : Theme.text)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(selected ? Theme.accentTint : Theme.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? Theme.accent.opacity(0.4) : Theme.hairline))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// "≈ ₹10,657 in INR. Visa Rewards is a US$ account." when the account's currency isn't the display currency.
    private var conversionNote: String? {
        guard let account, let amount = model.amount,
              let converted = MacAddParts.converted(amount, from: account.currency, to: session.currency, rates: rates) else { return nil }
        return "\(converted). \(account.displayName) is a \(MacAddParts.symbol(account.currency)) account."
    }
}

/// Rows and controls the Mac Add form and its Invest fields share.
enum MacAddParts {
    static func label(_ text: String) -> some View {
        Text(text).foregroundStyle(Theme.text).fixedSize().gridColumnAlignment(.trailing)
    }

    /// "US$" for USD where the locale writes it so: the money format without its digits.
    static func symbol(_ code: String) -> String {
        0.0.money(code, cents: false).filter { !$0.isNumber && !$0.isPunctuation }.trimmingCharacters(in: .whitespaces)
    }

    /// "≈ ₹10,657 in INR", or nil when the currencies match or there is no rate.
    static func converted(_ amount: Double, from code: String, to display: String, rates: ActivityModel.Rates) -> String? {
        guard code != display, let rate = rates[code] else { return nil }
        return "\u{2248} \((amount * rate).money(display, cents: false)) in \(display)"
    }

    /// An amount field with its currency in front: large for the main amount, regular for prices and fees.
    static func moneyField(_ text: Binding<String>, currency: String, prompt: String = "0.00", large: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(symbol(currency)).foregroundStyle(Theme.secondary)
            TextField("Amount", text: text, prompt: Text(prompt)).textFieldStyle(.plain).monospacedDigit()
        }
        .font(.system(size: large ? 20 : 13, weight: large ? .semibold : .regular))
        .padding(.horizontal, 8)
        .frame(width: large ? 200 : 160, height: large ? 34 : 24)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline))
    }

    /// The chosen account's logo and a popup of "Visa Rewards · US$".
    static func accountPicker(_ title: String, selection: Binding<Int?>, options: [Account]) -> some View {
        HStack(spacing: 6) {
            if let account = options.first(where: { $0.id == selection.wrappedValue }) { AccountLogo(account, size: 16) }
            Picker(title, selection: selection) {
                Text("Choose an account").tag(Int?.none)
                ForEach(options) { Text("\($0.displayName) \u{00B7} \(symbol($0.currency))").tag(Int?.some($0.id)) }
            }
            .modifier(Popup())
        }
    }

    /// A popup sized to its value, in the text color rather than the app's accent, as the form's other controls.
    struct Popup: ViewModifier {
        func body(content: Content) -> some View { content.labelsHidden().fixedSize().tint(.primary) }
    }

    /// "Nov 4, 2026" with a calendar icon, as MacAdd.dc.html and the Activity inspector show it; a click opens the
    /// calendar. The system date field would follow the region's numeric format ("2026-11-04").
    static func datePicker(_ date: Binding<Date>) -> some View {
        AddDateButton(date: date) {
            HStack(spacing: 6) {
                Text(date.wrappedValue.formatted(.dateTime.month(.abbreviated).day().year())).foregroundStyle(Theme.text)
                Image(systemName: "calendar").foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 8).frame(height: 24)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline))
            .fixedSize()
        }
    }
}
#endif

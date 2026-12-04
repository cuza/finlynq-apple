import SwiftUI

/// The Add sheet (Add.dc.html, Invest.dc.html, iPadAdd.dc.html). iPhone shows its own number pad and puts payee and
/// note behind a chip, iPad and Mac show an amount field and inline payee and note rows.
struct AddSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var model: AddModel
    @State private var quick: [Category] = []
    @State private var error: String?

    init(kind: AddModel.Kind = .expense, invest: AddModel.InvestPrefill? = nil) {
        _model = State(initialValue: AddModel(kind: kind, invest: invest))
    }

    /// The sheet's width, nil until measured. An iPad form sheet reports a compact size class too, so the keypad
    /// goes by width, and until then by the window's size class.
    @State private var width: CGFloat?
    @State private var height: CGFloat?
    /// The amount grows with Dynamic Type up to 1.6 times, so at accessibility sizes it still fits a phone.
    @ScaledMetric(relativeTo: .title) private var titleScale: CGFloat = 1
    private var amountScale: CGFloat { min(titleScale, 1.6) }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.shellSizeClass) private var sizeClass

    /// The number pad, in a phone-width sheet (iPhone, iPhone Duo closed). Wider sheets and the Mac get an amount field.
    private var usesPad: Bool {
        #if os(iOS)
        Self.usesPad(width: width, sizeClass: sizeClass)
        #else
        false
        #endif
    }

    /// The text size is held at the default, so larger text never swaps an iPad's amount field for the pad.
    static func usesPad(width: CGFloat?, sizeClass: UserInterfaceSizeClass?) -> Bool {
        LayoutWidth(measured: width, typeSize: .large, sizeClass: sizeClass) == .compact
    }

    private var categories: [Category] {
        session.categories.filter { $0.type == model.kind.categoryType }
    }

    private var accounts: [Account] { session.accounts.filter { !$0.archived } }
    private var account: Account? { session.accounts.first { $0.id == model.accountId } }

    var body: some View {
        sheet
            .task { await prepare() }
            // The debug route can open the sheet before the accounts arrive.
            .onChange(of: session.accounts) { _, _ in applyDefaultAccount() }
            .onChange(of: model.kind) { _, _ in
                error = nil
                model.kindChanged(accounts: session.accounts)
                Task { await loadQuick() }
            }
    }

    /// MacAdd.dc.html on the Mac; the iPhone and iPad layout elsewhere.
    @ViewBuilder private var sheet: some View {
        #if os(macOS)
        MacAddForm(model: model, recent: displayedCategories, error: error, save: { Task { await save() } }, cancel: { dismiss() })
        #else
        NavigationStack {
            // The bar sits below the scroll view, not over it, so the last row can always scroll into view.
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: usesPad ? 12 : 14) {
                        Picker("Type", selection: $model.kind) {
                            ForEach(AddModel.Kind.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityLabel("Type")
                        .accessibilityIdentifier("addKind")
                        if model.kind == .invest {
                            InvestForm(model: model, usesPad: usesPad)
                        } else {
                            amountField
                            if model.kind == .transfer { transferAccounts } else { categoryGrid }
                            if !chipsOverPad { chips }
                            if !usesPad { PayeeNoteRows(model: model) }
                        }
                    }
                    .padding(.horizontal, usesPad ? 20 : 24)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                bottomBar
            }
            .background(Theme.card)
            .navigationTitle(model.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            .horizontalBar()
        }
        .presentationBackground(Theme.card)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { width = $0.width; height = $0.height }
        // The iPad form sheet is too short for the invest form, which then scrolls its Payee under the button. A full
        // page sheet left 550pt empty under the expense form in portrait, so the page is capped near the invest
        // form's height (iPadPAdd, iPadAdd).
        .presentationSizing(CappedPageSizing(width: 600, height: 780, portraitOnly: false))
        #endif
    }

    // MARK: Pieces

    @ViewBuilder private var amountField: some View {
        if usesPad {
            HStack(alignment: .top, spacing: 2) {
                Text(currencySymbol).font(.system(size: 30 * amountScale, weight: .semibold)).foregroundStyle(Theme.secondary)
                    .padding(.top, 8)
                Text(model.amountText.isEmpty ? "0" : model.amountText)
                    .font(.system(size: 58 * amountScale, weight: .bold)).tracking(-1.7).monospacedDigit()
                    .foregroundStyle(model.amountText.isEmpty ? Theme.secondary : Theme.text)
                    .accessibilityIdentifier("addAmount")
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .padding(.top, 6).padding(.bottom, 2)
        } else {
            HStack(spacing: 4) {
                Text(currencySymbol).font(.system(size: 30 * amountScale, weight: .semibold)).foregroundStyle(Theme.secondary)
                TextField("0.00", text: $model.amountText)
                    .font(.system(size: 56 * amountScale, weight: .bold)).tracking(-1.7).monospacedDigit()
                    .textFieldStyle(.plain)
                    .fixedSize()
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .accessibilityLabel("Amount")
                    .accessibilityIdentifier("addAmount")
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(Theme.page, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2))
        }
    }

    private var currencySymbol: String {
        let code = account?.currency ?? session.currency
        // The same form as every other amount ("US$" where the locale writes it so), without the digits.
        return 0.0.money(code, cents: false).filter { !$0.isNumber && !$0.isPunctuation }.trimmingCharacters(in: .whitespaces)
    }

    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !usesPad {
                Text("Category").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            // Two columns at accessibility sizes, so the category names fit.
            let columns = typeSize.isAccessibilitySize ? 2 : 4
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(displayedCategories) { category in
                    let icon = Icons.category(category)
                    let selected = model.categoryId == category.id
                    Button { model.categoryId = category.id } label: {
                        CategoryTile(symbol: icon.0, tint: selected ? Theme.accent : icon.1, title: category.displayName,
                                     selected: selected, height: usesPad ? 66 : 64)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(category.displayName)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Menu {
                    Picker("Category", selection: $model.categoryId) {
                        ForEach(categories) { Text($0.displayName).tag(Optional($0.id)) }
                    }
                } label: {
                    CategoryTile(symbol: "magnifyingglass", tint: Theme.inactive, title: "All", selected: false,
                                 dashed: true, height: usesPad ? 66 : 64)
                }
                .plainMenu()
                .accessibilityLabel("All categories")
            }
            // AddPayeeFilled.dc.html: the category a picked payee brought.
            if let payee = model.categoryFilledBy, let name = categories.first(where: { $0.id == model.categoryId })?.displayName {
                Label("\(name), as last time at \(payee)", systemImage: "checkmark")
                    .font(.footnote).foregroundStyle(Theme.secondary).labelStyle(.titleAndIcon)
            }
        }
    }

    /// The quick categories, with a category picked from "All" shown in place of the last one.
    private var displayedCategories: [Category] { model.displayedCategories(quick: quick, all: session.categories) }

    private var transferAccounts: some View {
        AddGroup {
            AddAccountRow(title: "From", selection: $model.accountId, options: accounts)
            Divider()
            AddAccountRow(title: "To", selection: $model.toAccountId, options: accounts)
        }
    }

    /// Account (not for transfers, which pick both above), date and, on iPhone, the payee and note chip.
    private var chips: some View {
        FlowLayout(spacing: 8) {
            if model.kind != .transfer {
                Menu {
                    Picker("Account", selection: $model.accountId) {
                        ForEach(accounts) { Text($0.displayName).tag(Optional($0.id)) }
                    }
                } label: {
                    AddChip(symbol: account == nil ? "creditcard" : nil, text: account?.displayName ?? "Account", large: !usesPad,
                            logo: account.map { AccountLogo($0, size: 20) })
                }
                .plainMenu()
                .accessibilityLabel("Account: \(account?.displayName ?? "none")")
                .accessibilityIdentifier("addAccount")
            }
            AddDateButton(date: $model.date) {
                AddChip(symbol: usesPad ? nil : "calendar", text: dayLabel(model.date, long: !usesPad), large: !usesPad)
            }
            .accessibilityIdentifier("addDate")
            if usesPad { PayeeNoteChip(model: model) }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: shortSheet ? 8 : 12) {
            if usesPad && model.kind != .invest {
                if chipsOverPad { chips.frame(maxWidth: .infinity, alignment: .leading) }
                // The keys grow with text up to the first accessibility size, so the pad leaves room for the form.
                AmountPad(keyHeight: shortSheet ? 40 : 46, onPress: model.press).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            // Next to the button, so a failed save is always on screen.
            if let error {
                Text(error).font(.footnote).foregroundStyle(Theme.negative).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).accessibilityIdentifier("addError")
            }
            let enabled = model.canSave && !model.isSaving
            Button { Task { await save() } } label: {
                Text(buttonTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            }
            .buttonStyle(PrimaryButtonStyle(height: 54, busy: model.isSaving))
            .disabled(!enabled)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("addSave")
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, usesPad ? 20 : 24)
        .padding(.top, 8)
        .padding(.bottom, usesPad ? 4 : 24)
        .frame(maxWidth: .infinity)
        .background(Theme.card)
    }

    /// A sheet under 720pt tall, such as on iPhone Duo's outer display, tightens the pad.
    private var shortSheet: Bool { (height ?? .infinity) < 720 }

    /// On a short sheet, account, date and payee sit over the pad, so they never scroll under it.
    private var chipsOverPad: Bool { usesPad && shortSheet }

    private var buttonTitle: String {
        if model.kind == .invest { return "Record \(model.operation.rawValue)" }
        let name = categories.first { $0.id == model.categoryId }?.displayName
        return model.buttonTitle(currency: account?.currency ?? session.currency, categoryName: name)
    }

    // MARK: Actions

    private func prepare() async {
        applyDefaultAccount()
        await loadQuick()
    }

    private func applyDefaultAccount() { model.applyDefaultAccount(session.accounts) }

    private func loadQuick() async {
        guard model.kind.categoryType != nil else { return }
        let today = Fixtures.today
        let since = Calendar.current.date(byAdding: .day, value: -90, to: today) ?? today
        let page = try? await session.api.transactions(.init(startDate: APIDate.string(since), limit: 300))
        quick = AddModel.quickCategories(recent: page?.data ?? [], all: session.categories, kind: model.kind, now: today)
    }

    /// Closes the sheet only after the server accepted the entry, then reloads the screens behind it.
    private func save() async {
        error = nil
        do {
            guard try await model.save(api: session.api) else { return }
            dismiss()
            await session.didSave()
        } catch {
            self.error = error.localizedDescription
            AccessibilityNotification.Announcement(error.localizedDescription).post()
        }
    }
}

/// "Today", "Yesterday" or "Nov 7". The long form adds the date to today and yesterday: "Today, Nov 9".
/// `today` is `Fixtures.today`, the fixture's today in fixture mode.
func dayLabel(_ date: Date, long: Bool, today: Date = Fixtures.today) -> String {
    let day = date.formatted(.dateTime.month(.abbreviated).day())
    let calendar = Calendar.current
    let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
    let relative = calendar.isDate(date, inSameDayAs: today) ? "Today"
        : calendar.isDate(date, inSameDayAs: yesterday) ? "Yesterday" : nil
    guard let relative else { return day }
    return long ? "\(relative), \(day)" : relative
}

// MARK: - Add sheet parts

/// A category button in the 4 by 2 grid.
private struct CategoryTile: View {
    let symbol: String
    let tint: Color
    let title: String
    let selected: Bool
    var dashed = false
    let height: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(tint).frame(minHeight: 20)
            Text(title).font(.caption.weight(selected ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(selected ? Theme.accent : dashed ? Theme.inactive : Theme.text)
                .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, minHeight: height)
        .background(selected ? Theme.accentTint : Theme.card, in: shape)
        .overlay {
            if selected {
                shape.strokeBorder(Theme.accent, lineWidth: 2)
            } else if dashed {
                shape.strokeBorder(Theme.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            } else {
                shape.strokeBorder(Theme.secondary.opacity(0.18))
            }
        }
        .contentShape(shape)
    }
}

/// A grey capsule: account, date and "+ Payee, note".
struct AddChip: View {
    var symbol: String?
    let text: String
    var secondary = false
    /// iPad and Mac use 14pt text.
    var large = false
    /// The account chip's logo, before the text.
    var logo: AccountLogo?

    var body: some View {
        HStack(spacing: 6) {
            if let logo { logo.padding(.leading, -4) }
            if let symbol { Image(systemName: symbol).font(.caption.weight(.semibold)) }
            Text(text).font((large ? Font.subheadline : .footnote).weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(secondary ? Theme.inactive : Theme.text)
        .padding(.horizontal, large ? 14 : 12)
        .frame(height: 36)
        .background(Theme.page, in: Capsule())
        .contentShape(Capsule())
    }
}

/// A bordered block of rows, as in Invest.dc.html.
struct AddGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 14)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.secondary.opacity(0.18)))
    }
}

/// An account menu row: logo, caption, account name and a chevron.
struct AddAccountRow: View {
    let title: String
    @Binding var selection: Int?
    let options: [Account]
    var trailing: String?

    private var account: Account? { options.first { $0.id == selection } }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options) { Text($0.displayName).tag(Optional($0.id)) }
            }
        } label: {
            HStack(spacing: 12) {
                if let account {
                    AccountLogo(account, size: 34)
                } else {
                    IconTile(symbol: "building.columns.fill", size: 34)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.caption).foregroundStyle(Theme.secondary)
                    Text(account?.displayName ?? "Choose").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                }
                Spacer(minLength: 8)
                if let trailing { Text(trailing).font(.footnote).foregroundStyle(Theme.secondary) }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .plainMenu()
        .accessibilityLabel("\(title): \(account?.displayName ?? "none")")
    }
}

/// Shows a graphical date picker in a popover when tapped.
struct AddDateButton<Label: View>: View {
    @Binding var date: Date
    /// The spoken name: "Date", or "From" and "To" for a range.
    var title = "Date"
    var range: ClosedRange<Date> = .distantPast ... .distantFuture
    @ViewBuilder let label: Label
    @State private var open = false

    var body: some View {
        Button { open = true } label: { label }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title): \(dayLabel(date, long: true))")
            .popover(isPresented: $open) {
                DatePicker(title, selection: $date, in: range, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .frame(width: 320)
                    .padding()
                    .presentationCompactAdaptation(.popover)
                    .onChange(of: date) { _, _ in open = false }
            }
    }
}

extension View {
    /// Keeps a sheet's bar horizontal on iPhone Duo's outer display. For a sheet whose bar holds only Cancel: a side
    /// bar there would take a column of width for one button.
    @ViewBuilder
    func horizontalBar() -> some View {
        if #available(iOS 27.1, macOS 27.1, *) {
            toolbarVerticalBehavior(.disabled)
        } else {
            self
        }
    }
}

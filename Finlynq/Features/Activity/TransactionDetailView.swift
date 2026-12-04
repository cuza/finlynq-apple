import SwiftUI

/// One transaction: amount, editable fields, split, rule shortcut and delete.
/// `.page` is the pushed iPhone screen (Transaction.dc.html), `.pane` the iPad detail column (iPadActivity.dc.html)
/// and `.inspector` the Mac inspector (MacActivity.dc.html).
struct TransactionDetailView: View {
    enum Layout { case page, pane, inspector }

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutWidth) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    let transaction: Transaction
    let layout: Layout
    /// True inside a host that lists the rows (iPad split, Mac inspector), which closes it itself. Anywhere else
    /// the screen was pushed, and Delete pops it.
    let embedded: Bool
    /// Called after a save, split change or delete so the list can reload.
    let onChange: () -> Void

    @State private var editor: TransactionEditor
    /// Scrolled to put the Tags row at the top while it is edited, so its suggestions clear the keyboard.
    @State private var scroll = ScrollPosition()
    @State private var confirmDelete = false

    #if os(macOS)
    static let defaultLayout = Layout.inspector
    #else
    static let defaultLayout = Layout.page
    #endif

    init(
        transaction: Transaction, layout: Layout = Self.defaultLayout, embedded: Bool, onChange: @escaping () -> Void
    ) {
        self.transaction = transaction
        self.layout = layout
        self.embedded = embedded
        self.onChange = onChange
        _editor = State(initialValue: TransactionEditor(transaction))
    }

    private var dirty: Bool { editor.dirty }
    private var saving: Bool { editor.saving }

    // MARK: Metrics

    private var compact: Bool { layout == .inspector }
    private var radius: CGFloat { compact ? 10 : 18 }
    private var rowHeight: CGFloat { layout == .page ? 48 : compact ? 30 : 46 }
    private var labelWidth: CGFloat { layout == .pane ? 84 : compact ? 72 : 78 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: compact ? 14 : 12) {
                header
                fieldsCard
                if transaction.isSimple {
                    SplitEditor(
                        drafts: $editor.drafts, total: transaction.amount, currency: transaction.currency,
                        seedCategoryId: transaction.categoryId, compact: compact, dirty: editor.splitsDirty, saving: saving,
                        onSave: { Task { await saveSplits() } }, onClear: { Task { await clearSplits() } }
                    )
                }
                suggestions
                if !compact, let merchant = MerchantCategory.label(transaction.merchantCategoryCode) {
                    Text("Merchant category \(merchant)").font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
                }
                if let error = editor.error {
                    Text(error).font(DetailFont.small).foregroundStyle(Theme.negative).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !compact { footer }
            }
            .font(DetailFont.body)
            .padding(.horizontal, layout == .page ? 20 : compact ? 18 : 0)
            .padding(.leading, layout == .pane ? 24 : 0).padding(.trailing, layout == .pane ? 28 : 0)
            .padding(.top, compact ? 18 : 4).padding(.bottom, compact ? 16 : 28)
            .frame(maxWidth: embedded ? .infinity : 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($scroll)
        // MacActivity.dc.html pins Delete to the bottom of the inspector.
        .safeAreaInset(edge: .bottom) {
            if compact { footer.frame(maxWidth: embedded ? .infinity : 644).padding(.horizontal, 18).padding(.vertical, 12)
                    .frame(maxWidth: .infinity).background(surface) }
        }
        // In Activity's inspector the grey stops at the toolbar; a pushed page fills behind its bar.
        .background(surface, ignoresSafeAreaEdges: compact && embedded ? [] : .all)
        .modifier(PageChrome(title: layout == .page ? transaction.title : nil, dirty: dirty, saving: saving) {
            Task { await save() }
        })
        .confirmationDialog("Delete this transaction?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text("This cannot be undone.")
        }
        .task { await loadExtras() }
    }

    /// The inspector's grey (#FAFAFB) inside Activity; the page grey when pushed.
    private var surface: Color { compact && embedded ? Theme.toolbarBackground : Theme.page }

    private var footer: some View {
        DetailFooter(layout: layout, dirty: dirty, saving: saving, onSave: { Task { await save() } }, onDelete: { confirmDelete = true })
    }

    // MARK: Header

    private var subtitle: String { "\(editor.kind) · \(transaction.day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))" }

    private var amountText: Text { Text(MoneyText.format(transaction.amount, currency: transaction.currency)).bold() }

    @ViewBuilder
    private var header: some View {
        let icon = Icons.transaction(transaction)
        switch layout {
        case .page where width != .compact:
            stackedHeader(title: nil)
        case .page:
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    amountText.font(.system(size: 36, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text(subtitle).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 8)
                IconTile(symbol: icon.0, tint: icon.1, background: icon.1.opacity(0.15), size: 48)
            }
            .padding(18)
            .listCard(radius: Theme.cardRadius)
        case .pane:
            // Inline while the icon, the amount and about 140pt of the name fit; else the amount sits under the name
            // (iPhone Duo open), so a cramped header doesn't cut the name to a few letters.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    IconTile(symbol: icon.0, tint: icon.1, background: icon.1.opacity(0.15), size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(transaction.title).font(.title2.weight(.bold)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(subtitle).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                    }
                    .frame(minWidth: 100, idealWidth: 140, maxWidth: .infinity, alignment: .leading)
                    amountText.font(.system(size: 34, weight: .bold)).monospacedDigit().fixedSize()
                }
                .padding(18)
                .listCard(radius: Theme.cardRadius)
                stackedHeader(title: transaction.title)
            }
        case .inspector:
            // The name shares its line with the amount and wraps to a second line before it gets cut; the kind and
            // date get the full width under both.
            HStack(alignment: .top, spacing: 10) {
                IconTile(symbol: icon.0, tint: icon.1, background: icon.1.opacity(0.15), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(transaction.title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        amountText.font(.system(size: 20, weight: .bold)).monospacedDigit().lineLimit(1).fixedSize()
                    }
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
    }

    /// The portrait and Duo boards' header: icon and kind on one line, the amount below at full width.
    private func stackedHeader(title: String?) -> some View {
        let icon = Icons.transaction(transaction)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile(symbol: icon.0, tint: icon.1, background: icon.1.opacity(0.15), size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    if let title {
                        Text(title).font(.title3.weight(.bold)).foregroundStyle(Theme.text).lineLimit(2)
                    }
                    Text(subtitle).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
                }
            }
            amountText.font(.system(size: 40, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .listCard(radius: Theme.cardRadius)
    }

    // MARK: Fields

    private var fieldsCard: some View {
        VStack(spacing: 0) {
            PayeeField(
                text: $editor.payee, options: $editor.payeeOptions, label: Text("Payee").foregroundStyle(Theme.secondary),
                labelWidth: labelWidth, spacing: 10, rowHeight: rowHeight, nested: true,
                onPick: { editor.fillCategory($0, categories: session.categories) }
            )
            .textFieldStyle(.plain)
            .fontWeight(.medium)
            .zIndex(1)
            Divider()
            field("Category") {
                if transaction.isSimple {
                    Menu {
                        Picker("Category", selection: $editor.categoryId) {
                            Text("No category").tag(Int?.none)
                            ForEach(session.categories) { Text($0.displayName).tag(Int?.some($0.id)) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(categoryText)
                                .foregroundStyle(editor.categoryId == nil && editor.drafts.count < 2 ? Theme.warning : Theme.text)
                                .lineLimit(1)
                            editHint("chevron.up.chevron.down")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .plainMenu()
                } else {
                    Text(transaction.isTransfer ? "Transfer" : (transaction.categoryName ?? "None")).foregroundStyle(Theme.text)
                }
                if editor.drafts.count > 1 { Chip(text: "Split") }
            }
            Divider()
            field("Account") {
                if transaction.isSimple {
                    Menu {
                        Picker("Account", selection: $editor.accountId) {
                            ForEach(session.accounts.filter { !$0.archived || $0.id == editor.accountId }) {
                                Text($0.displayName).tag(Int?.some($0.id))
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(accountText).foregroundStyle(Theme.text).lineLimit(1)
                            editHint("chevron.up.chevron.down")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .plainMenu()
                } else {
                    Text(transaction.account).foregroundStyle(Theme.text)
                }
            }
            Divider()
            field("Date") {
                let text = Text(editor.date.formatted(.dateTime.month(.abbreviated).day().year())).foregroundStyle(Theme.text)
                if transaction.isSimple {
                    // The design shows the date as plain text; a tap opens the calendar in a popover.
                    AddDateButton(date: $editor.date) {
                        HStack(spacing: 4) { text; editHint("calendar") }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                } else {
                    text
                }
            }
            Divider()
            field("Note") { TextField("Add a note", text: $editor.note, axis: .vertical).textFieldStyle(.plain).lineLimit(compact ? 1 : 4) }
            Divider()
            TagsField(tags: $editor.tags, compact: compact, label: Text("Tags").foregroundStyle(Theme.secondary),
                      labelWidth: labelWidth, rowHeight: rowHeight) { withAnimation { scroll.scrollTo(id: "tags", anchor: .top) } }
                .id("tags")
                .zIndex(1)
            // MacActivityNew's inspector: the merchant category code, read only.
            if compact, let merchant = MerchantCategory.label(transaction.merchantCategoryCode) {
                Divider()
                field("Merchant") { Text(merchant).foregroundStyle(Theme.text) }
            }
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 2 : 0)
        .modifier(DetailCard(radius: radius, bordered: compact))
        // The Mac's suggestion menus hang below the card, over the split and rule cards.
        .zIndex(1)
    }

    /// The Mac shows a small symbol after a field that opens a menu or calendar, as a popup button does. iOS rows read as
    /// tappable without it.
    @ViewBuilder
    private func editHint(_ symbol: String) -> some View {
        #if os(macOS)
        Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary).accessibilityHidden(true)
        #endif
    }

    private var categoryText: String {
        if editor.drafts.count > 1 {
            return editor.drafts.compactMap { draft in session.categories.first { $0.id == draft.categoryId }?.displayName }
                .joined(separator: ", ")
        }
        return session.categories.first { $0.id == editor.categoryId }?.displayName ?? "Needs a category"
    }

    private var accountText: String { session.accounts.first { $0.id == editor.accountId }?.displayName ?? transaction.account }

    /// The label sits in a column beside the value; at accessibility sizes it goes above it, so words never split.
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            AdaptiveStack(spacing: 10) {
                Text(label).foregroundStyle(Theme.secondary)
                    .frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
                HStack(spacing: 8) { content() }.fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !compact {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondary.opacity(0.6)).accessibilityHidden(true)
            }
        }
        .frame(minHeight: rowHeight)
    }

    // MARK: Rule and similar

    @ViewBuilder
    private var suggestions: some View {
        let ruleRow = editor.rule(categories: session.categories).map { rule in
            RuleRow(name: rule.name, category: rule.category.displayName, compact: compact, created: editor.ruleCreated) {
                Task { await editor.createRule(name: rule.name, categoryId: rule.category.id, api: session.api) }
            }
        }
        let similarRow = editor.similar.map { SimilarRow(payee: editor.payee, stats: $0, currency: transaction.currency, compact: compact) }
        if compact {
            if let ruleRow { ruleRow.padding(.horizontal, 12).padding(.vertical, 10).modifier(DetailCard(radius: radius, bordered: true)) }
            if let similarRow { similarRow.padding(.horizontal, 2) }
        } else if ruleRow != nil || similarRow != nil {
            VStack(spacing: 0) {
                if let ruleRow { ruleRow.padding(.vertical, 12) }
                if ruleRow != nil && similarRow != nil { Divider() }
                if let similarRow { similarRow.padding(.vertical, 13) }
            }
            .padding(.horizontal, 16)
            .modifier(DetailCard(radius: radius, bordered: false))
        }
    }

}

// MARK: Actions

extension TransactionDetailView {
    private func loadExtras() async { await editor.loadExtras(api: session.api) }

    private func save() async {
        if await editor.save(api: session.api) { onChange() }
    }

    private func saveSplits() async {
        if await editor.saveSplits(api: session.api) { onChange() }
    }

    private func clearSplits() async {
        if await editor.clearSplits(api: session.api) { onChange() }
    }

    private func delete() async {
        guard await editor.delete(api: session.api) else { return }
        onChange()
        if !embedded { dismiss() }
    }
}

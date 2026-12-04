#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// Mac Activity (MacActivity.dc.html, MacActivityDays.dc.html, MacCalendar.dc.html, MacActivityNew.dc.html): the
/// review banner, a bar with the month and filters, the table (as a list, by day or the New list) or the month
/// calendar, and a footer with totals. Rows select natively: Command-click adds or removes a row,
/// Shift-click selects a range. One selected row shows in the window's inspector; several turn the inspector into the
/// bulk editor. The single row is also the store's `selected`, so a narrower window's list shows the same transaction.
struct ActivityTable: View {
    @Environment(Session.self) private var session
    @Environment(ReviewStatus.self) private var review
    @Bindable var store: ActivityStore
    /// Rows the delete dialog asks about.
    @State private var deleteTargets = Set<Int>()
    @State private var export: CSVFile?
    @State private var sortOrder = [KeyPathComparator(\Transaction.date, order: .reverse)]
    @State private var newSortOrder = [KeyPathComparator(\Transaction.arrival, order: .reverse)]
    /// The days folded in the By day view.
    @State private var folded: Set<Date> = []
    /// The transaction a double-click opens as a page, as the account and category spending tables do.
    @State private var opened: AppRoute?

    var body: some View {
        VStack(spacing: 0) {
            // MacCalendar has no review banner; the New list has its own.
            if store.mode == .new {
                if !store.visible.isEmpty { newBanner }
            } else if !review.isEmpty && !store.showsCalendar {
                reviewBanner
            }
            MacActivityBar(store: store, detail: barDetail)
            if store.showsCalendar {
                MacCalendar(store: store).loadsCalendarBudget(store)
            } else {
                content
                footer
            }
        }
        .macInspector { inspector }
        .onChange(of: store.visible.first?.id, initial: true) {
            // The New list holds other rows than the month, so a row picked there may be missing.
            let missing = store.mode == .new && !store.visible.contains { $0.id == store.selected }
            if store.selected == nil || missing { store.selected = $1 }
            if store.selection.isEmpty || missing, let selected = store.selected { store.selection = [selected] }
        }
        .confirmationDialog(
            deleteTargets.count == 1 ? "Delete this transaction?" : "Delete \(deleteTargets.count) transactions?",
            isPresented: Binding(get: { !deleteTargets.isEmpty }, set: { if !$0 { deleteTargets = [] } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                let ids = deleteTargets
                store.selection.subtract(ids)
                deleteTargets = []
                Task { await store.remove(ids: Array(ids), session: session) }
            }
        } message: {
            Text("This cannot be undone.")
        }
        .writeErrorAlert(store)
        .fileExporter(
            isPresented: Binding(get: { export != nil }, set: { if !$0 { export = nil } }),
            document: export, contentType: .commaSeparatedText, defaultFilename: exportName
        ) { _ in export = nil }
        .navigationDestination(item: $opened) { RouteDestination(route: $0) }
        .focusedSceneValue(\.exportCSV, store.visible.isEmpty ? nil : { export = CSVFile(text: ActivityModel.csv(store.visible)) })
    }

    private var exportName: String { ActivityModel.exportName(month: store.month) }

    /// The selected rows, in the table's order.
    private var picked: [Transaction] { store.visible.filter { store.selection.contains($0.id) } }

    @ViewBuilder
    private var inspector: some View {
        let rows = picked
        // The calendar selects one transaction at a time.
        if rows.count > 1 && !store.showsCalendar {
            ActivityBulkInspector(store: store, rows: rows) { deleteTargets = Set(rows.map(\.id)) }
        } else {
            ActivityInspector(store: store)
        }
    }

    private var reviewBanner: some View {
        let count = review.count
        let account = session.accounts.first { $0.id == review.accountId }?.displayName
        let from = account.map { "From the \($0) statement" } ?? "From your imports"
        let suggested = review.suggested > 0 ? " · \(review.suggested) have a suggested category" : ""
        return NavigationLink(value: AppRoute.review) {
            HStack(spacing: 10) {
                Text("\(count)").font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20).background(Theme.accent, in: Capsule())
                Text("\(count) imported transaction\(count == 1 ? "" : "s") to review").fontWeight(.semibold).foregroundStyle(Theme.text)
                Text(from + suggested).foregroundStyle(Theme.secondary).lineLimit(1)
                Spacer()
                Text("Review").fontWeight(.semibold).foregroundStyle(Theme.text)
                    .padding(.horizontal, 12).frame(height: 24)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline))
            }
            .padding(.horizontal, 16).frame(height: 40)
            .background(Theme.accentTint, ignoresSafeAreaEdges: [])
            .overlay(alignment: .bottom) { Theme.accent.opacity(0.15).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The bar's note on the right.
    private var barDetail: String {
        switch store.mode {
        case .calendar: MacCalendar.summary(store, session: session)
        case .days: "Click a day to fold it"
        case .new: "Newest arrival first \u{00B7} Backdated means dated over a week before it arrived"
        case .list: sortDescription
        }
    }

    @ViewBuilder
    private var content: some View {
        if let message = store.error {
            EmptyState(title: "Couldn't load", message: message, symbol: "exclamationmark.triangle").frame(maxHeight: .infinity)
        } else if store.loaded && store.visible.isEmpty && store.mode == .new && !store.hasFilters {
            EmptyState(
                title: "All caught up", message: "Transactions from a bank feed, an import or a rule show here until you review them.",
                symbol: "checkmark.circle"
            )
            .frame(maxHeight: .infinity)
        } else if store.loaded && store.visible.isEmpty {
            EmptyState(
                title: store.hasFilters ? "Nothing matches" : "No transactions this month",
                message: store.hasFilters ? "Try a different search or clear a filter." : "Transactions you add or import appear here.",
                symbol: "tray"
            )
            .frame(maxHeight: .infinity)
        } else {
            switch store.mode {
            case .days: VStack(spacing: 0) { daysNote; styled(daysTable) }
            case .new: styled(newTable)
            default: styled(table)
            }
        }
    }

    /// One row also becomes `selected`, which the inspector and the iPad layouts show.
    private var selection: Binding<Set<Int>> {
        Binding {
            store.selection
        } set: { ids in
            store.selection = ids
            if ids.count == 1 { store.selected = ids.first }
        }
    }

    private var table: some View {
        Table(store.visible.sorted(using: sortOrder), selection: selection, sortOrder: $sortOrder) {
            TableColumn("Date", value: \.date) { row in
                Text(ActivityStore.dayTitle(row.day, abbreviated: true)).foregroundStyle(.secondary)
            }
            .width(min: 64, ideal: 90)
            rowColumns
        }
    }

    /// The tables' shared look, right-click menu, double-click and Delete key.
    private func styled(_ table: some View) -> some View {
        table
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .environment(\.defaultMinListRowHeight, 32)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: Int.self) { ids in
                rowMenu(ids)
            } primaryAction: { ids in
                if ids.count == 1, let id = ids.first { opened = .transaction(id) }
            }
            .onDeleteCommand { deleteTargets = store.selection }
    }

    /// Right-click acts on the clicked rows: the whole selection when the click is inside it, else that row.
    @ViewBuilder
    private func rowMenu(_ ids: Set<Int>) -> some View {
        if !ids.isEmpty {
            if store.mode == .new {
                Button("Mark Reviewed") { Task { await store.markReviewed(ids: Array(ids), session: session) } }
                Divider()
            }
            Menu("Change Category") {
                ForEach(session.categories) { category in
                    Button(category.displayName) { apply(.init(categoryId: category.id), to: ids) }
                }
            }
            Menu("Change Account") {
                ForEach(session.accounts.filter { !$0.archived }) { account in
                    Button(account.displayName) { apply(.init(accountId: account.id), to: ids) }
                }
            }
            Divider()
            if ids.count == 1, let id = ids.first {
                Button("Open") { opened = .transaction(id) }
                if let account = store.visible.first(where: { $0.id == id })?.accountId {
                    Button("Show in Account") { opened = .account(account) }
                }
                Divider()
            }
            Button(ids.count == 1 ? "Delete Transaction\u{2026}" : "Delete \(ids.count) Transactions\u{2026}", role: .destructive) {
                deleteTargets = ids
            }
        }
    }

    private func apply(_ changes: TransactionChanges, to ids: Set<Int>) {
        Task { await store.change(ids: Array(ids), changes, session: session) }
    }

    /// "Sorted by date, newest first", for the bar.
    private var sortDescription: String {
        guard let first = sortOrder.first else { return "" }
        let forward = first.order == .forward
        let text: String = switch first.keyPath {
        case \Transaction.title: forward ? "payee, A to Z" : "payee, Z to A"
        case \Transaction.account: forward ? "account, A to Z" : "account, Z to A"
        case \Transaction.amount: forward ? "amount, largest spend first" : "amount, largest income first"
        default: forward ? "date, oldest first" : "date, newest first"
        }
        return "Sorted by " + text
    }

    private var footer: some View {
        let shown = store.visible.count
        let rows = picked
        return HStack(spacing: 16) {
            if store.mode == .new {
                let days = store.visible.compactMap(\.arrivalDay)
                let backdated = store.visible.filter(\.isBackdated).count
                Text("\(shown) new").fontWeight(.semibold).foregroundStyle(Theme.text)
                if let first = days.min(), let last = days.max() {
                    let format = Date.FormatStyle.dateTime.month(.abbreviated).day()
                    Text((first == last ? first.formatted(format) : "\(first.formatted(format)) to \(last.formatted(format))")
                        + (backdated > 0 ? " \u{00B7} \(backdated) backdated" : ""))
                        .foregroundStyle(Theme.secondary)
                }
            } else if rows.count > 1 {
                Text("\(rows.count) of \(shown) selected").fontWeight(.semibold).foregroundStyle(Theme.text)
                Text(ActivityBulkInspector.total(rows, rates: store.rates, currency: session.currency).native)
                    .monospacedDigit().foregroundStyle(Theme.secondary)
            } else {
                Text(shown == store.rows.count ? "\(shown) transactions" : "\(shown) of \(store.rows.count) transactions")
                    .foregroundStyle(Theme.secondary)
            }
            if store.mode != .new { ActivitySummary(store: store) }
            Spacer()
            Button("Export CSV") { export = CSVFile(text: ActivityModel.csv(store.visible)) }
                .buttonStyle(.plain).fontWeight(.medium).foregroundStyle(Theme.accent)
                .disabled(store.visible.isEmpty)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16).frame(height: 34)
        .background(Theme.toolbar)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: By day and New (MacActivityDays.dc.html, MacActivityNew.dc.html)

extension ActivityTable {
    /// MacActivityNew's banner: how many rows are new, and Mark All Reviewed.
    private var newBanner: some View {
        let count = store.visible.count
        return HStack(spacing: 10) {
            Text("\(count)").font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20).background(Theme.accent, in: Capsule())
            Text("\(count) new transaction\(count == 1 ? "" : "s")").fontWeight(.semibold).foregroundStyle(Theme.text)
            Text("Arrived by bank feed, import or rule since you last reviewed. Editing a row also marks it reviewed.")
                .foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer()
            Button("Mark All Reviewed", systemImage: "checkmark") { Task { await store.markAllReviewed(session: session) } }
                .help("Take every row shown off the New list")
        }
        .padding(.horizontal, 16).frame(height: 40)
        .background(Theme.accentTint, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Theme.accent.opacity(0.15).frame(height: 1) }
    }

    /// Payee, Category, Account and Amount, sortable, for the list and the New list.
    @TableColumnBuilder<Transaction, KeyPathComparator<Transaction>>
    private var rowColumns: some TableColumnContent<Transaction, KeyPathComparator<Transaction>> {
        TableColumn("Payee", value: \.title) { Self.payee($0) }
        TableColumn("Category") { row in CategoryPill(transaction: row) }
            .width(min: 120, ideal: 180)
        TableColumn("Account", value: \.account) { row in AccountCell(transaction: row) }
            .width(min: 100, ideal: 170)
        TableColumn("Amount", value: \.amount) { Self.amount($0) }
            .width(min: 90, ideal: 110)
            // Numeric alignment puts the header over the right-aligned figures too.
            .alignment(.numeric)
    }

    private static func payee(_ row: Transaction) -> some View { Text(row.title).fontWeight(.medium).lineLimit(1) }

    private static func amount(_ row: Transaction) -> some View {
        Text(MoneyText.format(row.amount, currency: row.currency)).fontWeight(.medium).monospacedDigit()
            .foregroundStyle(row.amount > 0 && !row.isTransfer ? AnyShapeStyle(Theme.positive) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// MacActivityNew: when each row arrived and its own date, newest arrival first, with Mark Reviewed on each row.
    private var newTable: some View {
        Table(store.visible.sorted(using: newSortOrder), selection: selection, sortOrder: $newSortOrder) {
            TableColumn("Arrived", value: \.arrival) { row in
                Text(row.arrivalDay.map { ActivityStore.dayTitle($0, abbreviated: true) } ?? "").foregroundStyle(.secondary)
            }
            .width(min: 56, ideal: 72)
            TableColumn("Date", value: \.date) { row in
                HStack(spacing: 6) {
                    Text(ActivityStore.dayTitle(row.day, abbreviated: true))
                    if row.isBackdated {
                        Text("Backdated").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.warning)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .width(min: 80, ideal: 140)
            rowColumns
            TableColumn("") { row in
                Button { Task { await store.markReviewed(ids: [row.id], session: session) } } label: {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                }
                .controlSize(.small)
                .help("Mark reviewed")
                .accessibilityLabel("Mark \(row.title) reviewed")
            }
            .width(28)
        }
    }

    /// MacActivityDays: a section per day, newest first, each heading with the day's count, money in, money out and
    /// net. Click a heading to fold the day.
    private var daysTable: some View {
        Table(of: Transaction.self, selection: selection) {
            TableColumn("Payee") { Self.payee($0) }
            TableColumn("Category") { row in CategoryPill(transaction: row) }.width(min: 120, ideal: 180)
            TableColumn("Account") { row in AccountCell(transaction: row) }.width(min: 100, ideal: 170)
            TableColumn("Amount") { Self.amount($0) }.width(min: 90, ideal: 110).alignment(.numeric)
        } rows: {
            ForEach(ActivityModel.groupByDay(store.visible), id: \.day) { group in
                Section(isExpanded: Binding { !folded.contains(group.day) } set: { open in
                    if open { folded.remove(group.day) } else { folded.insert(group.day) }
                }) {
                    ForEach(group.rows) { TableRow($0) }
                } header: {
                    dayHeading(group.day, rows: group.rows)
                }
            }
        }
    }

    private var daysNote: some View {
        Text("Grouped by day, newest first. Day totals count income and spending in \(session.currency). Transfers, trades and "
            + "uncategorized rows are counted but not added.")
            .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
            .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .overlay(alignment: .bottom) { Divider() }
    }

    /// "Wednesday, Nov 4 · 3 transactions · In +₹361,592.00 · Out −₹14,250.48 · Net +₹347,341.52". In and Out show when
    /// not zero, Net when both do.
    private func dayHeading(_ day: Date, rows: [Transaction]) -> some View {
        let total = store.dayTotal(day, rows: rows)
        let money = { (value: Double) in MoneyText.format(value, currency: session.currency, signed: true) }
        return HStack(spacing: 6) {
            Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).fontWeight(.semibold).foregroundStyle(Theme.text)
            Text("\u{00B7} \(total.count) transaction\(total.count == 1 ? "" : "s")").foregroundStyle(Theme.secondary)
            if total.income != 0 { Text("\u{00B7} In \(money(total.income))").foregroundStyle(Theme.positive) }
            if total.spending != 0 { Text("\u{00B7} Out \(money(-total.spending))").foregroundStyle(Theme.negative) }
            if total.income != 0 && total.spending != 0 {
                Text("\u{00B7} Net \(money(total.net))").fontWeight(.semibold).foregroundStyle(Theme.text)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

/// Outlined white button face for the Mac toolbar and bars: 26pt popups with a chevron, 28pt buttons with an icon.
struct MacPopupLabel: View {
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .medium)) }
            Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1)
            if symbol == nil {
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
        }
        .foregroundStyle(Theme.text)
        .padding(.leading, 10).padding(.trailing, symbol == nil ? 8 : 10)
        .frame(height: symbol == nil ? 26 : 28)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: symbol == nil ? 6 : 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: symbol == nil ? 6 : 7, style: .continuous).strokeBorder(Theme.hairline))
        .contentShape(Rectangle())
    }
}

extension Transaction {
    /// Whether a Mac page's toolbar search matches the row: payee, category, account, note, tags or amount.
    func matches(_ search: String) -> Bool {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        let fields = [title, categoryName, account, note, tags, abs(amount).formatted(.number.precision(.fractionLength(2)))]
        return fields.contains { $0?.localizedCaseInsensitiveContains(text) == true }
    }
}

/// A toolbar search field over a page's transactions or holdings: the system search field, so Escape clears it.
/// Command-F focuses it. `focusRequest`, when set, focuses it and is cleared: Command-F on a page without a search
/// opens Activity and sets it. SwiftUI's FocusState doesn't reach a text field in the toolbar, so the field is AppKit's
/// and takes the focus as its window's first responder.
struct MacSearchField: View {
    @Binding var text: String
    var prompt = "Search"
    var focusRequest: Binding<Bool>?
    /// Bumped to focus the field.
    @State private var focusToken = 0

    var body: some View {
        SearchFieldView(text: $text, prompt: prompt, focusToken: focusToken)
            .frame(width: 190)
            .background {
                Button("Find") { focusToken += 1 }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
            }
            .onChange(of: focusRequest?.wrappedValue ?? false, initial: true) { _, requested in
                guard requested else { return }
                focusRequest?.wrappedValue = false
                focusToken += 1
            }
    }
}

private struct SearchFieldView: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let focusToken: Int

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.focusToken != focusToken {
            context.coordinator.focusToken = focusToken
            // After this update, once the field is in its window.
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, focusToken: focusToken) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        var focusToken: Int

        init(text: Binding<String>, focusToken: Int) {
            self.text = text
            self.focusToken = focusToken
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { text.wrappedValue = field.stringValue }
        }
    }
}
#endif

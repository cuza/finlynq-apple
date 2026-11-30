#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// Mac Activity (MacActivity.dc.html, MacCalendar.dc.html): the review banner, a bar with the month and filters, the
/// table or the month calendar, and a footer with totals. Rows select natively: Command-click adds or removes a row,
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
    /// The transaction a double-click opens as a page, as the account and category spending tables do.
    @State private var opened: AppRoute?

    var body: some View {
        VStack(spacing: 0) {
            // MacCalendar has no review banner.
            if !review.isEmpty && !store.showsCalendar { reviewBanner }
            MacActivityBar(store: store, detail: store.showsCalendar ? MacCalendar.summary(store, session: session) : sortDescription)
            if store.showsCalendar {
                MacCalendar(store: store).loadsCalendarBudget(store)
            } else {
                content
                footer
            }
        }
        .macInspector { inspector }
        .onChange(of: store.visible.first?.id, initial: true) {
            if store.selected == nil { store.selected = $1 }
            if store.selection.isEmpty, let selected = store.selected { store.selection = [selected] }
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

    @ViewBuilder
    private var content: some View {
        if let message = store.error {
            EmptyState(title: "Couldn't load", message: message, symbol: "exclamationmark.triangle").frame(maxHeight: .infinity)
        } else if store.loaded && store.visible.isEmpty {
            EmptyState(
                title: store.hasFilters ? "Nothing matches" : "No transactions this month",
                message: store.hasFilters ? "Try a different search or clear a filter." : "Transactions you add or import appear here.",
                symbol: "tray"
            )
            .frame(maxHeight: .infinity)
        } else {
            table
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
            TableColumn("Payee", value: \.title) { row in Text(row.title).fontWeight(.medium).lineLimit(1) }
            TableColumn("Category") { row in CategoryPill(transaction: row) }
                .width(min: 120, ideal: 180)
            TableColumn("Account", value: \.account) { row in AccountCell(transaction: row) }
                .width(min: 100, ideal: 170)
            TableColumn("Amount", value: \.amount) { row in
                Text(MoneyText.format(row.amount, currency: row.currency)).fontWeight(.medium).monospacedDigit()
                    .foregroundStyle(row.amount > 0 && !row.isTransfer ? AnyShapeStyle(Theme.positive) : AnyShapeStyle(.primary))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 90, ideal: 110)
            // Numeric alignment puts the header over the right-aligned figures too.
            .alignment(.numeric)
        }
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
            if rows.count > 1 {
                Text("\(rows.count) of \(shown) selected").fontWeight(.semibold).foregroundStyle(Theme.text)
                Text(ActivityBulkInspector.total(rows, rates: store.rates, currency: session.currency).native)
                    .monospacedDigit().foregroundStyle(Theme.secondary)
            } else {
                Text(shown == store.rows.count ? "\(shown) transactions" : "\(shown) of \(store.rows.count) transactions")
                    .foregroundStyle(Theme.secondary)
            }
            ActivitySummary(store: store)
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

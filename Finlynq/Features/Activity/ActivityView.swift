import SwiftUI

/// The Activity screen (Activity.dc.html, iPadActivity.dc.html, MacActivity.dc.html). iPhone and iPad portrait
/// (iPadPActivity) show day groups that push the detail; iPad landscape and iPhone Duo's open display
/// (DuoInnerActivity, DuoBookActivity) show the list beside the detail; the Mac shows a table with an inspector.
/// The calendar button swaps the list for the month calendar (Calendar.dc.html) in place. All and New switch to the
/// rows that arrived since the last review (ActivityNew.dc.html); the Mac has By day too (MacActivityDays.dc.html).
struct ActivityView: View {
    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @State private var store: ActivityStore
    @State private var pendingDelete: Transaction?
    @Environment(\.presentEditor) private var present
    @Environment(ReviewStatus.self) private var review
    /// The shell's Activity page, which has New Transaction. A category's or payee's rows are pushed pages, which don't.
    private let isShellPage: Bool

    /// `store` is the shell's, for the Activity tab and sidebar page, so the search, filters and loaded rows survive a
    /// width class change. Other uses (Calendar, a category's "Show transactions") get their own. `categoryId` starts
    /// the list filtered to that category, on `month` when given. `search` starts it searched, for a payee's rows.
    /// `uncategorizedOnly` starts it with the Uncategorized filter on, for Home's uncategorized row.
    init(store: ActivityStore? = nil, showsCalendar: Bool = false, categoryId: Int? = nil, month: Date? = nil,
         search: String? = nil, uncategorizedOnly: Bool = false) {
        isShellPage = store != nil
        let store = store ?? ActivityStore()
        if showsCalendar { store.showsCalendar = true }
        if let search { store.search = search }
        if let categoryId { store.categoryId = categoryId }
        if let month { store.monthFilter = month }
        if uncategorizedOnly { store.uncategorizedOnly = true }
        _store = State(initialValue: store)
    }

    var body: some View {
        content
            .background(Theme.page)
            .navigationTitle("Activity")
            #if os(iOS)
            .rootPageTitle()
            #endif
            .navigationDestination(for: AppRoute.self) { RouteDestination(route: $0) }
            .navigationDestination(for: Transaction.self) { transaction in
                TransactionDetailView(transaction: transaction, embedded: false) { Task { await store.load(session) } }
                    .measuresLayoutWidth()
                    // Any way of opening it (tap, VoiceOver, keyboard) selects it, so a widening column (an iPhone
                    // Duo opening) shows the same transaction beside the list.
                    .onAppear { store.selected = transaction.id }
            }
            .task(id: "\(store.queryKey)|\(session.revision)") {
                if !store.search.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
                guard !Task.isCancelled else { return }
                await store.load(session)
            }
            .refreshable { await store.load(session) }
            // The Mac toolbar and iPad sidebar search fields share this store's search, so they filter this list.
            .toolbar { toolbar }
            .importsDroppedStatements()
            .confirmationDialog(
                "Delete this transaction?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let transaction = pendingDelete { Task { await store.remove(ids: [transaction.id], session: session) } }
                }
            } message: {
                Text("This cannot be undone.")
            }
            .writeErrorAlert(store)
    }

    @ViewBuilder
    private var content: some View {
        if macTable {
            #if os(macOS)
            // MacActivity and MacCalendar, with the inspector.
            ActivityTable(store: store)
            #endif
        } else if store.showsCalendar {
            CalendarContent(store: store).loadsCalendarBudget(store)
        } else {
            switch width {
            case .compact: phoneList
            case .medium:
                // Side by side when both fit (iPhone Duo open, 669pt), else the list pushes the detail (iPad portrait).
                ViewThatFits(in: .horizontal) {
                    split.wideEnough(640)
                    phoneList
                }
            case .wide: split
            }
        }
    }

    /// MacActivity's table, with the selected row in the window's inspector. The window sets `wideLayout` from its own
    /// width, since the inspector takes its column from this page. Narrower windows get the iPad layouts.
    private var macTable: Bool {
        #if os(macOS)
        store.wideLayout
        #else
        false
        #endif
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(macOS)
        // MacActivity.dc.html and MacCalendar.dc.html: List and Calendar, Import and the search. The month and filters
        // sit in a bar under the toolbar. `.automatic` keeps the items in the page's share of the toolbar, left of the
        // inspector. Narrower windows have the iPad and iPhone filter chips above the list.
        if macTable {
            ToolbarItem(placement: .automatic) {
                Picker("View", selection: $store.mode) {
                    Label("List", systemImage: "list.bullet").tag(ActivityStore.Mode.list)
                    Label("By day", systemImage: "list.bullet.rectangle").tag(ActivityStore.Mode.days)
                    Label("Calendar", systemImage: "calendar").tag(ActivityStore.Mode.calendar)
                    Label(store.newCount.map { $0 > 0 ? "New \($0)" : "New" } ?? "New", systemImage: "tray").tag(ActivityStore.Mode.new)
                }
                .pickerStyle(.segmented).labelStyle(.titleAndIcon).fixedSize()
                .help("Show the list, the days with their totals, the month calendar or the transactions that are new")
            }
        } else {
            ToolbarItem(placement: .automatic) {
                Toggle("Calendar", systemImage: "calendar", isOn: $store.showsCalendar)
                    .help(store.showsCalendar ? "Show the list" : "Show the calendar")
            }
        }
        ToolbarItem(placement: .automatic) {
            Button("Import", systemImage: "square.and.arrow.down") { present(.importStatement) }
                .macTitleAndIcon().help("Import a statement (Shift-Command-I)")
        }
        // The search field is the last item, after New Transaction (the Mac search rule).
        if isShellPage { ToolbarItem(placement: .automatic) { ShellAddButton() } }
        // Activity lists transactions, so it has a search field (Command-F); pages without one send Command-F here.
        ToolbarItem(placement: .automatic) {
            MacSearchField(text: $store.search, prompt: "Search transactions", focusRequest: $store.focusesSearch)
                .padding(.horizontal, 6)
        }
        .sharedBackgroundHidden()
        #else
        ToolbarItem(placement: .primaryAction) {
            Button("Import a statement", systemImage: "square.and.arrow.down") { present(.importStatement) }
        }
        ToolbarItem(placement: .primaryAction) { Toggle("Calendar", systemImage: "calendar", isOn: $store.showsCalendar) }
        #endif
    }

    // MARK: iPhone and iPad, and narrower Mac windows

    @ViewBuilder
    private var phoneList: some View {
        if store.mode == .new {
            newList(selectable: false)
        } else {
            ScrollView {
                list(selectable: false).padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 12)
            }
        }
    }

    /// List and detail share the width evenly, as the boards do (and around the fold of a half-open iPhone Duo).
    private var split: some View {
        HStack(spacing: 0) {
            Group {
                if store.mode == .new {
                    newList(selectable: true)
                } else {
                    ScrollView {
                        list(selectable: true).padding(.leading, width == .wide ? 28 : 16).padding(.trailing, 16).padding(.bottom, 28)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            Divider()
            Group {
                if let transaction = store.visible.first(where: { $0.id == store.selected }) {
                    TransactionDetailView(transaction: transaction, layout: .pane, embedded: true) { Task { await store.load(session) } }
                        .id(transaction.id)
                } else {
                    EmptyState(title: "Select a transaction", message: "Pick one from the list to see its details.", symbol: "list.bullet")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .onChange(of: store.visible.first?.id, initial: true) { if store.selected == nil { store.selected = $1 } }
    }

    private func list(selectable: Bool) -> some View {
        let groups = ActivityModel.groupByDay(store.visible)
        return LazyVStack(alignment: .leading, spacing: 12) {
            modePicker
            #if os(iOS)
            // The Mac's toolbar search filters the same store.
            SearchField(text: Bindable(store).search)
            #endif
            ActivityFilters(store: store)
            if !review.isEmpty {
                ReviewBar(count: review.count, account: session.accounts.first { $0.id == review.accountId }?.displayName)
            }
            ActivitySummary(store: store).padding(.horizontal, 4)
            if let message = store.error {
                Text(message).foregroundStyle(Theme.negative)
            } else if !store.loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            } else if groups.isEmpty {
                EmptyState(
                    title: store.hasFilters ? "Nothing matches" : "No transactions this month",
                    message: store.hasFilters ? "Try a different search or clear a filter." : "Transactions you add or import appear here.",
                    symbol: "tray"
                )
            }
            ForEach(groups, id: \.day) { group in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(ActivityStore.dayTitle(group.day)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        let net = store.dayTotal(group.day, rows: group.rows).net
                        if net != 0 {
                            Text(net.total(session.currency, over: group.rows.map(\.currency), signed: true)).monospacedDigit()
                        }
                    }
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 4).padding(.top, 6)
                    VStack(spacing: 0) {
                        ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, transaction in
                            if index > 0 { Divider().padding(.horizontal, selectable ? 10 : 0) }
                            row(transaction, selectable: selectable)
                        }
                    }
                    .padding(selectable ? 6 : 0)
                    .padding(.horizontal, selectable ? 0 : 16)
                    .listCard()
                }
            }
        }
    }

    /// All and New, on the shell's Activity page.
    @ViewBuilder
    private var modePicker: some View {
        if isShellPage {
            let count = store.newCount ?? 0
            SegmentBar("Show", options: [(ActivityStore.Mode.list, "All"), (.new, count > 0 ? "New \(count)" : "New")], selection: Binding {
                store.mode == .new ? .new : .list
            } set: { store.mode = $0 })
        }
    }

    /// The New list (ActivityNew.dc.html), with All and New and the search above it.
    private func newList(selectable: Bool) -> some View {
        ActivityNewList(store: store) {
            modePicker
            #if os(iOS)
            SearchField(text: Bindable(store).search)
            #endif
        } row: { row($0, selectable: selectable, arrival: true) }
    }

    @ViewBuilder
    private func row(_ transaction: Transaction, selectable: Bool, arrival: Bool = false) -> some View {
        if selectable {
            let isSelected = store.selected == transaction.id
            Button { store.selected = transaction.id } label: {
                ActivityRow(transaction: transaction, selected: isSelected, arrival: arrival)
                    .padding(.horizontal, 10).padding(.vertical, 9)
                    .background(isSelected ? Theme.accentTint : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .contextMenu { Button("Delete", role: .destructive) { pendingDelete = transaction } }
        } else {
            NavigationLink(value: transaction) {
                ActivityRow(transaction: transaction, arrival: arrival)
                    .padding(.vertical, arrival ? 6 : 11).padding(.horizontal, arrival ? 10 : 0).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .navigationLinkIndicatorVisibility(.hidden)
            .contextMenu { Button("Delete", role: .destructive) { pendingDelete = transaction } }
        }
    }
}

// MARK: Pieces

/// Month, account, category and uncategorized chips (iPhone and iPad). The month chip is always dark; the
/// others turn dark while their filter is on.
struct ActivityFilters: View {
    @Environment(Session.self) private var session
    @Bindable var store: ActivityStore

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Month", selection: $store.monthFilter) {
                        if !store.search.isEmpty { Text("Past year").tag(Date?.none) }
                        ForEach(ActivityStore.recentMonths(), id: \.self) { Text(ActivityStore.monthName($0)).tag(Date?.some($0)) }
                    }
                } label: { chip(store.monthTitle, active: true) }
                .plainMenu()
                Menu {
                    Picker("Account", selection: $store.accountId) {
                        Text("All accounts").tag(Int?.none)
                        ForEach(session.accounts.filter { !$0.archived }) { Text($0.displayName).tag(Int?.some($0.id)) }
                    }
                } label: {
                    chip(session.accounts.first { $0.id == store.accountId }?.displayName ?? "Account", active: store.accountId != nil)
                }
                .plainMenu()
                Menu {
                    Picker("Category", selection: $store.categoryId) {
                        Text("All categories").tag(Int?.none)
                        ForEach(session.categories) { Text($0.displayName).tag(Int?.some($0.id)) }
                    }
                } label: {
                    chip(session.categories.first { $0.id == store.categoryId }?.displayName ?? "Category", active: store.categoryId != nil)
                }
                .plainMenu()
                Button { store.uncategorizedOnly.toggle() } label: { chip("Uncategorized", active: store.uncategorizedOnly) }
                    .accessibilityAddTraits(store.uncategorizedOnly ? .isSelected : [])
            }
            .buttonStyle(.plain)
        }
    }

    private func chip(_ text: String, active: Bool) -> some View {
        Text(text).font(.footnote.weight(active ? .semibold : .medium)).lineLimit(1)
            .padding(.horizontal, 12).frame(height: 32)
            .foregroundStyle(active ? Theme.page : Theme.text)
            .background(active ? Theme.text : Theme.card, in: Capsule())
            .overlay { if !active { Capsule().strokeBorder(Theme.hairline) } }
            .contentShape(Capsule())
    }
}

/// Blue bar that opens the review queue. Hidden by the caller when there is nothing to review.
struct ReviewBar: View {
    let count: Int
    let account: String?

    var body: some View {
        NavigationLink(value: AppRoute.review) {
            AdaptiveStack(spacing: 12) {
                Text("\(count)").font(.subheadline.weight(.bold)).monospacedDigit()
                    .frame(minWidth: 36, minHeight: 36).background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 1) {
                    Text("To review").font(.subheadline.weight(.semibold))
                    Text(account.map { "Imported from \($0)" } ?? "From your imports").font(.footnote).foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
                Text("Review").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Spent, income and net for the loaded month, in the display currency. iOS spreads them across the row;
/// the Mac footer packs them to the left.
struct ActivitySummary: View {
    @Environment(Session.self) private var session
    let store: ActivityStore

    var body: some View {
        let totals = ActivityModel.monthTotals(store.visible, rates: store.rates)
        let missing = ActivityModel.unconverted(store.visible, rates: store.rates)
        VStack(alignment: .leading, spacing: 2) {
            // Amounts never shrink or truncate: whole amounts when the cents don't fit (iPhone Duo closed).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { figures(totals, cents: true) }
                HStack(spacing: 16) { figures(totals, cents: false) }
                // Large text: one total per line.
                VStack(alignment: .leading, spacing: 2) { figures(totals, cents: false, spaced: false) }
            }
            .accessibilityElement(children: .combine)
            if !missing.isEmpty {
                Text("Some amounts in \(missing.joined(separator: ", ")) aren't included")
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        #if os(iOS)
        .font(.footnote)
        #endif
    }

    @ViewBuilder
    private var gap: some View {
        #if os(iOS)
        Spacer(minLength: 4)
        #endif
    }

    /// The three totals; `spaced` puts the gaps between them for a row.
    @ViewBuilder
    // swiftlint:disable:next large_tuple
    private func figures(_ totals: (spent: Double, income: Double, net: Double), cents: Bool, spaced: Bool = true) -> some View {
        let sources = store.visible.map(\.currency)
        item("Spent", totals.spent.total(session.currency, over: sources, cents: cents), Theme.text)
        if spaced { gap }
        item("Income", totals.income.total(session.currency, over: sources, cents: cents), Theme.positive)
        if spaced { gap }
        item(
            "Net", totals.net.total(session.currency, over: sources, signed: true, cents: cents),
            totals.net >= 0 ? Theme.positive : Theme.negative
        )
    }

    private func item(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(Theme.secondary)
            Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(color)
        }
        .fixedSize()
    }
}

/// A category as a colored pill: the group's color, a dashed orange "Needs a category", or an outlined "Transfer".
struct CategoryPill: View {
    /// Optional: macOS builds table cells outside the view tree (for accessibility and offscreen rows), where the
    /// environment has no session. A required read crashed there; without one the pill uses the neutral color.
    @Environment(Session.self) private var session: Session?
    let transaction: Transaction

    var body: some View {
        if transaction.isTransfer || transaction.categoryType == "R" {
            label(transaction.isTransfer ? "Transfer" : transaction.categoryName ?? "", Theme.secondary)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline))
        } else if let name = transaction.categoryName ?? transaction.portfolioHolding {
            let categories = session?.categories ?? []
            let category = categories.first { $0.id == transaction.categoryId }
            let tone = ActivityModel.tone(
                group: category?.group, type: transaction.categoryType, groups: ActivityModel.expenseGroups(categories)
            )
            let colors = Self.colors(tone)
            label(name, colors.0).background(colors.1, in: RoundedRectangle(cornerRadius: 6))
        } else {
            label("Needs a category", Theme.warning)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.spendBar, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
        }
    }

    private func label(_ text: String, _ color: Color) -> some View {
        Text(text).fontWeight(.medium).foregroundStyle(color).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 2)
    }

    /// Text and fill for a tone.
    static func colors(_ tone: ActivityModel.Tone) -> (Color, Color) {
        switch tone {
        case .grey: (Theme.text, Theme.fill)
        case .purple: (Theme.invest, Theme.investTint)
        case .orange: (Theme.warning, Theme.warningTint)
        case .blue: (Theme.accent, Theme.accentTint)
        case .green: (Theme.positive, Theme.positiveTint)
        }
    }
}

extension Theme {
    /// Outline of chips, pills and popup buttons (#D9DCE1 in the designs).
    static let hairline = Theme.text.opacity(0.14)
}

extension View {
    /// White list card from the Activity designs: 18pt corners, and a hairline in dark mode.
    func listCard(radius: CGFloat = 18) -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.cardBorder))
    }
}

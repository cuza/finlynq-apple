import SwiftUI

/// iPhone (compact width): the system tab bar with five tabs; each tab's root screen has a + toolbar button.
/// iPad (regular width) and Mac: a system sidebar with the destinations. iPad puts search in the sidebar; the Mac
/// lists accounts with balances in the sidebar and has the search field in the toolbar. Every root screen's toolbar
/// ends with the prominent + button, which opens the add sheet (Command-N).
/// A width class change swaps tabs and sidebar (iPhone Duo opening or closing, iPad Split View). `ShellPlace` carries
/// the page, Plan's segment, the pushed pages and Settings across, and editor sheets open from the shell
/// (`ShellEditor`), so they and their drafts stay open.
struct RootView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @SceneStorage("tab") private var storedTab = Tab.home
    /// The tab a debug route opens. While set, the tab is neither restored from nor saved to scene storage.
    @State private var routeTab: Tab?
    @State private var place = ShellPlace()
    @State private var editor: ShellEditor?
    /// The iPad sidebar widens with Dynamic Type, up to 420pt, so names don't split mid-word.
    @ScaledMetric(relativeTo: .body) private var sidebarWidth: CGFloat = 280
    /// Editor sheets opened from inside the iPhone Settings sheet (Import on Activity after "Show transactions"),
    /// which can't use the root host's while it is up.
    @State private var settingsEditor: ShellEditor?
    /// Activity's search, filters and rows, shared by its tab and its sidebar page.
    @State private var activity = ActivityStore()
    @Environment(Session.self) private var session
    @State private var review = ReviewStatus()
    @State private var showAdd = false
    /// Tabs (true) or sidebar. It follows the size class only after the place is handed over, so the old stacks remain.
    @State private var showsTabs: Bool?
    @State private var detailWide = false // The Mac's detail column is `.wide` with the sidebar, for Debts' side list.

    enum Tab: String, CaseIterable {
        case home = "Home", activity = "Activity", plan = "Plan", wealth = "Wealth", insights = "Insights"

        var symbol: String {
            switch self {
            case .home: "house"
            case .activity: "arrow.left.arrow.right"
            case .plan: "calendar.badge.checkmark"
            case .wealth: "building.columns"
            case .insights: "chart.bar"
            }
        }

        /// The tab that holds a sidebar page. iPhone opens Settings from Home.
        init(sidebar: SidebarItem) {
            switch sidebar {
            case .route(.activity): self = .activity
            case .route(.budget), .route(.bills), .route(.goals), .route(.forecast): self = .plan
            case .route(.accounts), .route(.investments), .route(.debts), .account: self = .wealth
            case .route(.insights): self = .insights
            default: self = .home
            }
        }
    }

    enum SidebarItem: Hashable {
        case route(AppRoute), settings, account(Int)

        /// A tab's page in the sidebar. Plan's is the page its segmented control shows.
        init(tab: Tab, segment: PlanSegment) {
            switch tab {
            case .home: self = .route(.home)
            case .activity: self = .route(.activity)
            case .plan: self = .route([PlanSegment.bills: AppRoute.bills, .goals: .goals, .forecast: .forecast][segment] ?? .budget)
            case .wealth: self = .route(.accounts)
            case .insights: self = .route(.insights)
            }
        }
    }

    init() {
        #if DEBUG
        if let route = DebugRoute.current {
            _routeTab = State(initialValue: route.tab)
            var place = ShellPlace()
            place.sidebar = route.sidebar
            place.segment = PlanSegment(sidebar: route.sidebar) ?? .budget
            place.showsSettings = route.sheet == .settings
            _place = State(initialValue: place)
            let activity = ActivityStore()
            activity.mode = route.activityMode
            if let day = route.calendarDay { activity.monthFilter = ActivityModel.month(of: day) }
            _activity = State(initialValue: activity)
        }
        #endif
    }

    private var tab: Binding<Tab> {
        Binding { routeTab ?? storedTab } set: { if routeTab == nil { storedTab = $0 } else { routeTab = $0 } }
    }

    var body: some View {
        layout
            .task(id: session.revision) { await review.load(session.api) }
            .sheet(isPresented: $showAdd) { AddSheet() }
            .modifier(ShellEditorHost(editor: $editor, popPage: popPage))
            .environment(\.showSettings, ShellAction(host: "root") { place.showsSettings = true })
            .environment(\.showAdd, ShellAction(host: "root") { showAdd = true })
            #if os(macOS)
            .environment(\.openTransaction, ShellAction(host: "root") { showInActivity($0) })
            .focusedSceneValue(\.shellCommands, ShellCommandActions(
                add: { showAdd = true }, importStatement: { editor = .importStatement }, open: openSidebarPage,
                refresh: { Task { await session.didSave() } },
                find: {
                    activity.focusesSearch = true
                    openSidebarPage(.activity)
                }
            ))
            #endif
            #if DEBUG
            .debugSheet()
            .overlay(alignment: .topLeading) { FixtureLastWrite() }
            .debugCalendarDay(activity)
            .onReceive(NotificationCenter.default.publisher(for: DebugRoute.pick)) {
                place.debugPick($0.object, tab: tab, tabs: showsTabs ?? (sizeClass == .compact))
            }
            #endif
            // After the sheets above, so their content inherits these too. `shellSizeClass` is the window's size
            // class: a sheet reports its own (compact for an iPad form sheet), so AddSheet seeds its layout from this.
            .environment(review)
            .environment(activity)
            .environment(\.shellSizeClass, sizeClass)
            #if os(iOS)
            .onChange(of: sizeClass) { _, new in
                var next = place
                next.tab = tab.wrappedValue
                if new == .compact { next.toCompact() } else { next.toRegular() }
                ShellEditor.handOff(root: &editor, settings: &settingsEditor, toCompact: new == .compact,
                                    showsSettings: next.showsSettings)
                place = next
                tab.wrappedValue = next.tab
                showsTabs = new == .compact
            }
            .onAppear { if showsTabs == nil { showsTabs = sizeClass == .compact } }
            #endif
    }

    /// Closes the page on top of the stack on screen.
    private func popPage() {
        #if os(iOS)
        if showsTabs ?? (sizeClass == .compact) {
            if place.tabPaths[tab.wrappedValue]?.isEmpty == false { place.tabPaths[tab.wrappedValue]?.removeLast() }
            return
        }
        #endif
        if !place.detailPath.isEmpty { place.detailPath.removeLast() }
    }

    @ViewBuilder
    private var layout: some View {
        #if os(iOS)
        if showsTabs ?? (sizeClass == .compact) { tabs } else { split }
        #else
        split
        #endif
    }

    #if os(iOS)
    private var tabs: some View {
        TabView(selection: tab) {
            ForEach(Tab.allCases, id: \.self) { item in
                // The icon is named after the tab, so VoiceOver never reads a bare symbol name.
                SwiftUI.Tab(value: item) { page(item) } label: {
                    Label { Text(item.rawValue) } icon: { Image(systemName: item.symbol).accessibilityLabel(item.rawValue) }
                }
                .badge(item == .activity ? review.count : 0)
            }
        }
        .sheet(isPresented: $place.showsSettings) {
            NavigationStack {
                SettingsView().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { place.showsSettings = false } }
                }
            }
            .modifier(ShellEditorHost(editor: $settingsEditor, popPage: {}))
            #if DEBUG
            .onAppear { DebugRoute.markReady() }
            #endif
        }
    }

    /// A tab's stack. The root screen gets the shell's + button; pushed screens don't.
    private func page(_ tab: Tab) -> some View {
        let path = Binding { place.tabPaths[tab] ?? NavigationPath() } set: { place.tabPaths[tab] = $0 }
        return NavigationStack(path: path) {
            Group {
                switch tab {
                case .home: HomeView()
                case .activity: ActivityView(store: activity)
                case .plan: PlanView(segment: $place.segment)
                case .wealth: WealthView()
                case .insights: InsightsView()
                }
            }
            .modifier(ShellToolbar(add: addButton))
            #if DEBUG
            .debugStack(tab: tab, path: path)
            #endif
        }
        .measuresLayoutWidth()
    }
    #endif
    private var split: some View {
        NavigationSplitView {
            ScrollViewReader { proxy in
                List(selection: sidebarSelection) {
                    row("Home", Tab.home.symbol, .route(.home))
                    row("Activity", Tab.activity.symbol, .route(.activity), count: review.count)
                    Section("Plan") {
                        row("Budget", "chart.bar.doc.horizontal", .route(.budget))
                        row("Bills", "calendar", .route(.bills))
                        row("Goals", "target", .route(.goals))
                        row("Forecast", "chart.line.uptrend.xyaxis", .route(.forecast))
                    }
                    Section("Wealth") {
                        row("Accounts", "building.columns", .route(.accounts))
                        row("Investments", "chart.line.uptrend.xyaxis", .route(.investments))
                        row("Debts", "creditcard", .route(.debts))
                    }
                    row("Insights", Tab.insights.symbol, .route(.insights))
                    #if os(macOS)
                    SidebarAccounts()
                    #else
                    // The Mac has a Settings window (Command-comma) instead.
                    Section { row("Settings", "gearshape", .settings) }
                    #endif
                }
                // The picked row scrolls clear of the floating Search field on a short sidebar (iPhone Duo open).
                .onChange(of: place.sidebar, initial: true) { withAnimation { proxy.scrollTo(place.sidebar, anchor: .center) } }
            }
            #if os(macOS)
            .navigationSplitViewColumnWidth(Self.macSidebarWidth)
            #else
            .navigationTitle("Finlynq")
            .searchable(text: $activity.search, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min(sidebarWidth, 420))
            #endif
        } detail: {
            NavigationStack(path: detailPath) {
                Group {
                    switch place.sidebar {
                    case .route(.home): HomeView()
                    case .route(.activity): ActivityView(store: activity)
                    case .route(.accounts): WealthView()
                    case .route(.investments): InvestmentsView()
                    case .route(.debts): DebtsView(loan: place.debtsLoan)
                    case .route(.budget): BudgetView()
                    case .route(.bills): BillsView()
                    case .route(.goals): GoalsView()
                    case .route(.forecast): ForecastView()
                    case .route(.insights): InsightsView()
                    case .route(let route): PlaceholderView(title: route.title)
                    // One view per account, so picking another account loads it instead of keeping the last one's data.
                    case .account(let id): AccountDetailView(id: id).id(id)
                    case .settings: SettingsView()
                    }
                }
                #if DEBUG
                .debugStack(tab: nil, path: $place.detailPath)
                #endif
            }
            .measuresLayoutWidth()
            // iPadPSettings has no + on Settings.
            .modifier(ShellToolbar(add: addButton, hidden: place.sidebar == .settings || macPageAddsItself))
        }
        #if os(macOS)
        .modifier(MacInspectorHost())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            activity.wideLayout = $0 >= Self.activityInspectorWindow
            detailWide = $0 - Self.macSidebarWidth >= LayoutWidth.wideMinimum
        }
        // The sidebar and a `.medium` column always fit. Screens lay out to the column, so the window doesn't grow
        // to fit them (FinlynqApp's `.contentMinSize`).
        .frame(minWidth: Self.macMinimumWidth, minHeight: 500)
        #endif
        .onChange(of: activity.search) { if !activity.search.isEmpty { place.showSearch() } }
    }

    /// Mac root pages with a search field put the + before it themselves (`ShellAddButton`), as the search field is
    /// the last item in a page's toolbar.
    private var macPageAddsItself: Bool {
        #if os(macOS)
        (place.sidebar == .route(.activity) || place.sidebar == .route(.investments)) && place.detailPath.isEmpty
        #else
        false
        #endif
    }

    #if os(macOS)
    static let macSidebarWidth: CGFloat = 220
    /// The Mac sidebar beside the narrowest `.medium` column, with 12pt to spare for the divider and rounding, so the
    /// smallest window never measures just under `.medium`.
    static let macMinimumWidth = macSidebarWidth + LayoutWidth.mediumMinimum + 12
    /// The sidebar, Activity's 760pt table and a 320pt inspector side by side. Narrower windows get the list layouts.
    static let activityInspectorWindow: CGFloat = macSidebarWidth + 760 + 320
    #endif

    /// The detail column's pages. On the Mac a link to a sidebar page (Home's "Show all", Accounts' Investments card)
    /// selects that page in the sidebar instead of pushing a second copy under the current one, and a loan opens in
    /// Debts beside the other loans when the column is wide enough for both.
    private var detailPath: Binding<NavigationPath> {
        Binding { place.detailPath } set: { path in
            #if os(macOS)
            if path.count == place.detailPath.count + 1, let route = path.lastRoute {
                switch route {
                case .home, .activity, .budget, .bills, .goals, .forecast, .accounts, .investments, .debts, .insights:
                    return openSidebarPage(route)
                case .loan(let id) where place.sidebar != .route(.debts) && detailWide:
                    openSidebarPage(.debts)
                    place.debtsLoan = id
                    return
                case .transaction(let id): return showInActivity(id)
                default: break
                }
            }
            #endif
            place.detailPath = path
        }
    }

    #if os(macOS)
    /// A transaction opened from a Mac page (Home, Category, Account, Category spending) shows as Activity shows it:
    /// selected in its month, with the inspector. A window too narrow for the inspector, or a transaction that can't
    /// be loaded, pushes its page instead.
    private func showInActivity(_ id: Int) {
        var page = place.detailPath
        page.append(AppRoute.transaction(id))
        guard activity.wideLayout else { return place.detailPath = page }
        Task {
            guard let row = try? await session.api.transaction(id: id) else { return place.detailPath = page }
            activity.search = ""
            activity.accountId = nil
            activity.categoryId = nil
            activity.uncategorizedOnly = false
            activity.showsCalendar = false
            activity.monthFilter = Calendar(identifier: .gregorian).dateInterval(of: .month, for: row.day)?.start ?? activity.month
            activity.selected = id
            activity.selection = [id]
            openSidebarPage(.activity)
        }
    }
    #endif

    private func openSidebarPage(_ route: AppRoute) {
        place.sidebar = .route(route)
        place.detailPath = NavigationPath()
        place.debtsLoan = nil
    }

    /// The sidebar's selection. Picking another page starts it without pushed pages.
    private var sidebarSelection: Binding<SidebarItem?> {
        Binding { place.sidebar } set: { item in
            guard let item, item != place.sidebar else { return }
            place.sidebar = item
            place.detailPath = NavigationPath()
            place.debtsLoan = nil
        }
    }

    private var addButton: some View { ShellAddButton() }
}

extension RootView {
    /// A sidebar row. `count` shows as the row's badge (the Activity review count). The tag is the outermost modifier,
    /// so List selection finds it; a `.badge` after `.tag` hid the Activity row's selection. VoiceOver reads one button.
    private func row(_ title: String, _ symbol: String, _ item: SidebarItem, count: Int = 0) -> some View {
        Label { Text(title).lineLimit(1).minimumScaleFactor(0.6) } icon: { Image(systemName: symbol).accessibilityHidden(true) }
            .badge(count)
            .id(item)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(place.sidebar == item ? [.isButton, .isSelected] : .isButton)
            .tag(item)
    }
}

/// Adds the shell's + button after the screen's own toolbar items. The items are declared in an overlay, after the
/// screen, so the screen's `.primaryAction` items come first.
private struct ShellToolbar<Add: View>: ViewModifier {
    let add: Add
    var hidden = false

    func body(content: Content) -> some View {
        content.overlay {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
                .toolbar { if !hidden { ToolbarItem(placement: Self.placement) { add } } }
        }
    }
    /// The Mac keeps Add in the page's share of the toolbar, left of an inspector; iOS pins it to the trailing end.
    #if os(macOS)
    private static var placement: ToolbarItemPlacement { .automatic }
    #else
    private static var placement: ToolbarItemPlacement { .primaryAction }
    #endif
}

/// Maps a route to its screen. Routes whose screens are not built yet show a placeholder.
struct RouteDestination: View {
    let route: AppRoute
    /// The rows `.attention` lists, nil until Home has loaded, and the load to run when they are nil (Home doesn't
    /// load while a pushed page covers it). Home passes both, as it is the only page that links there.
    var attention: [AttentionItem]?
    var loadAttention: () async -> Void = {}

    /// A pushed page doesn't inherit the column's `layoutWidth` (screens register their destinations), so each page
    /// measures its own width.
    var body: some View {
        destination.modifier(PushedAddButton()).measuresLayoutWidth()
        #if os(macOS)
            .macInspectorPage()
        #endif
        #if DEBUG
            .onAppear {
                if let current = DebugRoute.current, route == current.pushed || route == current.phonePush { DebugRoute.markReady() }
            }
        #endif
    }

    @ViewBuilder private var destination: some View {
        switch route {
        case .activity: ActivityView()
        case .uncategorized: ActivityView(uncategorizedOnly: true)
        case .attention: NeedsAttentionPage(items: attention, load: loadAttention)
        case .transaction(let id): TransactionByID(id: id)
        case .calendar: CalendarView()
        case .review: ReviewView()
        case .accounts: WealthView()
        case .investments: InvestmentsView()
        case .debts: DebtsView()
        case .account(let id): AccountDetailView(id: id)
        case .holding(let symbol): HoldingDetailView(symbol: symbol)
        case .loan(let id): LoanView(id: id)
        case .budget: BudgetView()
        case .bills: BillsView()
        case .goals: GoalsView()
        case .insights: InsightsView()
        case .category(let id): CategoryDetailView(categoryId: id)
        case let .categorySpending(id, start, end): CategorySpendingView(categoryId: id, start: start, end: end)
        case .goal(let id): GoalDetailView(goalId: id)
        case .statement: StatementView()
        case .netWorth: NetWorthView()
        case .tax: TaxView()
        case .applePay: ApplePaySetupView()
        case .categories: CategoriesListView()
        case .payeesTags: PayeesTagsView()
        case .rules: RulesListView()
        default: PlaceholderView(title: route.title)
        }
    }
}

/// Stand-in for a screen that a feature task replaces.
struct PlaceholderView: View {
    let title: String

    var body: some View {
        EmptyState(title: title, message: "This screen is coming soon.", symbol: "hammer")
            .background(Theme.page)
            .navigationTitle(title)
    }
}

extension EnvironmentValues {
    /// The window's size class, for sheets: a sheet reports its own, which is compact for an iPad form sheet.
    @Entry var shellSizeClass: UserInterfaceSizeClass?
}

extension View {
    /// Mac toolbar buttons show their title beside the symbol, as in the Mac designs. iOS shows the symbol alone in
    /// the bar, and the title in the overflow menu and to VoiceOver.
    func macTitleAndIcon() -> some View {
        #if os(macOS)
        labelStyle(.titleAndIcon)
        #else
        self
        #endif
    }
}

extension String {
    /// A button title in title case on the Mac ("Add Bill"), as Mac buttons are, and as written on iOS ("Add bill").
    var macTitleCase: String {
        #if os(macOS)
        split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        #else
        self
        #endif
    }
}

extension ToolbarContent {
    /// Drops the glass capsule that macOS 26 and iOS 26 draw behind toolbar items, for controls that draw their own background.
    @ToolbarContentBuilder
    func sharedBackgroundHidden() -> some ToolbarContent {
        if #available(iOS 26, macOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

import SwiftUI

struct HomeView: View {
    @Environment(Session.self) private var session
    @Environment(ReviewStatus.self) private var review
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @State private var data: HomeData?
    @State private var error: String?
    @State private var period = "1y"
    /// The server's attention items. Loaded apart from `data` so Home's own rows show first; a failed load keeps
    /// the last list (empty at first).
    @State private var spotlight: [SpotlightItem] = []
    /// The forecast's data, for the cash outlook. Loaded apart too: a server without the forecast has no card.
    @State private var forecast: ForecastRun?
    @Environment(\.showSettings) private var showSettings

    /// Everything Home shows. Only the dashboard is required: the rest degrades to empty.
    struct HomeData {
        let dashboard: Dashboard
        var history: [NetWorthHistory.Point]
        /// The history request failed, so the chart shows a retry instead of an empty card.
        var historyFailed = false
        let budget: BudgetMonth?
        let bills: [Subscription]
        /// The account that pays each loan, keyed by the loan's account id.
        let loanPayers: [Int: (id: Int, name: String)]
        let recent: [Transaction]
        let today: Date
    }

    private var layout: HomeLayout { HomeLayout(width, column: column, macNeeds: MacDesignWidth.home) }

    /// iPad portrait (iPadPHome) and iPhone Duo's open display (DuoInnerHome): the iPad cards, stacked.
    private var portrait: Bool { layout == .pad && width == .medium }

    var body: some View {
        Group {
            if let data {
                content(data)
            } else if let error {
                ContentUnavailableView {
                    Label("Couldn't load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try again") { Task { await load() } }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.page)
        .navigationTitle("Home")
        .navigationDestination(for: AppRoute.self) { route in
            RouteDestination(route: route, attention: attention?.all) {
                async let home: Void = load()
                async let server: Void = loadSpotlight()
                _ = await (home, server)
            }
        }
        .task(id: session.revision) { await load() }
        .task(id: session.revision) { await loadSpotlight() }
        .task(id: session.revision) { await loadForecast() }
        .refreshable {
            async let home: Void = load()
            async let server: Void = loadSpotlight()
            async let outlook: Void = loadForecast()
            _ = await (home, server, outlook)
        }
        .onChange(of: period) { Task { await reloadHistory() } }
        #if os(macOS)
        .toolbar {
            // MacHome has the period in the toolbar; the iPad and iPhone cards have their own.
            if layout == .mac { ToolbarItem(placement: .primaryAction) { PeriodPicker(period: $period).frame(width: 176) } }
        }
        #else
        .rootPageTitle()
        .toolbar {
            // iPad opens Settings from the sidebar.
            if sizeClass == .compact {
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "person.crop.circle") { showSettings() }
                }
            }
        }
        #endif
    }

    // MARK: Layout

    private func content(_ data: HomeData) -> some View {
        let currency = session.currency
        let bills = HomeModel.billsThisWeek(data.bills, budget: data.budget, loanPayers: data.loanPayers, today: data.today)
        let netWorth = NetWorthCard(layout: layout, portrait: portrait, data: data, period: $period, currency: currency, retry: retry)
        let rows = attentionRows(data, bills: bills)
        let attention = attentionCards(rows, budget: data.budget)
        let budget = BudgetCard(layout: layout, portrait: portrait, budget: data.budget, today: data.today, currency: currency)
        let billsCard = BillsCard(
            layout: layout, bills: bills, today: data.today, currency: currency,
            afterBills: HomeModel.afterBills(bills, balances: data.dashboard.balances)
        )
        let recent = RecentCard(layout: layout, portrait: portrait, transactions: Array(data.recent.prefix(3)), today: data.today)
        return ScrollView {
            switch layout {
            case .pad where portrait:
                stacked(netWorth: netWorth, attention: attention, budget: budget, bills: billsCard, recent: recent)
            case .phone:
                VStack(spacing: 14) {
                    netWorth; attention; budget
                    RecentCard(layout: .phone, transactions: Array(data.recent.prefix(2)), today: data.today)
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
            case .pad:
                VStack(spacing: 18) {
                    netWorth
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) { attention; recent }
                        VStack(spacing: 16) { budget; billsCard }
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 12)
            case .mac:
                VStack(spacing: 16) {
                    #if os(macOS)
                    KPIRow(data: data, period: period, currency: currency)
                    #endif
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            netWorth
                            RecentCard(layout: .mac, transactions: Array(data.recent.prefix(5)), today: data.today)
                        }
                        .frame(maxWidth: .infinity)
                        VStack(spacing: 16) { attention; budget; billsCard }
                            .frame(minWidth: 320, maxWidth: 390)
                    }
                }
                .padding(20)
            }
        }
    }

    /// Needs attention, then the cash outlook once the forecast has loaded.
    @ViewBuilder
    private func attentionCards(_ rows: (card: [AttentionItem], all: [AttentionItem]), budget: BudgetMonth?) -> some View {
        NeedsAttentionCard(items: rows.card, total: rows.all.count, layout: layout)
        if let forecast, let budget, let outlook = CashOutlook(forecast, budget: budget) {
            CashOutlookCard(layout: layout, outlook: outlook)
        }
    }

    /// The card's rows (at most `HomeModel.attentionLimit`) and the "Show all" page's. The page lists every budget
    /// warning, and on the phone also the bills row, which iPad and Mac show in their own card.
    private func attentionRows(_ data: HomeData, bills: [Bill]) -> (card: [AttentionItem], all: [AttentionItem]) {
        let reviewAccount = review.accountId.flatMap { id in data.dashboard.balances.first { $0.accountId == id }?.name }
        let applePay = [HomeModel.applePayItem(ApplePayCapture.store.items)].compactMap(\.self)
        func rows(everyWarning: Bool, trailing: Bool) -> [AttentionItem] {
            let local = HomeModel.attention(
                stagedCount: review.count, budget: data.budget, bills: bills, today: data.today, currency: session.currency,
                reviewAccount: reviewAccount, wide: layout != .phone, trailing: trailing, everyWarning: everyWarning
            ) + applePay
            return HomeModel.merge(local, spotlight: spotlight, bills: bills, today: data.today, currency: session.currency)
        }
        let card = rows(everyWarning: false, trailing: portrait).prefix(HomeModel.attentionLimit)
        return (Array(card), rows(everyWarning: true, trailing: false))
    }

    /// The "Show all" page's rows, for the destination. Nil until Home has loaded.
    private var attention: (card: [AttentionItem], all: [AttentionItem])? {
        data.map { data in
            let bills = HomeModel.billsThisWeek(data.bills, budget: data.budget, loanPayers: data.loanPayers, today: data.today)
            return attentionRows(data, bills: bills)
        }
    }

    /// Two columns when the column has room (DuoInnerHome), else one (iPadPHome).
    private func stacked(
        netWorth: NetWorthCard, attention: some View, budget: BudgetCard, bills: BillsCard, recent: RecentCard
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            VStack(spacing: 14) {
                netWorth
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) { attention; bills }
                    VStack(spacing: 14) { budget; recent }
                }
            }
            .wideEnough(600)
            VStack(spacing: 14) { netWorth; attention; budget; bills; recent }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    // MARK: Loading

    private func load() async {
        let api = session.api
        let today = Fixtures.today
        let month = String(APIDate.string(today).prefix(7))
        do {
            let dashboard = try await api.dashboard()
            async let history = fetchHistory()
            async let budget = optionalLoad("budget") { try await api.budgetMonth(month) }
            async let bills = optionalLoad("subscriptions") { try await api.subscriptions() }
            async let recent = optionalLoad("recent transactions") { try await api.transactions(TransactionQuery(limit: 5)) }
            let budgetMonth = await budget
            let points = await history
            let home = await HomeData(
                dashboard: dashboard, history: points ?? [], historyFailed: points == nil, budget: budgetMonth,
                bills: bills ?? [], loanPayers: await session.loanPayers(budgetMonth), recent: recent?.data ?? [], today: today
            )
            // A cancelled load (the tab changed, or a newer load started) fails its requests; showing that would put
            // "Couldn't load history" or an error on screen for a load nobody is waiting for.
            guard !Task.isCancelled else { return }
            data = home
            error = nil
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            self.error = error.localizedDescription
        }
    }

    private func loadSpotlight() async {
        guard let items = await optionalLoad("spotlight", { try await session.api.spotlight() }), !Task.isCancelled else { return }
        spotlight = items
    }

    private func loadForecast() async {
        guard let run = await optionalLoad("forecast", { try await session.api.forecastRun(years: 1) }), !Task.isCancelled else { return }
        forecast = run
    }

    private func retry() { Task { await reloadHistory() } }

    private func reloadHistory() async {
        let points = await fetchHistory()
        guard !Task.isCancelled, var current = data else { return }
        current.history = points ?? []
        current.historyFailed = points == nil
        data = current
    }

    /// The chart's points for the selected period, or nil when the request fails.
    private func fetchHistory() async -> [NetWorthHistory.Point]? {
        let period = period
        let series = await optionalLoad("net worth history") {
            try await session.api.netWorthHistory(period: HomeModel.requestPeriod(period)).series
        }
        return series.map { HomeModel.trim($0, period: period, today: Fixtures.today) }
    }
}

extension Session {
    /// For each unpaid loan in the budget, the account that paid its latest payment (two small requests per loan).
    func loanPayers(_ budget: BudgetMonth?) async -> [Int: (id: Int, name: String)] {
        var payers: [Int: (id: Int, name: String)] = [:]
        for debt in budget?.debt ?? [] where debt.paid < debt.planned {
            guard let legs = await optionalLoad("loan payments", {
                      try await api.transactions(TransactionQuery(accountId: debt.accountId, limit: 10)).data
                  }),
                  let day = legs.filter(\.isTransfer).map({ String($0.date.prefix(10)) }).max(),
                  let sameDay = await optionalLoad("loan payer", {
                      try await api.transactions(TransactionQuery(startDate: day, endDate: day, limit: 50)).data
                  })
            else { continue }
            payers[debt.accountId] = HomeModel.payingAccount(loanLegs: legs, sameDay: sameDay)
        }
        return payers
    }
}

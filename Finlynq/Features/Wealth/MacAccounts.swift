#if os(macOS)
import SwiftUI

/// MacAccounts.dc.html: net worth with a year's chart, assets and debts, then every account in one table grouped as
/// Cash, Investments, Credit cards and Loans, each balance in the account's currency and in the display currency.
/// Double-clicking a row opens the account, the Investments page or the loan.
struct MacAccounts: View {
    let data: WealthView.WealthData
    let retry: () -> Void
    @Environment(\.presentEditor) private var present
    @State private var selection: Int?
    @State private var sortOrder = [KeyPathComparator(\Dashboard.Balance.name)]
    @State private var opened: AppRoute?

    private var currency: String { data.dashboard.displayCurrency }

    /// A titled run of rows in the table.
    private struct Group: Identifiable {
        let title: String
        let rows: [Dashboard.Balance]
        var id: String { title }
    }

    private var groups: [Group] {
        let balances = data.dashboard.balances
        let debts = WealthModel.debts(balances)
        let isLoan = { (balance: Dashboard.Balance) in data.loans.contains { $0.accountId == balance.accountId } }
        return [
            Group(title: "Cash", rows: WealthModel.cash(balances)),
            Group(title: "Investments", rows: WealthModel.investmentAccounts(balances)),
            Group(title: "Credit cards", rows: debts.filter { !isLoan($0) }),
            Group(title: "Loans", rows: debts.filter(isLoan))
        ]
        .filter { !$0.rows.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            totals
            table
            if data.failed.contains("loans") { InlineError(message: "Couldn't load loans", retry: retry) }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .navigationDestination(item: $opened) { RouteDestination(route: $0) }
        .toolbar {
            // MacAccounts.dc.html: Payoff Plan, then Add Account.
            ToolbarItem(placement: .primaryAction) { Button("Payoff Plan") { opened = .debts } }
            ToolbarItem(placement: .primaryAction) {
                Button("Add Account", systemImage: "rectangle.stack.badge.plus") { present(.addAccount) }
                    .labelStyle(.titleAndIcon)
                    .help("Add an account")
            }
        }
    }

    // MARK: Totals

    private var totals: some View {
        let split = WealthModel.split(data.dashboard.balances)
        let debts = WealthModel.debts(data.dashboard.balances).map(\.name)
        return HStack(spacing: 12) {
            netWorth
            MacKPI(label: "Assets", value: split.assets.wholeMoney(currency), detail: "Cash and investments")
            MacKPI(label: "Debts", value: abs(split.debts).wholeMoney(currency),
                   detail: debts.isEmpty ? nil : ListFormatter.localizedString(byJoining: debts))
        }
    }

    /// MacKPI's layout with the year's change beside the label and a small chart beside the figure.
    private var netWorth: some View {
        let change = HomeModel.change(data.netWorth)
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Net worth").fontWeight(.medium).foregroundStyle(Theme.secondary)
                    Spacer(minLength: 8)
                    if let change {
                        Text(HomeModel.signedChange(change.amount, percent: nil, currency: currency) + " "
                            + (HomeModel.sinceLabel(data.netWorth, period: "1y") ?? "past year"))
                            .fontWeight(.semibold).foregroundStyle(change.amount >= 0 ? Theme.positive : Theme.negative)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                HStack(alignment: .bottom, spacing: 12) {
                    Text(data.dashboard.netWorth.wholeMoney(currency)).font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Theme.text).monospacedDigit().lineLimit(1).fixedSize()
                    if data.netWorth.count > 1 {
                        TimeSeriesChart(points: data.netWorth.map { ValuePoint(day: $0.day, value: $0.value) }, color: Theme.accent,
                                        height: 28, xAxis: .hidden, interactive: false)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .frame(minWidth: 300)
    }

    // MARK: Table

    private var table: some View {
        let groups = groups
        return VStack(spacing: 0) {
            HStack {
                Text("All accounts").fontWeight(.bold)
                Spacer()
                Text("Balances in each account's currency, totals in \(currency)").foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 16).frame(height: 40)
            Table(of: Dashboard.Balance.self, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Account", value: \.name) { row in
                    let icon = icon(row)
                    HStack(spacing: 8) {
                        IconTile(symbol: icon.symbol, tint: icon.tint, background: icon.tint.opacity(0.14), size: 24)
                        Text(row.name).fontWeight(.semibold).lineLimit(1)
                    }
                }
                .width(min: 150, ideal: 210, max: 280)
                // The flexible column, so the status lines get the room the figures don't need.
                TableColumn("Status") { row in Text(status(row) ?? "").foregroundStyle(.secondary).lineLimit(1) }
                    .width(min: 180)
                TableColumn("Balance", value: \.balance) { row in
                    Text(MoneyText.format(row.balance, currency: row.currency)).fontWeight(.semibold).monospacedDigit()
                        .foregroundStyle(row.isLiability ? AnyShapeStyle(Theme.negative) : AnyShapeStyle(.primary))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 110, ideal: 130, max: 150)
                .alignment(.numeric)
                TableColumn("In \(currency)", value: \.convertedBalance) { row in
                    Text(row.convertedBalance.wholeMoney(currency)).foregroundStyle(.secondary).monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 100, ideal: 120, max: 140)
                .alignment(.numeric)
            } rows: {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.rows.sorted(using: sortOrder)) { TableRow($0) }
                    } header: {
                        HStack {
                            Text(group.title)
                            Spacer()
                            Text(group.rows.reduce(0) { $0 + $1.convertedBalance }.total(currency, over: group.rows.map(\.currency)))
                                .monospacedDigit()
                        }
                        .fontWeight(.semibold).foregroundStyle(Theme.text)
                    }
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .environment(\.defaultMinListRowHeight, 36)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: Int.self) { ids in
                if let id = ids.first { Button("Open") { opened = route(id) } }
            } primaryAction: { ids in
                if let id = ids.first { opened = route(id) }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func loan(_ balance: Dashboard.Balance) -> Loan? { data.loans.first { $0.accountId == balance.accountId } }

    private func route(_ id: Int) -> AppRoute? {
        guard let balance = data.dashboard.balances.first(where: { $0.accountId == id }) else { return nil }
        if balance.isInvestment && !balance.isLiability { return .investments }
        return loan(balance).map { .loan($0.id) } ?? .account(id)
    }

    private func icon(_ balance: Dashboard.Balance) -> (symbol: String, tint: Color) {
        if balance.isLiability { return loan(balance).map { (DebtsView.symbol($0), Theme.warning) } ?? ("creditcard", Theme.accent) }
        return balance.isInvestment ? ("chart.line.uptrend.xyaxis", Theme.invest) : CashSection.icon(balance)
    }

    /// The bank check for cash, holdings and today's change for the only investment account, the latest payment for a
    /// card, and the payment and payoff month for a loan.
    private func status(_ balance: Dashboard.Balance) -> String? {
        if balance.isLiability {
            guard let loan = loan(balance) else { return data.cardPayments[balance.accountId].map(WealthModel.lastPaidText) }
            let monthly = (loan.paymentFrequency ?? "monthly") == "monthly"
            let payment = monthly ? WealthModel.payment(loan).wholeMoney(loan.currency) + " a month"
                : WealthModel.paymentLabel(loan, short: false)
            let payoff = loan.payoffDate.flatMap(APIDate.parse).map { "paid off \($0.monthYear)" }
            return [payment, payoff].compactMap { $0 }.joined(separator: " \u{00B7} ")
        }
        guard balance.isInvestment else { return data.cashNotes[balance.accountId] }
        guard WealthModel.investmentAccounts(data.dashboard.balances).count == 1, let overview = data.overview else { return nil }
        let count = overview.byHolding.count
        let today = Double.todayText(overview.summary.dayChangeDisplay, percent: overview.summary.dayChangePct, currency: currency)
        return "\(count) \(count == 1 ? "holding" : "holdings") \u{00B7} \(today)"
    }
}
#endif

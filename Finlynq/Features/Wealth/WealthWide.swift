import SwiftUI

/// iPadAccounts.dc.html: the account groups in the wide column, each row in the display currency with the account's
/// own under it, and net worth with its chart and a link to Net worth over time on the right.
struct WealthWideLayout: View {
    let data: WealthView.WealthData
    let retry: () -> Void

    private var currency: String { data.dashboard.displayCurrency }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 8) {
                group(WealthModel.cashTitle(WealthModel.cash(data.dashboard.balances)), WealthModel.cash(data.dashboard.balances)) {
                    WideAccountRow(balance: $0, currency: currency, detail: data.cashNotes[$0.accountId], icon: CashSection.icon($0))
                }
                group("Investments", WealthModel.investmentAccounts(data.dashboard.balances)) { balance in
                    WideAccountRow(balance: balance, currency: currency, detail: investmentNote, route: .investments,
                                   icon: ("chart.line.uptrend.xyaxis", Theme.invest))
                }
                group("Debts", WealthModel.debts(data.dashboard.balances), payoffLink: true) { debtRow($0) }
                if data.failed.contains("loans") { InlineError(message: "Couldn't load loans", retry: retry) }
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 10) {
                WideNetWorthCard(data: data, currency: currency)
                if let footnote { Text(footnote).font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4) }
            }
            .frame(width: 336)
        }
        .padding(.horizontal, 28).padding(.vertical, 8)
    }

    /// A grey group name with its total on the right, over a card of rows. Empty groups are left out.
    @ViewBuilder
    private func group(
        _ title: String, _ balances: [Dashboard.Balance], payoffLink: Bool = false,
        @ViewBuilder row: @escaping (Dashboard.Balance) -> some View
    ) -> some View {
        if !balances.isEmpty {
            VStack(spacing: 8) {
                WealthSectionHeader(title: title) {
                    Text(balances.reduce(0) { $0 + $1.convertedBalance }.total(currency, over: balances.map(\.currency)))
                        .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.text)
                    if payoffLink {
                        NavigationLink("Payoff plan", value: AppRoute.debts)
                            .buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                            .padding(.leading, 8)
                    }
                }
                Card(padding: 0) { DividedRows(items: balances, row: row).padding(.horizontal, 16) }
            }
        }
    }

    private func debtRow(_ balance: Dashboard.Balance) -> some View {
        let loan = data.loans.first { $0.accountId == balance.accountId }
        guard let loan else {
            let paid = data.cardPayments[balance.accountId].map { "Paid \($0.amount.wholeMoney($0.currency)) on \($0.day.monthDay)" }
            return WideAccountRow(balance: balance, currency: currency, detail: paid, icon: ("creditcard", Theme.accent))
        }
        let payoff = loan.payoffDate.flatMap(APIDate.parse).map { "Paid off \($0.monthYear)" }
        let payment = WealthModel.payment(loan).wholeMoney(loan.currency) + " a month"
        let monthly = (loan.paymentFrequency ?? "monthly") == "monthly"
        return WideAccountRow(
            balance: balance, currency: currency,
            detail: [payoff, monthly ? payment : nil].compactMap { $0 }.joined(separator: " \u{00B7} "),
            route: .loan(loan.id), icon: (DebtsView.symbol(loan), Theme.warning), progress: WealthModel.percentPaid(loan)
        )
    }

    /// "8 holdings · +₹40,611 today" when one account holds every position, so the count is that account's.
    private var investmentNote: String? {
        guard WealthModel.investmentAccounts(data.dashboard.balances).count == 1, let overview = data.overview else { return nil }
        let count = overview.byHolding.count
        let today = overview.summary.dayChangeDisplay.signedWhole(currency) + " today"
        return "\(count) \(count == 1 ? "holding" : "holdings") \u{00B7} \(today)"
    }

    /// "Totals are in INR. Each account also shows its own currency, USD." Nil when every account is in INR.
    private var footnote: String? {
        let others = Set(data.dashboard.balances.filter { !$0.archived }.map(\.currency)).subtracting([currency]).sorted()
        guard !others.isEmpty else { return nil }
        return "Totals are in \(currency). Each account also shows its own currency, "
            + ListFormatter.localizedString(byJoining: others) + "."
    }
}

/// One account in iPadAccounts.dc.html: a tile, the name and a short note, an optional paid-off bar under the note,
/// and the balance in the display currency over the account's own.
private struct WideAccountRow: View {
    let balance: Dashboard.Balance
    let currency: String
    let detail: String?
    var route: AppRoute?
    let icon: (symbol: String, tint: Color)
    var progress: Double?

    var body: some View {
        NavigationLink(value: route ?? .account(balance.accountId)) {
            HStack(spacing: 12) {
                IconTile(symbol: icon.symbol, tint: icon.tint, background: icon.tint.opacity(0.14), size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(balance.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    if let progress {
                        ProgressLine(value: progress, color: Theme.spendBar, height: 5).frame(maxWidth: 200).padding(.top, 3)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(balance.convertedBalance.wholeMoney(currency)).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    if balance.currency != currency {
                        Text(MoneyText.format(balance.balance, currency: balance.currency)).font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                    }
                }
                .monospacedDigit().fixedSize()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
    }
}

/// The right column's net worth: the figure, this month's change, six months of history, assets against debts and a
/// link to Net worth over time.
private struct WideNetWorthCard: View {
    let data: WealthView.WealthData
    let currency: String

    var body: some View {
        let split = WealthModel.split(data.dashboard.balances)
        let total = split.assets + abs(split.debts)
        let points = WealthModel.trim(data.netWorth, period: "6m", today: data.today) { $0.day }
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Net worth").font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
                Text(data.dashboard.netWorth.wholeMoney(currency)).font(.system(size: 36, weight: .bold)).monospacedDigit()
                    .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                if let change = HomeModel.monthChange(points, today: data.today) {
                    ChangePill(text: (change > 0 ? "+" : "") + change.wholeMoney(currency) + " this month", isUp: change >= 0)
                }
                if points.count > 1 {
                    TimeSeriesChart(points: points.map { ValuePoint(day: $0.day, value: $0.value) }, color: Theme.accent, height: 100,
                                    xAxis: .months(4), currency: currency)
                        .accessibilityLabel("Net worth over six months")
                }
                if total > 0 {
                    AllocationBar(segments: [(split.assets / total, Theme.accent), (abs(split.debts) / total, Theme.spendBar)])
                }
                HStack {
                    LegendItem(color: Theme.accent, name: "Assets", value: split.assets.wholeMoney(currency)).fixedSize()
                    Spacer(minLength: 8)
                    LegendItem(color: Theme.spendBar, name: "Debts", value: abs(split.debts).wholeMoney(currency)).fixedSize()
                }
                .font(.subheadline)
                Divider()
                NavigationLink(value: AppRoute.netWorth) {
                    HStack {
                        Text("Net worth over time").fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "arrow.right").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(Theme.accent).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

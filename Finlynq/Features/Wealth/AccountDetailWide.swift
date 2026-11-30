import SwiftUI

/// iPadAccount.dc.html: the balance, this month's flows and the bank check in a 400pt column on the left, and the
/// account's transactions with each day's closing balance on the right, so they start above the fold.
extension AccountDetailView {
    /// Day groups shown before "Show more", about one screen of rows.
    private static let wideDays = 6

    func wideContent(_ data: AccountData) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 12) {
                balanceCard(data)
                flowsCard(data)
                if let check = data.check { BalanceCheckCard(check: check, currency: data.balance.currency) }
                if let account = data.account { settingsRow(account) }
            }
            .frame(width: 400)
            wideTransactions(data).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 28).padding(.vertical, 8)
    }

    private func wideTransactions(_ data: AccountData) -> some View {
        let groups = ActivityModel.groupByDay(data.rows)
        let shown = showAllRows ? groups : Array(groups.prefix(Self.wideDays))
        let hidden = groups.dropFirst(shown.count).reduce(0) { $0 + $1.rows.count }
        let balances = WealthModel.dayBalances(data.rows, current: data.balance.balance)
        return VStack(spacing: 0) {
            HStack {
                Text("Transactions").font(.headline).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Balance after each day").font(.footnote).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 18).frame(height: 48)
            PendingChargesGroup(charges: data.pending, currency: data.balance.currency, today: data.today, style: .wide)
            if data.rowsFailed {
                InlineError(message: "Couldn't load transactions") { reload() }.padding(16)
            } else if groups.isEmpty {
                EmptyState(title: "No transactions", message: "Transactions in this account appear here.", symbol: "tray")
                    .padding(.bottom, 16)
            }
            ForEach(shown, id: \.day) { group in dayGroup(group, balance: balances[group.day], data: data) }
            if hidden > 0 {
                Divider()
                Button("Show \(hidden) more \(hidden == 1 ? "transaction" : "transactions")") { showAllRows = true }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .buttonStyle(.plain)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .listCard(radius: Theme.cardRadius)
    }

    @ViewBuilder
    private func dayGroup(_ group: (day: Date, rows: [Transaction]), balance: Double?, data: AccountData) -> some View {
        HStack {
            Text(ActivityStore.dayTitle(group.day, today: data.today)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let balance {
                Text(MoneyText.format(balance, currency: data.balance.currency)).monospacedDigit()
            }
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
        .padding(.horizontal, 18).frame(height: 34)
        .background(Theme.page.opacity(0.6))
        .overlay(alignment: .top) { Divider() }
        ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, transaction in
            if index > 0 { Divider().padding(.leading, 18) }
            NavigationLink(value: transaction) {
                HStack(spacing: 10) {
                    // Every row is in this account, so the line leaves the account name out.
                    ActivityRow(transaction: transaction, detail: transaction.isTransfer ? "Transfer" : transaction.categoryName)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 18).padding(.vertical, 11).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

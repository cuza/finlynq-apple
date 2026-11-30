import SwiftUI

#if os(macOS)
/// Account list with balances, shown in the Mac sidebar.
struct SidebarAccounts: View {
    @Environment(Session.self) private var session
    @State private var balances: [Dashboard.Balance] = []

    var body: some View {
        Section("Accounts") {
            ForEach(balances.filter { !$0.archived }) { balance in
                HStack {
                    Text(balance.name).lineLimit(1)
                    Spacer()
                    MoneyText(amount: balance.balance, currency: balance.currency, cents: false).foregroundStyle(Theme.secondary)
                }
                .tag(RootView.SidebarItem.account(balance.id))
            }
        }
        .task {
            if let dashboard: Dashboard = try? await session.api.get("/api/dashboard") { balances = dashboard.balances }
        }
    }
}
#endif

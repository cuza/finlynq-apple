import SwiftUI

/// A category's top payees and recent transactions, on the page, in the iPad pane and in the Mac inspector.
extension CategoryDetailView {
    @ViewBuilder
    func payeesCard(_ data: Data) -> some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HomeCardHeader(title: "Top payees", detail: "12 months", layout: .phone).padding(.bottom, 4)
                if let transactions = data.transactions {
                    let list = BudgetModel.topPayees(transactions)
                    if list.isEmpty {
                        Text("No payments in the last 12 months.").font(.footnote).foregroundStyle(Theme.secondary)
                    } else {
                        DividedRows(items: list) { payee in
                            // Opens this category's transactions from the payee, as the board's chevron shows.
                            let rows = ActivityView(categoryId: categoryId, month: month, search: payee.name)
                            NavigationLink { rows.measuresLayoutWidth() } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(payee.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                                        Text("\(payee.count) \(payee.count == 1 ? "transaction" : "transactions")")
                                            .font(.footnote).foregroundStyle(Theme.secondary)
                                    }
                                    Spacer()
                                    Text(payee.total.wholeMoney(payee.currency)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                                }
                                .foregroundStyle(Theme.text).padding(.vertical, style == .inspector ? 4 : 9).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    InlineError(message: "Couldn't load payees") { attempt += 1 }
                }
            }
        }
    }

    @ViewBuilder
    func recentCard(_ data: Data) -> some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HomeCardHeader(title: "Recent", layout: .phone).padding(.bottom, 4)
                if let transactions = data.transactions {
                    let recent = transactions.sorted { $0.date > $1.date }.prefix(style == .pane ? 2 : 3).map { $0 }
                    if recent.isEmpty {
                        Text("No transactions yet.").font(.footnote).foregroundStyle(Theme.secondary)
                    } else {
                        DividedRows(items: recent) { transaction in
                            NavigationLink(value: AppRoute.transaction(transaction.id)) {
                                ActivityRow(transaction: transaction).padding(.vertical, 8).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    InlineError(message: "Couldn't load transactions") { attempt += 1 }
                }
            }
        }
    }
}

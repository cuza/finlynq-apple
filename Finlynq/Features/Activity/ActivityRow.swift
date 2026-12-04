import SwiftUI

/// The New list (ActivityNew.dc.html): rows by the day they arrived, newest first, each with its own date and a
/// Backdated badge when it is dated over a week before it arrived. Swipe a row to mark it reviewed. A List, for the
/// swipe. `header` sits above it (All and New, the search); `row` draws a row.
struct ActivityNewList<Header: View, Row: View>: View {
    @Environment(Session.self) private var session
    let store: ActivityStore
    @ViewBuilder let header: Header
    @ViewBuilder let row: (Transaction) -> Row

    var body: some View {
        let groups = ActivityModel.groupByArrival(store.visible)
        List {
            Section {
                VStack(spacing: 12) { header }
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            Section {
                if let message = store.error {
                    Text(message).foregroundStyle(Theme.negative)
                } else if !store.loaded {
                    ProgressView().frame(maxWidth: .infinity)
                } else if groups.isEmpty {
                    EmptyState(
                        title: store.search.isEmpty ? "All caught up" : "Nothing matches",
                        message: "Transactions from a bank feed, an import or a rule show here until you review them.",
                        symbol: "checkmark.circle"
                    )
                } else {
                    NewIntro(count: store.visible.count) { Task { await store.markAllReviewed(session: session) } }
                }
            }
            ForEach(groups, id: \.day) { group in
                Section {
                    ForEach(group.rows) { transaction in
                        row(transaction)
                            .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
                            .swipeActions(edge: .trailing) {
                                Button("Reviewed", systemImage: "checkmark") {
                                    Task { await store.markReviewed(ids: [transaction.id], session: session) }
                                }
                                .tint(Theme.positiveBar)
                            }
                    }
                } header: {
                    Text(ActivityStore.arrivalTitle(group.day))
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).textCase(nil)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        #endif
        .scrollContentBackground(.hidden)
    }
}

struct ActivityRow: View {
    let transaction: Transaction
    /// The iPad list's highlighted row: the icon sits on white.
    var selected = false
    /// Replaces the category and account line, for lists where every row has the same category.
    var detail: String?
    /// The New list's row: the row's own date in place of the account, and a Backdated badge.
    var arrival = false

    var body: some View {
        let icon = Icons.transaction(transaction)
        HStack(spacing: 12) {
            IconTile(symbol: icon.0, tint: icon.1, background: selected ? Theme.card : icon.1.opacity(0.15))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(transaction.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    if arrival && transaction.isBackdated {
                        Chip(text: "Backdated", tint: Theme.warning, background: Theme.warningTint).fixedSize()
                    }
                }
                subtitle
            }
            Spacer(minLength: 8)
            RowAmount(amount: transaction.amount, currency: transaction.currency,
                      color: transaction.isTransfer ? Theme.secondary : transaction.amount > 0 ? Theme.positive : Theme.text)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var subtitle: some View {
        let date = arrival ? " \u{00B7} " + ActivityStore.dayTitle(transaction.day, abbreviated: true) : ""
        if let detail {
            Text(detail).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
        } else if transaction.categoryName == nil && !transaction.isTransfer && transaction.portfolioHoldingId == nil {
            Text("Needs a category" + date).font(.footnote.weight(.medium)).foregroundStyle(Theme.warning)
        } else {
            Text([transaction.isTransfer ? "Transfer" : transaction.categoryName, arrival ? nil : transaction.account]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") + date)
                .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
        }
    }
}

/// The New list's opening card: what the list holds and Mark all reviewed.
struct NewIntro: View {
    let count: Int
    let markAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(count) transaction\(count == 1 ? "" : "s") arrived from a bank feed, an import or a rule since you last looked, "
                + "newest first. Editing one marks it reviewed.")
                .font(.footnote).foregroundStyle(Theme.secondary)
            Button(action: markAll) {
                Label("Mark all reviewed", systemImage: "checkmark.circle").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).frame(minHeight: 36)
                    .background(Theme.accentTint, in: Capsule())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.accent)
        }
        .padding(.vertical, 4)
    }
}

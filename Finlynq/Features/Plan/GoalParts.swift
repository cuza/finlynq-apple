import SwiftUI

/// "Set a target date" in an accent tint, for a goal without one (Goal.dc.html, iPadGoal.dc.html).
struct SetTargetDateRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "calendar").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Set a target date").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Text("See what you need to save each month").font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// An amber note that two goals count the same account's money (Goals.dc.html, Goal.dc.html).
struct SharedBalanceNote: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.footnote).foregroundStyle(Theme.warning)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The latest money into the goal's account (iPadGoal.dc.html), each row opening its transaction.
struct GoalMoneyIn: View {
    let rows: [Transaction]
    let account: String?

    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Money in").font(.headline).foregroundStyle(Theme.text)
                    Spacer()
                    if let account { Text("\(account) account").font(.footnote).foregroundStyle(Theme.secondary) }
                }
                DividedRows(items: rows) { row in
                    NavigationLink(value: AppRoute.transaction(row.id)) {
                        HStack(spacing: 12) {
                            IconTile(symbol: "arrow.left.arrow.right", tint: Theme.positive, background: Theme.positiveTint, size: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.day.monthDay).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                                Text(row.title).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                            }
                            Spacer()
                            RowAmount(amount: row.amount, currency: row.currency, signed: true,
                                      font: .body.weight(.semibold), color: Theme.positive)
                        }
                        .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

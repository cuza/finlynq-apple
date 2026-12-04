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

/// A growth goal's linked balance today and on its start date, in a grey box under the pace (GoalGrowth.dc.html).
struct GoalGrowthBox: View {
    let goal: Goal

    var body: some View {
        let accounts = GoalStyle.accountIds(goal).count
        HStack(alignment: .top, spacing: 16) {
            if let now = goal.balanceNow {
                stat("Balance now", now, detail: "\(accounts) linked \(accounts == 1 ? "account" : "accounts")")
            }
            if let start = goal.startAmount, let date = GoalModel.startDate(goal) {
                stat("On \(date.formatted(.dateTime.month(.abbreviated).day().year()))", start, detail: "start balance")
            }
        }
        .padding(12)
        .background(Theme.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func stat(_ label: String, _ amount: Double, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(Theme.secondary)
            Text(GoalModel.shown(amount, goal).wholeMoney(GoalModel.amounts(goal).currency))
                .font(.headline).foregroundStyle(Theme.text).monospacedDigit()
            Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A grey note under a growth goal's accounts: what counts as growth.
struct GoalGrowthNote: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.footnote).foregroundStyle(Theme.secondary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

extension View {
    /// Mark complete asks first (GoalComplete.dc.html, MacGoal.dc.html), saying how far the goal is from its target when
    /// it is short of it. `goal` is the goal being asked about; Cancel and Complete clear it.
    func completeGoalAlert(_ goal: Binding<Goal?>, complete: @escaping (Goal) async -> Void) -> some View {
        alert("Mark \(goal.wrappedValue?.displayName ?? "the goal") complete?",
              isPresented: Binding { goal.wrappedValue != nil } set: { if !$0 { goal.wrappedValue = nil } },
              presenting: goal.wrappedValue) { item in
            Button("Cancel", role: .cancel) {}
            #if os(macOS)
            Button("Complete Goal") { Task { await complete(item) } }.keyboardShortcut(.defaultAction)
            #else
            Button("Complete") { Task { await complete(item) } }
            #endif
        } message: { item in
            Text(GoalModel.completeMessage(item))
        }
    }
}

extension GoalDetailView {
    /// What the goal counts of an account it counts part of: "60% of $3,117.28", "$1,500 of $3,117.28", or "of its
    /// growth" for a growth goal. Nil for the whole account.
    static func partLine(_ goal: Goal, account: Int) -> String? {
        guard let link = GoalModel.partLink(goal, account: account), let value = link.allocationValue else { return nil }
        let balance = link.accountBalance.map { $0.money(link.accountCurrency ?? goal.currency) }
        let whole = goal.isGrowth ? "its growth" : balance ?? "its balance"
        let part = link.allocationKind == "percent" ? GoalModel.percentText(value) : value.wholeMoney(goal.currency)
        return "\(part) of \(whole)"
    }

    /// An amber note for each linked account the open goals claim more of than it holds (Goal.dc.html): "Goals count
    /// 120% of Chequing. Trip to Japan counts 70% of it, so lower one of them to stop counting the same money twice."
    static func overClaimNotes(_ goal: Goal, sharing: [Goal]) -> [String] {
        (goal.accountLinks ?? []).compactMap { link in
            guard let claims = link.claims, claims.overAllocated else { return nil }
            let name = link.accountName?.readable ?? "this account"
            let currency = link.accountCurrency ?? goal.currency
            let held = max(link.accountBalance ?? 0, 0)
            let first: String
            if let percent = claims.percentClaimed, percent > 100 {
                first = "Goals count \(GoalModel.percentText(percent)) of \(name)."
            } else if let claimed = claims.claimed, link.accountBalance != nil {
                first = "Goals count \(claimed.money(currency)) of \(name), which holds \(held.money(currency))."
            } else {
                first = "Goals count more of \(name) than it holds."
            }
            let others = sharing.filter { GoalModel.accountIds($0).contains(link.accountId) }.map { other in
                let part = GoalModel.partLink(other, account: link.accountId)
                let value = part?.allocationValue ?? 0
                let amount = part == nil ? "all"
                    : part?.allocationKind == "percent" ? GoalModel.percentText(value) : value.wholeMoney(other.currency)
                return "\(other.displayName) counts \(amount) of it"
            }
            return others.isEmpty ? first + " Lower what this goal counts to stop counting the same money twice."
                : "\(first) \(others.joined(separator: ", ")), so lower one of them to stop counting the same money twice."
        }
    }

    /// A grey line under an account the goal splits with other goals and that no goal leaves anything of
    /// (MacGoal.dc.html): "Trip to Japan counts the rest, so none of Savings is left uncounted."
    static func splitNotes(_ goal: Goal, sharing: [Goal]) -> [String] {
        (goal.accountLinks ?? []).compactMap { link in
            guard GoalModel.partLink(goal, account: link.accountId) != nil, let claims = link.claims, !claims.overAllocated,
                  abs(claims.unallocated ?? 1) < 0.005 else { return nil }
            let others = sharing.filter { GoalModel.accountIds($0).contains(link.accountId) }.map(\.displayName)
            guard !others.isEmpty else { return nil }
            let verb = others.count == 1 ? "counts" : "count"
            return "\(others.joined(separator: ", ")) \(verb) the rest, so none of \(link.accountName?.readable ?? "it") is left uncounted."
        }
    }
}

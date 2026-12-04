#if os(macOS)
import SwiftUI

/// MacGoal.dc.html: the progress ring with what is left to go, the pace, when that pace reaches the target and the
/// target date, a year of the linked accounts' balance against the target, the linked accounts and what was added each
/// month. Edit and Mark Complete are in the toolbar (GoalDetailView). A growth goal (MacGoalGrowth.dc.html) charts and
/// counts what the accounts gained since its start date, with each account's balance then and now.
struct MacGoal: View {
    let page: GoalDetailView
    let goal: Goal
    let data: GoalDetailView.Data
    let retry: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.presentEditor) private var present

    private var today: Date { Fixtures.today }
    private var amounts: GoalModel.Amounts { GoalModel.amounts(goal) }
    private var currency: String { amounts.currency }
    private var start: Date? { GoalModel.startDate(goal) }
    /// The linked balance, or a growth goal's growth since its start date.
    private var series: [(Date, Double)]? { data.balance.map { GoalModel.growthSeries($0, goal: goal) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    if let start {
                        Label("Growth since \(start.formatted(.dateTime.month(.abbreviated).day().year()))",
                              systemImage: "chart.line.uptrend.xyaxis")
                            .font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 8).padding(.vertical, 2).background(Theme.accentTint, in: Capsule())
                    }
                    Text(subtitle).foregroundStyle(Theme.secondary)
                }
                totals
                HStack(alignment: .top, spacing: 14) {
                    balanceCard
                    VStack(spacing: 14) {
                        accountsCard
                        addedCard
                    }
                    .frame(width: 300)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
    }

    /// "Savings goal · linked to Savings · in INR", or "counts 60% of Savings" when it counts part of an account.
    private var subtitle: String {
        let accounts = goal.accounts ?? []
        let part = GoalStyle.accountIds(goal).contains { GoalModel.partLink(goal, account: $0) != nil }
        return ["\(GoalModel.typeName(goal.type)) goal",
                accounts.isEmpty ? "no linked accounts"
                    : part ? "counts " + GoalModel.countsText(goal) : "linked to " + accounts.joined(separator: ", "),
                "in \(currency)"].joined(separator: " \u{00B7} ")
    }

    // MARK: Totals

    private var totals: some View {
        let deadline = GoalStyle.deadline(goal)
        let pace = start.map { GoalModel.growthPace(growth: amounts.current, start: $0, today: today) }
            ?? data.balance.map { GoalModel.monthlyPace($0, today: today) }
        let projected = pace.flatMap {
            GoalModel.projectedDate(current: amounts.current, target: amounts.target, monthlyPace: $0, today: today)
        }
        let projection = page.projection(projected, deadline)
        let needed = deadline.map {
            GoalModel.monthlyNeeded(current: amounts.current, target: amounts.target, targetDate: $0, today: today)
        }
        return HStack(spacing: 12) {
            ring.frame(width: 390)
            tile("Your pace", pace.map { $0.wholeMoney(currency) } ?? "\u{2013}",
                 detail: "A month, " + (start.map { "since \($0.monthDay)" } ?? "last 6 months"),
                 color: (pace ?? 0) > 0 ? Theme.positive : Theme.text)
            tile("At this pace", projected?.monthYear ?? "Not moving", detail: projection.text, detailColor: projection.color)
            if let start, let now = goal.balanceNow {
                // The start balance is the closing balance the day before the start date.
                let before = Calendar(identifier: .gregorian).date(byAdding: .day, value: -1, to: start) ?? start
                tile("Balance now", GoalModel.shown(now, goal).wholeMoney(currency),
                     detail: goal.startAmount.map { "\(GoalModel.shown($0, goal).wholeMoney(currency)) at the start, \(before.monthDay)" })
            } else {
                tile("Target date", deadline?.monthYear ?? "None",
                     detail: needed.map { "\($0.wholeMoney(currency)) a month needed" } ?? "Set one to see what's needed")
            }
        }
        // Every tile as tall as the ring's.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var ring: some View {
        let fraction = min(amounts.fraction, 1)
        return Card(padding: 14) {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Theme.fill, lineWidth: 9)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(GoalStyle.color(goal), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.title3.weight(.bold)).monospacedDigit()
                }
                .frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 2) {
                    Text("To go").fontWeight(.medium).foregroundStyle(Theme.secondary)
                    Text(max(amounts.target - amounts.current, 0).wholeMoney(currency))
                        .font(.system(size: 28, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text(GoalModel.growthLine(goal)
                        ?? "\(amounts.current.wholeMoney(currency)) saved of \(amounts.target.wholeMoney(currency))")
                        .foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// A total with its label over it and a line under it, as tall as the row it sits in.
    private func tile(_ label: String, _ value: String, detail: String?, color: Color = Theme.text,
                      detailColor: Color = Theme.secondary) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).fontWeight(.medium).foregroundStyle(Theme.secondary)
                Text(value).font(.system(size: 22, weight: .bold)).foregroundStyle(color).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let detail { Text(detail).foregroundStyle(detailColor).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Balance

    private var balanceCard: some View {
        let debt = GoalModel.isDebt(goal)
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text(start.map { "Growth since \($0.monthDay)" } ?? "Balance").fontWeight(.bold)
                    Spacer()
                    if !debt {
                        Text("Target \(start == nil ? "" : "+")\(amounts.target.wholeMoney(currency))").foregroundStyle(Theme.secondary)
                    }
                    if let balance = series, balance.count > 1, let first = balance.first, let last = balance.last {
                        let change = start == nil ? last.1 - first.1 : last.1
                        let months = max(GoalModel.months(from: first.0, to: last.0), 1)
                        let span = start == nil ? HomeModel.sinceLabel(first: first.0, last: last.0, period: "1y") ?? "in 12 months"
                            : "in \(months) \(months == 1 ? "month" : "months")"
                        Text("\(HomeModel.signedChange(change, percent: nil, currency: currency)) \(span)")
                            .fontWeight(.semibold).foregroundStyle(change >= 0 ? Theme.positive : Theme.negative)
                    }
                }
                if let balance = series, balance.count > 1, let first = balance.first, let last = balance.last {
                    // One label a month: more than the months shown repeats them.
                    let months = max(GoalModel.months(from: first.0, to: last.0), 1)
                    let target = GoalModel.chartTarget(goal, balanceNow: last.1)
                    TimeSeriesChart(
                        points: balance.map { ValuePoint(day: $0.0, value: $0.1) }, color: GoalStyle.color(goal), height: 340,
                        xAxis: .months(months), currency: currency, fillOpacity: 0.12,
                        target: debt ? nil : (target, "\(target.wholeMoney(currency)) target")
                    )
                    .accessibilityLabel(start == nil ? "Balance over the last year" : "Growth since the start date")
                    if let start {
                        let before = Calendar(identifier: .gregorian).date(byAdding: .day, value: -1, to: start) ?? start
                        Text("Money already in these accounts on \(before.monthDay), or saved there for other goals, isn't counted. "
                            + "Deposits and market gains both count.")
                            .font(.callout).foregroundStyle(Theme.secondary)
                    }
                } else if data.balance == nil {
                    InlineError(message: "Couldn't load the balance history", retry: retry)
                } else {
                    Text("No balance history for the linked accounts yet.").foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    // MARK: Side

    private var accountsCard: some View {
        let accounts = GoalStyle.accountIds(goal).compactMap { id in session.accounts.first { $0.id == id } }
        return Card(padding: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Linked accounts").fontWeight(.bold).padding(.bottom, 8)
                ForEach(accounts) { account in
                    Divider()
                    NavigationLink(value: AppRoute.account(account.id)) {
                        HStack(spacing: 10) {
                            let symbol = Icons.account(group: account.group, isLiability: account.type == "L",
                                                       isInvestment: account.isInvestment)
                            IconTile(symbol: symbol, tint: Theme.positive, background: Theme.positiveTint, size: 30)
                            let now = data.accountBalances[account.id]
                            // What the goal counts of the account (its balance, or its growth), when that is part of it.
                            let counted = GoalModel.partLink(goal, account: account.id)?.countedAmount.map { GoalModel.shown($0, goal) }
                            // A growth goal's account shows its balance then and now, and what it gained.
                            let then = start == nil ? nil : data.startBalances[account.id]
                            VStack(alignment: .leading, spacing: 1) {
                                Text(account.displayName).fontWeight(.semibold)
                                let change = then.map { "\($0.wholeMoney(currency)) then \u{00B7} \((now ?? 0).wholeMoney(currency)) now" }
                                Text(change ?? GoalDetailView.partLine(goal, account: account.id) ?? account.group)
                                    .font(.caption).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            if let then, let now {
                                let change = counted ?? now - then
                                Text(HomeModel.signedChange(change, percent: nil, currency: currency)).fontWeight(.semibold)
                                    .foregroundStyle(change >= 0 ? Theme.positive : Theme.negative).monospacedDigit()
                            } else if let now = counted ?? now {
                                Text(now.wholeMoney(currency)).fontWeight(.semibold).monospacedDigit()
                            }
                        }
                        .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                let same = data.sharing.filter { GoalModel.countsSame(goal, $0) }
                if goal.accountLinks != nil {
                    ForEach(GoalDetailView.overClaimNotes(goal, sharing: data.sharing), id: \.self) {
                        SharedBalanceNote(text: $0).padding(.top, 6)
                    }
                    ForEach(GoalDetailView.splitNotes(goal, sharing: data.sharing), id: \.self) {
                        Text($0).font(.caption).foregroundStyle(Theme.secondary).padding(.leading, 40)
                    }
                } else if !same.isEmpty && start == nil {
                    SharedBalanceNote(text: "\(same.map(\.displayName).joined(separator: ", ")) counts this balance too.")
                        .padding(.top, 6)
                }
                Button("Link an Account\u{2026}", systemImage: "plus") { present(.editGoal(goal)) }
                    .buttonStyle(.link).padding(.top, 8)
            }
        }
    }

    @ViewBuilder
    private var addedCard: some View {
        let changes = Array(series.map { GoalStyle.monthlyChanges($0).prefix(6) } ?? [])
        if !changes.isEmpty {
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    let title = start != nil ? "Growth each month" : GoalModel.isDebt(goal) ? "Paid down each month" : "Added each month"
                    Text(title).fontWeight(.bold).padding(.bottom, 8)
                    ForEach(changes, id: \.month) { item in
                        Divider()
                        HStack {
                            Text(item.month.monthYear)
                            Spacer()
                            Text(HomeModel.signedChange(item.change, percent: nil, currency: currency)).fontWeight(.semibold)
                                .foregroundStyle(item.change >= 0 ? Theme.positive : Theme.negative).monospacedDigit()
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
        }
    }
}
#endif

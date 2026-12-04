import SwiftUI

/// One goal (Goal.dc.html, iPadGoal.dc.html): progress ring, what is left, the monthly need against the recent pace,
/// when that pace reaches the target, a year of the linked accounts' balance, and the linked accounts. A pushed page in
/// a `.wide` column puts them in two columns with the money paid in. `.pane` is the goal beside the Goals list
/// (iPadGoals.dc.html), with its name and Edit menu in the pane.
struct GoalDetailView: View {
    enum Style { case page, pane }

    let goalId: Int
    var style = Style.page
    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @Environment(\.presentEditor) private var present
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = 0
    /// The loaded goal, for the Edit menu in the bar.
    @State private var loaded: Goal?
    @State private var writing = false
    @State private var writeError: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmDelete = false
    /// The goal Mark complete asks about (GoalComplete.dc.html).
    @State private var completing: Goal?

    struct Data {
        let goal: Goal?
        /// The linked accounts' summed balance per day over the last year; nil when history failed to load.
        let balance: [(Date, Double)]?
        /// Each linked account's latest balance, by account id.
        let accountBalances: [Int: Double]
        /// Other open goals linked to one of this goal's accounts.
        let sharing: [Goal]
        /// The latest money into the first linked account; nil when it failed to load.
        let moneyIn: [Transaction]?
        /// A growth goal's accounts' balances on the day before its start date, by account id.
        var startBalances: [Int: Double] = [:]
    }

    private var today: Date { Fixtures.today }
    /// Two columns, for a pushed page in iPad landscape (iPadGoal.dc.html).
    private var twoColumns: Bool { style == .page && width == .wide }
    /// MacGoal.dc.html, for a pushed page in a Mac window wide enough for it.
    private var macDesign: Bool {
        #if os(macOS)
        style == .page && LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.goal)
        #else
        false
        #endif
    }

    var body: some View {
        Reloader(id: "\(goalId)|\(session.revision)|\(attempt)", source: "goal") { try await load() } content: { data in
            if let goal = data.goal {
                page(goal, data)
                    .onChange(of: goal, initial: true) { loaded = goal }
            } else {
                EmptyState(title: "Goal not found", message: "It may have been deleted.", symbol: "target")
            }
        }
        .background(Theme.page)
        .toolbar {
            // MacGoal.dc.html: Mark Complete after Edit, so this toolbar comes before the bar's. Edit's menu keeps
            // Mark active for a completed goal.
            if macDesign, let loaded, loaded.status != "completed" {
                ToolbarItem(placement: .primaryAction) {
                    Button("Mark Complete", systemImage: "checkmark") { completing = loaded }
                    .pageActionLabel().disabled(writing)
                }
            }
        }
        .modifier(PushedPageBar(enabled: style == .page, title: loaded?.displayName ?? "Goal",
                                subtitle: loaded.map { "\(GoalModel.typeName($0.type)) goal" }) {
            if let loaded { editMenu(loaded) }
        })
        .alert("Couldn't save the goal", isPresented: Binding { writeError != nil } set: { if !$0 { writeError = nil } }) {
            Button("OK") {}
        } message: {
            Text(writeError ?? "")
        }
        .confirmationDialog("Delete this goal?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text("The linked accounts and their transactions stay.")
        }
        .completeGoalAlert($completing) { goal in await update(GoalModel.toggleCompleted(goal)) }
        .debugOpen("goal-edit:\(goalId)", when: loaded != nil) { if let loaded { present(.editGoal(loaded)) } }
        .debugOpen("goal-complete:\(goalId)", when: loaded != nil) { completing = loaded }
    }

    /// Saves a change to the goal, then reloads every screen keyed on the session's revision.
    private func update(_ change: GoalUpdate) async {
        writing = true
        defer { writing = false }
        do {
            try await session.api.updateGoal(change)
            await session.didSave()
        } catch {
            writeError = error.localizedDescription
        }
    }

    private func delete() async {
        guard let loaded else { return }
        do {
            try await session.api.deleteGoal(id: loaded.id)
            if style == .page { dismiss() }
            await session.didSave()
        } catch {
            writeError = error.localizedDescription
        }
    }

    /// Edit: the goal's editor, its target date, Mark complete (or active) and Delete (iPadGoal.dc.html).
    private func editMenu(_ goal: Goal) -> some View {
        let completed = goal.status == "completed"
        return Menu {
            Button("Edit goal", systemImage: "pencil") { present(.editGoal(goal)) }
            Button("Set target date", systemImage: "calendar") { present(.editGoal(goal)) }
            Divider()
            Button(completed ? "Mark active" : "Mark complete", systemImage: completed ? "arrow.uturn.backward" : "checkmark") {
                if completed { Task { await update(GoalModel.toggleCompleted(goal)) } } else { completing = goal }
            }
            Divider()
            Button("Delete goal", systemImage: "trash", role: .destructive) { confirmDelete = true }
        } label: {
            Label("Edit", systemImage: "pencil").pageActionLabel()
        }
        .accessibilityIdentifier("goalEdit")
        .disabled(writing)
    }

    private func load() async throws -> Data {
        async let goals = session.api.goals()
        async let history = optionalLoad("goal balance") { try await session.api.netWorthHistory(period: "1y") }
        let all = try await goals
        let goal = all.first { $0.id == goalId }
        let ids = Set(goal.map(GoalStyle.accountIds) ?? [])
        let first = goal.flatMap { GoalStyle.accountIds($0).first }
        async let moneyIn = optionalLoad("goal money in") { () -> [Transaction] in
            guard let first else { return [] }
            return try await session.api.transactions(TransactionQuery(accountId: first, limit: 50)).data
        }
        let series = await history?.series
        // Days before the linked accounts held anything are padding, and would count the whole balance as this year's pace.
        let balance = series.map { GoalStyle.balance($0, ids: ids, goal: goal) }
        let latest = series?.last?.members?.filter { ids.contains($0.id) } ?? []
        let deposits = await moneyIn?.filter { $0.amount > 0 }.sorted { $0.date > $1.date }.prefix(3).map { $0 }
        return Data(goal: goal, balance: balance, accountBalances: Dictionary(latest.map { ($0.id, $0.value) }) { first, _ in first },
                    sharing: goal.map { GoalStyle.sharing($0, in: all) } ?? [], moneyIn: deposits,
                    startBalances: goal.flatMap(GoalModel.startDate).map { GoalModel.balances(before: $0, in: series ?? []) } ?? [:])
    }

    @ViewBuilder
    private func page(_ goal: Goal, _ data: Data) -> some View {
        #if os(macOS)
        if macDesign { MacGoal(page: self, goal: goal, data: data) { attempt += 1 } } else { content(goal, data) }
        #else
        content(goal, data)
        #endif
    }

    private func content(_ goal: Goal, _ data: Data) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if style == .pane {
                    HStack(alignment: .firstTextBaseline) {
                        Text(goal.displayName).font(.title2.weight(.bold)).foregroundStyle(Theme.text)
                        Spacer()
                        editMenu(goal).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                } else if !twoColumns {
                    Text(subtitle(goal)).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                if twoColumns {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 16) {
                            progressCard(goal, data)
                            if let moneyIn = data.moneyIn, !moneyIn.isEmpty { GoalMoneyIn(rows: moneyIn, account: goal.accounts?.first) }
                        }
                        VStack(spacing: 16) { balanceCard(goal, data); accountsCard(goal, data) }
                    }
                } else {
                    progressCard(goal, data)
                    balanceCard(goal, data)
                    accountsCard(goal, data)
                }
            }
            .padding(.horizontal, style == .pane ? 16 : 20).padding(.top, style == .pane ? 12 : 0).padding(.bottom, 24)
        }
    }

    /// "Savings goal · by Dec 2027", or "· no target date".
    private func subtitle(_ goal: Goal) -> String {
        let deadline = GoalStyle.deadline(goal).map { "by " + $0.formatted(.dateTime.month(.abbreviated).year()) } ?? "no target date"
        return "\(GoalModel.typeName(goal.type)) goal \u{00B7} \(deadline)"
    }

    // MARK: Progress

    private func progressCard(_ goal: Goal, _ data: Data) -> some View {
        let amounts = GoalModel.amounts(goal)
        let color = GoalStyle.color(goal)
        let fraction = min(amounts.fraction, 1)
        let deadline = GoalStyle.deadline(goal)
        let needed = deadline.map {
            GoalModel.monthlyNeeded(current: amounts.current, target: amounts.target, targetDate: $0, today: today)
        }
        // A linked debt's balance is negative and rises toward zero as it is paid, so its pace is positive as it is. A
        // growth goal's pace is its growth since the start date.
        let pace = GoalModel.startDate(goal).map { GoalModel.growthPace(growth: amounts.current, start: $0, today: today) }
            ?? data.balance.map { GoalModel.monthlyPace($0, today: today) }
        let projected = pace.flatMap {
            GoalModel.projectedDate(current: amounts.current, target: amounts.target, monthlyPace: $0, today: today)
        }
        let onTrack: Bool? = deadline.map {
            GoalModel.onTrack(projected: projected, deadline: $0, current: amounts.current, target: amounts.target)
        }
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 16) {
                AdaptiveStack(spacing: 22) {
                    ZStack {
                        Circle().stroke(Theme.fill, lineWidth: 13)
                        Circle().trim(from: 0, to: fraction).stroke(color, style: StrokeStyle(lineWidth: 13, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.title.weight(.bold))
                            .foregroundStyle(Theme.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4).padding(14)
                    }
                    .frame(width: 104, height: 104)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("To go").font(.subheadline).foregroundStyle(Theme.secondary)
                        Text(max(amounts.target - amounts.current, 0).wholeMoney(amounts.currency))
                            .font(.largeTitle.bold()).foregroundStyle(Theme.text).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Text(GoalModel.growthLine(goal)
                            ?? "\(amounts.current.wholeMoney(amounts.currency)) of \(amounts.target.wholeMoney(amounts.currency))")
                            .font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit()
                        if let onTrack {
                            Label(onTrack ? "On track" : "Behind", systemImage: onTrack ? "checkmark" : "exclamationmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(onTrack ? Theme.positive : Theme.warning)
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(onTrack ? Theme.positiveTint : Theme.warningTint, in: Capsule())
                                .padding(.top, 2)
                        }
                    }
                }
                Divider()
                figures(goal, needed: needed, pace: pace, deadline: deadline, projected: projected)
                if goal.isGrowth { GoalGrowthBox(goal: goal) }
            }
        }
    }

    /// Needed and Target date beside the pace. Without a target date both would say so, so one button to set it
    /// takes their place.
    private func figures(_ goal: Goal, needed: Double?, pace: Double?, deadline: Date?, projected: Date?) -> some View {
        let currency = GoalModel.amounts(goal).currency
        let paceStat = stat("Your pace", pace.map { "\($0.wholeMoney(currency)) / month" } ?? "\u{2013}",
                            detail: GoalModel.startDate(goal).map { "since \($0.monthDay)" } ?? "last 6 months")
        let projectedStat = stat("At this pace", projected.map { $0.formatted(.dateTime.month(.abbreviated).year()) } ?? "Not moving",
                                 detail: projection(projected, deadline).text, detailColor: projection(projected, deadline).color)
        // One column at accessibility sizes, where two side by side split their figures.
        if typeSize.isAccessibilitySize {
            return AnyView(VStack(alignment: .leading, spacing: 14) {
                if let deadline, let needed {
                    stat("Needed", "\(needed.wholeMoney(currency)) / month"); paceStat
                    stat("Target date", deadline.formatted(.dateTime.month(.abbreviated).year())); projectedStat
                } else {
                    paceStat; projectedStat; SetTargetDateRow { present(.editGoal(goal)) }
                }
            })
        }
        return AnyView(Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 14) {
            if let deadline, let needed {
                GridRow {
                    stat("Needed", "\(needed.wholeMoney(currency)) / month")
                    paceStat
                }
                GridRow {
                    stat("Target date", deadline.formatted(.dateTime.month(.abbreviated).year()))
                    projectedStat
                }
            } else {
                GridRow { paceStat; projectedStat }
                GridRow { SetTargetDateRow { present(.editGoal(goal)) }.gridCellColumns(2) }
            }
        })
    }

    /// "5 months early" or "2 months late" against the target date, or "14 months from now" without one.
    func projection(_ projected: Date?, _ deadline: Date?) -> (text: String?, color: Color) {
        guard let projected else { return (nil, Theme.secondary) }
        guard let deadline else {
            let months = GoalModel.months(from: today, to: projected)
            return months > 0 ? ("\(months) \(months == 1 ? "month" : "months") from now", Theme.secondary) : (nil, Theme.secondary)
        }
        let months = GoalModel.months(from: projected, to: deadline)
        if months == 0 { return ("right on time", Theme.positive) }
        let count = "\(abs(months)) \(abs(months) == 1 ? "month" : "months")"
        return months > 0 ? ("\(count) early", Theme.positive) : ("\(count) late", Theme.warning)
    }

    private func stat(_ label: String, _ value: String, detail: String? = nil, detailColor: Color = Theme.secondary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(Theme.secondary)
            Text(value).font(.title3.weight(.bold)).foregroundStyle(Theme.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            if let detail {
                Text(detail).font(.subheadline.weight(detailColor == Theme.secondary ? .regular : .semibold)).foregroundStyle(detailColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

}

extension GoalDetailView {
    // MARK: Balance

    @ViewBuilder
    private func balanceCard(_ goal: Goal, _ data: Data) -> some View {
        let amounts = GoalModel.amounts(goal)
        let color = GoalStyle.color(goal)
        // A growth goal charts its growth since the start date (GoalGrowth.dc.html).
        let series = data.balance.map { GoalModel.growthSeries($0, goal: goal) }
        let title = GoalModel.startDate(goal).map { "Growth since \($0.monthDay)" } ?? "Balance"
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                if let balance = series, balance.count > 1, let first = balance.first, let last = balance.last {
                    let change = goal.isGrowth ? last.1 : last.1 - first.1
                    let months = max(GoalModel.months(from: first.0, to: last.0), 1)
                    let target = GoalModel.chartTarget(goal, balanceNow: last.1)
                    HStack {
                        Text(title).font(.headline).foregroundStyle(Theme.text)
                        Spacer()
                        let span = goal.isGrowth ? ""
                            : " " + (HomeModel.sinceLabel(first: first.0, last: last.0, period: "1y") ?? "in \(months) months")
                        Text(HomeModel.signedChange(change, percent: nil, currency: amounts.currency) + span)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(change >= 0 ? Theme.positive : Theme.negative)
                    }
                    TimeSeriesChart(
                        points: balance.map { ValuePoint(day: $0.0, value: $0.1) }, color: color, height: 140, xAxis: .months(5),
                        currency: amounts.currency, fillOpacity: 0.12,
                        target: GoalModel.isDebt(goal) ? nil : (target, "\(target.wholeMoney(amounts.currency)) target")
                    )
                    .accessibilityLabel(goal.isGrowth ? title : "Balance over the last year")
                } else {
                    Text(title).font(.headline).foregroundStyle(Theme.text)
                    if data.balance == nil {
                        InlineError(message: "Couldn't load the balance history") { attempt += 1 }
                    } else {
                        Text("No balance history for the linked accounts yet.").font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
    }

    // MARK: Accounts

    private func accountsCard(_ goal: Goal, _ data: Data) -> some View {
        let ids = GoalStyle.accountIds(goal)
        let accounts = ids.compactMap { id in session.accounts.first { $0.id == id } }
        return Card(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Linked accounts").font(.headline).foregroundStyle(Theme.text)
                    Spacer()
                    if !accounts.isEmpty {
                        let counted = accounts.contains { GoalModel.partLink(goal, account: $0.id) != nil }
                        Text(counted ? "Counted" : "\(accounts.count) \(accounts.count == 1 ? "account" : "accounts")")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(.bottom, 4)
                if accounts.isEmpty {
                    Text("No accounts linked yet. Link one to track progress.").font(.footnote).foregroundStyle(Theme.secondary)
                } else {
                    DividedRows(items: accounts) { account in
                        NavigationLink(value: AppRoute.account(account.id)) {
                            HStack(spacing: 14) {
                                let symbol = Icons.account(
                                    group: account.group, isLiability: account.type == "L", isInvestment: account.isInvestment
                                )
                                IconTile(symbol: symbol, tint: Theme.positive, background: Theme.positiveTint, size: 34)
                                AdaptiveStack(spacing: 4) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account.displayName).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                                        Text(accountLine(account, goal, data))
                                            .font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                                }
                                Spacer()
                                // What the goal counts of the account, when that is part of it.
                                let counted = GoalModel.partLink(goal, account: account.id)?.countedAmount.map { GoalModel.shown($0, goal) }
                                if let balance = counted ?? data.accountBalances[account.id] {
                                    Text(balance.wholeMoney(GoalModel.amounts(goal).currency)).font(.body.weight(.semibold))
                                        .foregroundStyle(Theme.text).monospacedDigit().amountFit()
                                }
                                }
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                            }
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                accountsNote(goal, data).padding(.top, 6)
                linkMenu(goal, linked: ids)
            }
        }
    }

    /// Under a linked account: what the goal counts of it ("50% of $85,550 · also Trip"), the other goals linked to it,
    /// or a growth goal's change.
    private func accountLine(_ account: Account, _ goal: Goal, _ data: Data) -> String {
        let others = data.sharing.filter { GoalStyle.accountIds($0).contains(account.id) }
        let names = others.map(\.displayName).joined(separator: ", ")
        if let part = Self.partLine(goal, account: account.id) { return others.isEmpty ? part : "\(part) \u{00B7} also \(names)" }
        return others.isEmpty ? growth(account.id, data) ?? account.group : "Also linked to \(names)"
    }

    /// What a growth goal counts, or which other goals count the same balance. Goals that split an account don't.
    @ViewBuilder
    private func accountsNote(_ goal: Goal, _ data: Data) -> some View {
        let same = data.sharing.filter { GoalModel.countsSame(goal, $0) }
        if goal.accountLinks != nil {
            ForEach(Self.overClaimNotes(goal, sharing: data.sharing), id: \.self) { SharedBalanceNote(text: $0) }
            if goal.isGrowth { GoalGrowthNote(text: "Money you move into these accounts counts as growth too.") }
        } else if goal.isGrowth {
            GoalGrowthNote(text: "Money you move into these accounts counts as growth too.")
        } else if !same.isEmpty {
            SharedBalanceNote(text: "\(same.map(\.displayName).joined(separator: ", ")) counts this balance too, so the "
                + "goals add up to more than you have.")
        }
    }

    /// "Grew $5,920 since Jan 1": a growth goal's account's change, when the history reaches back to the start date.
    private func growth(_ account: Int, _ data: Data) -> String? {
        guard let goal = data.goal, let start = GoalModel.startDate(goal), let then = data.startBalances[account],
              let now = data.accountBalances[account] else { return nil }
        return GoalModel.changeLine(now - then, currency: GoalModel.amounts(goal).currency, start: start)
    }

    /// "+ Link an account": adds one of the other open accounts to the goal's links.
    @ViewBuilder
    private func linkMenu(_ goal: Goal, linked: [Int]) -> some View {
        let others = session.accounts.filter { !$0.archived && !linked.contains($0.id) }
        if !others.isEmpty {
            Divider()
            Menu {
                ForEach(others) { account in
                    Button(account.displayName) { Task { await update(GoalModel.link(goal, linked: linked, account: account.id)) } }
                }
            } label: {
                Label("Link an account", systemImage: "plus").font(.body.weight(.medium)).foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).contentShape(Rectangle())
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            .disabled(writing)
        }
    }
}

import SwiftUI

extension GoalStyle {
    /// The summed balance per day of the accounts in `ids`. Days before they held anything are padding, and would count
    /// the whole balance as this year's pace.
    static func balance(_ series: [NetWorthHistory.Point], ids: Set<Int>, goal: Goal? = nil) -> [(Date, Double)] {
        // An account the goal counts part of adds only that part: of its balance, or of its growth since the start date
        // (on top of its start balance, which `GoalModel.growthSeries` takes off).
        let start = goal.flatMap(GoalModel.startDate).map { GoalModel.balances(before: $0, in: series) } ?? [:]
        return series.compactMap { point -> (Date, Double)? in
            guard let members = point.members else { return nil }
            return (point.day, members.filter { ids.contains($0.id) }.reduce(0) { sum, member in
                guard let goal, let link = GoalModel.partLink(goal, account: member.id) else { return sum + member.value }
                let base = start[member.id] ?? 0
                return sum + base + GoalModel.counted(member.value - base, link, goal: goal)
            })
        }
        .drop { $0.1 == 0 }.map { $0 }
    }

    /// What `balance` gained each calendar month, newest first: each month's last balance less the month before's.
    /// The first month is left out, as its balance before the series starts is unknown.
    static func monthlyChanges(_ balance: [(Date, Double)]) -> [(month: Date, change: Double)] {
        let calendar = Calendar(identifier: .gregorian)
        var ends: [(month: Date, value: Double)] = []
        for (day, value) in balance {
            let month = calendar.dateInterval(of: .month, for: day)?.start ?? day
            if ends.last?.month == month { ends[ends.count - 1].value = value } else { ends.append((month, value)) }
        }
        return zip(ends.dropFirst(), ends).map { (month: $0.month, change: $0.value - $1.value) }.reversed()
    }
}

#if os(macOS)
/// MacGoals.dc.html: four totals, every goal in a sortable table, and the linked accounts' balance over the year.
/// Double-clicking a goal opens it; right-clicking edits, completes or deletes it. Completed goals stay in the table.
struct MacGoals: View {
    let goals: [Goal]
    @Environment(Session.self) private var session
    @Environment(\.presentEditor) private var present
    @State private var selection: Int?
    @State private var sortOrder = [KeyPathComparator(\Row.deadline)]
    @State private var opened: AppRoute?
    @State private var pendingDelete: Goal?
    /// The goal Mark Complete asks about.
    @State private var completing: Goal?
    @State private var writeError: String?
    @State private var attempt = 0

    typealias Row = GoalModel.TableRow

    private var today: Date { Fixtures.today }
    private var active: [Goal] { goals.filter { $0.status != "completed" } }
    private var currency: String { active.first.map { GoalModel.amounts($0).currency } ?? session.currency }
    private var linkedIds: Set<Int> { Set(active.flatMap(GoalStyle.accountIds)) }

    var body: some View {
        Reloader(id: "\(session.revision)|\(attempt)", source: "goals history") {
            await optionalLoad("goals history") { try await session.api.netWorthHistory(period: "1y") }
        } content: { history in
            page(history.map { GoalStyle.balance($0.series, ids: linkedIds) })
        }
        .navigationDestination(item: $opened) { RouteDestination(route: $0) }
        .confirmationDialog(
            "Delete \(pendingDelete?.displayName ?? "this goal")?",
            isPresented: Binding { pendingDelete != nil } set: { if !$0 { pendingDelete = nil } }, titleVisibility: .visible
        ) {
            Button("Delete Goal", role: .destructive) {
                if let goal = pendingDelete { write { try await session.api.deleteGoal(id: goal.id) } }
            }
        } message: {
            Text("The linked accounts and their transactions stay.")
        }
        .alert("Couldn't save the goal", isPresented: Binding { writeError != nil } set: { if !$0 { writeError = nil } }) {
            Button("OK") {}
        } message: {
            Text(writeError ?? "")
        }
        .completeGoalAlert($completing) { goal in write { try await session.api.updateGoal(GoalModel.toggleCompleted(goal)) } }
    }

    private func page(_ balance: [(Date, Double)]?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if goals.isEmpty {
                    EmptyState(title: "No goals yet", message: "Add a goal to track saving toward it.", symbol: "target")
                        .padding(.top, 40)
                } else {
                    totals(balance)
                    table
                    if !linkedIds.isEmpty { chart(balance) }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
    }

    /// Runs a change to a goal, then reloads every page that shows it.
    private func write(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
                await session.didSave()
            } catch {
                writeError = error.localizedDescription
            }
        }
    }

    // MARK: Totals

    private func totals(_ balance: [(Date, Double)]?) -> some View {
        let sources = active.map { GoalModel.amounts($0).currency }
        let totals = GoalModel.totals(active, today: today)
        let names = totals.accounts
        let pace = balance.map { GoalModel.monthlyPace($0, today: today) }
        return HStack(spacing: 12) {
            MacKPI(label: "Saved toward goals", value: totals.saved.total(currency, over: sources),
                   detail: names.isEmpty ? "in \(currency)" : "In \(names.joined(separator: ", ")) \u{00B7} in \(currency)")
            MacKPI(label: "Still to save", value: totals.toSave.total(currency, over: sources),
                   detail: "Across \(active.count) \(active.count == 1 ? "goal" : "goals")")
            MacKPI(label: "Needed a month", value: totals.dated.isEmpty ? "\u{2013}" : totals.needed.total(currency, over: sources),
                   detail: totals.neededDetail)
            MacKPI(label: "Your pace", value: pace.map { $0.wholeMoney(currency) } ?? "\u{2013}",
                   color: (pace ?? 0) > 0 ? Theme.positive : Theme.text, detail: "A month, last 6 months")
        }
    }

    // MARK: Table

    private var rows: [Row] { GoalModel.tableRows(goals, today: today).sorted(using: sortOrder) }

    private var table: some View {
        let rows = rows
        return VStack(spacing: 0) {
            HStack {
                Text("Goals").fontWeight(.bold)
                Spacer()
                Text("Double-click a goal to open it. Right-click to edit, complete or delete it.").foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 16).frame(height: 40)
            goalTable(rows)
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .environment(\.defaultMinListRowHeight, 36)
                .scrollContentBackground(.hidden)
                .scrollDisabled(true)
                // The header and each row, so the table shows every goal without a scroller of its own.
                .frame(height: 34 + CGFloat(rows.count) * 44)
                .contextMenu(forSelectionType: Int.self) { menu($0) } primaryAction: { ids in
                    if let id = ids.first { opened = .goal(id) }
                }
                .onDeleteCommand { pendingDelete = goals.first { $0.id == selection } }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func goalTable(_ rows: [Row]) -> some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Goal", value: \.name) { row in
                let icon = GoalStyle.icon(row.goal)
                HStack(spacing: 8) {
                    IconTile(symbol: icon.symbol, tint: icon.color, background: icon.tint, size: 24)
                    Text(row.name).fontWeight(.semibold).lineLimit(1)
                }
            }
            .width(min: 150, ideal: 240)
            TableColumn("Account", value: \.account) { row in
                Text(row.account.isEmpty ? "None" : row.account).lineLimit(1)
                    .foregroundStyle(row.account.isEmpty ? HierarchicalShapeStyle.secondary : .primary)
            }
            .width(min: 70, ideal: 100)
            TableColumn("Saved", value: \.saved) { row in amount(row.saved, row.currency) }
                .width(min: 80, ideal: 110).alignment(.numeric)
            TableColumn("Target", value: \.target) { row in amount(row.target, row.currency) }
                .width(min: 80, ideal: 110).alignment(.numeric)
            TableColumn("Progress", value: \.progress) { row in
                HStack(spacing: 8) {
                    ProgressLine(value: min(row.progress, 1), color: GoalStyle.color(row.goal), height: 6, meaning: "saved")
                    Text(row.progress.formatted(.percent.precision(.fractionLength(0)))).fontWeight(.bold).monospacedDigit()
                        .frame(width: 40, alignment: .trailing)
                }
            }
            .width(min: 140, ideal: 240)
            TableColumn("Needed", value: \.needed) { row in
                Text(row.neededText).monospacedDigit().lineLimit(1)
                    .foregroundStyle(row.needed < 0 ? HierarchicalShapeStyle.secondary : .primary)
            }
            .width(min: 100, ideal: 130)
            TableColumn("Target date", value: \.deadline) { row in
                Text(row.deadline == .distantFuture ? "None" : row.deadline.monthYear)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 80, ideal: 100).alignment(.trailing)
        }
    }

    private func amount(_ value: Double, _ currency: String) -> some View {
        Text(value.wholeMoney(currency)).fontWeight(.semibold).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder
    private func menu(_ ids: Set<Int>) -> some View {
        if ids.count == 1, let goal = goals.first(where: { $0.id == ids.first }) {
            let completed = goal.status == "completed"
            Button("Open") { opened = .goal(goal.id) }
            Button("Edit Goal\u{2026}") { present(.editGoal(goal)) }
            Button(completed ? "Mark Active" : "Mark Complete") {
                if completed { write { try await session.api.updateGoal(GoalModel.toggleCompleted(goal)) } } else { completing = goal }
            }
            Divider()
            Button("Delete Goal\u{2026}", role: .destructive) { pendingDelete = goal }
        }
    }

    // MARK: Chart

    private func chart(_ balance: [(Date, Double)]?) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Saved over time").fontWeight(.bold)
                    Spacer()
                    if let balance, balance.count > 1, let first = balance.first, let last = balance.last {
                        let change = last.1 - first.1
                        let span = HomeModel.sinceLabel(first: first.0, last: last.0, period: "1y") ?? "in 12 months"
                        Text("\(HomeModel.signedChange(change, percent: nil, currency: currency)) \(span)")
                            .fontWeight(.semibold).foregroundStyle(change >= 0 ? Theme.positive : Theme.negative)
                    }
                }
                if let balance, balance.count > 1, let first = balance.first, let last = balance.last {
                    // One label a month: more than the months shown repeats them.
                    let months = max(GoalModel.months(from: first.0, to: last.0), 1)
                    TimeSeriesChart(points: balance.map { ValuePoint(day: $0.0, value: $0.1) }, color: Theme.accent, height: 260,
                                    xAxis: .months(months), currency: currency, fillOpacity: 0.12)
                        .accessibilityLabel("Saved toward goals over the last year")
                } else if balance == nil {
                    InlineError(message: "Couldn't load the balance history") { attempt += 1 }
                } else {
                    Text("No balance history for the linked accounts yet.").foregroundStyle(Theme.secondary)
                }
            }
        }
    }
}
#endif

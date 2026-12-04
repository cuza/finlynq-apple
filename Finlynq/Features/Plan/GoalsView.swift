import SwiftUI

/// Goals (Goals.dc.html): each active goal's progress, what is left, what it needs a month and its target month.
/// Completed goals fold into one row.
struct GoalsView: View {
    var segment: Binding<PlanSegment>?
    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @State private var showCompleted = false
    /// The goal beside the list in a `.wide` column (iPadGoals.dc.html).
    @State private var selected: Int?
    @Environment(\.presentEditor) private var present

    var body: some View {
        Reloader(id: "\(session.revision)", source: "goals") { try await session.api.goals() } content: { goals in
            content(goals)
        }
        .background(Theme.page)
        .navigationTitle(segment == nil ? "Goals" : "Plan")
        #if os(iOS)
        .rootPageTitle()
        #endif
        .routeDestinations(segment == nil)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New goal".macTitleCase, systemImage: "plus") { present(.newGoal) }.pageActionLabel()
            }
        }
    }

    @ViewBuilder
    private func content(_ goals: [Goal]) -> some View {
        #if os(iOS)
        if width == .wide && segment == nil, let current = paneGoal(goals) {
            HStack(spacing: 0) {
                ScrollView { list(goals, selected: current).padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 12) }
                    .frame(width: 396)
                Divider()
                GoalDetailView(goalId: current, style: .pane).id(current).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ScrollView { list(goals, selected: nil).padding(.horizontal, width == .wide ? 28 : 20).padding(.top, 4).padding(.bottom, 12) }
        }
        #else
        // MacGoals.dc.html in a Mac window wide enough for its table, else the cards.
        if segment == nil, LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.goals) {
            MacGoals(goals: goals)
        } else {
            ScrollView { list(goals, selected: nil).padding(.horizontal, width == .wide ? 28 : 20).padding(.top, 4).padding(.bottom, 12) }
        }
        #endif
    }

    /// The selected goal while it is still listed, else the first open goal.
    private func paneGoal(_ goals: [Goal]) -> Int? {
        goals.first { $0.id == selected }?.id ?? goals.first { $0.status != "completed" }?.id
    }

    /// The goal cards. With `selected`, a tap selects a card for the pane beside the list instead of pushing it.
    private func list(_ goals: [Goal], selected current: Int?) -> some View {
        let active = goals.filter { $0.status != "completed" }
        let completed = goals.filter { $0.status == "completed" }
        let wide = width == .wide && current == nil
        return Group {
            VStack(spacing: 12) {
                if let segment { SegmentBar("Plan page", options: PlanSegment.options, selection: segment) }
                if goals.isEmpty {
                    EmptyState(title: "No goals yet", message: "Add a goal to track saving toward it.", symbol: "target")
                        .padding(.top, 40)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 360 : 300), spacing: 14, alignment: .top)], spacing: 12) {
                    ForEach(active) { goal in
                        let card = GoalCard(goal: goal, sharing: GoalStyle.sharing(goal, in: goals), selected: goal.id == current)
                        if current != nil {
                            Button { selected = goal.id } label: { card }.buttonStyle(.plain)
                        } else {
                            NavigationLink(value: AppRoute.goal(goal.id)) { card }.buttonStyle(.plain)
                        }
                    }
                }
                if !completed.isEmpty { completedCard(completed) }
            }
        }
    }

    private func completedCard(_ completed: [Goal]) -> some View {
        Card(padding: 16) {
            VStack(spacing: 0) {
                Button { withAnimation { showCompleted.toggle() } } label: {
                    HStack {
                        Text("Completed").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                        Spacer()
                        Text("\(completed.count)").foregroundStyle(Theme.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                            .rotationEffect(.degrees(showCompleted ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showCompleted {
                    ForEach(completed) { goal in
                        Divider().padding(.vertical, 8)
                        NavigationLink(value: AppRoute.goal(goal.id)) {
                            HStack {
                                Text(goal.displayName).foregroundStyle(Theme.text)
                                Spacer()
                                let amounts = GoalModel.amounts(goal)
                                Text(amounts.target.wholeMoney(amounts.currency)).foregroundStyle(Theme.secondary).monospacedDigit()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// A goal's tile symbol and color: the name's subject (house, car) when it has one, else its type's.
enum GoalStyle {
    struct Icon {
        let symbol: String
        let color: Color
        let tint: Color
    }

    static func icon(_ goal: Goal) -> Icon {
        let name = goal.displayName.lowercased()
        let color = color(goal)
        let tint: Color = switch goal.type {
        case "emergency_fund", "emergency": Theme.positiveTint
        case "debt_payoff", "debt": Theme.warningTint
        case "investment": Theme.investTint
        default: Theme.accentTint
        }
        let symbol = if name.contains("house") || name.contains("home") {
            "house"
        } else if name.contains("car") {
            "car"
        } else {
            switch goal.type {
            case "emergency_fund", "emergency": "shield"
            case "debt_payoff", "debt": "creditcard"
            case "investment": "chart.line.uptrend.xyaxis"
            default: "banknote"
            }
        }
        return Icon(symbol: symbol, color: color, tint: tint)
    }

    static func color(_ goal: Goal) -> Color {
        switch goal.type {
        case "emergency_fund", "emergency": Theme.positiveBar
        case "debt_payoff", "debt": Theme.spendBar
        case "investment": Theme.categoryPalette[1]
        default: Theme.accent
        }
    }

    /// "Emergency fund · Savings": the type and the linked accounts. A savings goal on one account named Savings reads
    /// "Savings account" (Goals.dc.html), not "Savings · Savings".
    static func subtitle(_ goal: Goal) -> String {
        let type = GoalModel.typeName(goal.type)
        let accounts = goal.accounts ?? []
        // "Savings · 60% of Savings" for a goal that counts part of an account.
        if accountIds(goal).contains(where: { GoalModel.partLink(goal, account: $0) != nil }) {
            return [type, GoalModel.countsText(goal)].joined(separator: " \u{00B7} ")
        }
        if accounts.count == 1, accounts[0].caseInsensitiveCompare(type) == .orderedSame { return "\(accounts[0]) account" }
        return ([type] + accounts).joined(separator: " \u{00B7} ")
    }

    static func deadline(_ goal: Goal) -> Date? { goal.deadline.flatMap(APIDate.parse) }

    static func accountIds(_ goal: Goal) -> [Int] { GoalModel.accountIds(goal) }

    /// The other open goals linked to one of `goal`'s accounts.
    static func sharing(_ goal: Goal, in goals: [Goal]) -> [Goal] {
        let ids = Set(accountIds(goal))
        return goals.filter { $0.id != goal.id && $0.status != "completed" && !ids.isDisjoint(with: accountIds($0)) }
    }
}

struct GoalCard: View {
    let goal: Goal
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Other open goals linked to one of this goal's accounts.
    var sharing: [Goal] = []
    /// Outlined in the accent, for the goal shown beside the list.
    var selected = false

    var body: some View {
        let amounts = GoalModel.amounts(goal)
        let icon = GoalStyle.icon(goal)
        let fraction = amounts.fraction
        let remaining = max(amounts.target - amounts.current, 0)
        let deadline = GoalStyle.deadline(goal)
        let needed = deadline.map {
            GoalModel.monthlyNeeded(current: amounts.current, target: amounts.target, targetDate: $0, today: Fixtures.today)
        }
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    // The icon gives its room to the name at accessibility sizes, so words don't split.
                    if !typeSize.isAccessibilitySize { IconTile(symbol: icon.symbol, tint: icon.color, background: icon.tint, size: 36) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.displayName).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(2)
                        Text(GoalStyle.subtitle(goal)).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
                AdaptiveStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(amounts.current.wholeMoney(amounts.currency)).font(.title2.weight(.bold)).foregroundStyle(Theme.text)
                    let label = goal.isGrowth ? "grown of" : GoalModel.isDebt(goal) ? "paid of" : "of"
                    Text("\(label) \(amounts.target.wholeMoney(amounts.currency))")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                    Spacer()
                    Text(fraction.formatted(.percent.precision(.fractionLength(0)))).font(.body.weight(.bold)).foregroundStyle(Theme.text)
                }
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                ProgressLine(value: fraction, color: icon.color, height: 8, meaning: "saved")
                Divider().padding(.vertical, 2)
                // Goals.dc.html: what it needs a month by its date, or what remains with a prompt for a date.
                if let deadline, let needed {
                    AdaptiveStack(alignment: .top) {
                        stat("Needed", "\(needed.wholeMoney(amounts.currency)) / month")
                        stat("Target date", deadline.formatted(.dateTime.month(.abbreviated).year()))
                    }
                } else {
                    AdaptiveStack(alignment: .top) {
                        stat("Remaining", remaining.wholeMoney(amounts.currency))
                        stat("Target date", "Set a date", color: Theme.accent)
                    }
                }
                if !sharing.isEmpty {
                    let account = goal.accounts?.first ?? "an account"
                    // A growth goal counts only what the account gained, so the amounts differ.
                    let same = ([goal] + sharing).contains(where: \.isGrowth) || !sharing.contains { GoalModel.countsSame(goal, $0) }
                        ? "" : " Both count the same \(amounts.current.wholeMoney(amounts.currency))."
                    SharedBalanceNote(text: "Shares \(account) with \(sharing.map(\.displayName).joined(separator: ", "))." + same)
                }
            }
        }
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2)
            }
        }
    }

    private func stat(_ label: String, _ value: String, color: Color = Theme.text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(Theme.secondary)
            Text(value).font(.body.weight(.bold)).foregroundStyle(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

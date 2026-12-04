import SwiftUI

/// Bills (Bills.dc.html): what tracked bills cost per month and year, what is due this week and later this month,
/// and recurring payments found in the ledger that can be tracked with one tap or marked not a subscription
/// (BillsNotSub.dc.html).
struct BillsView: View {
    var segment: Binding<PlanSegment>?
    @Environment(Session.self) var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @Environment(\.presentEditor) private var present
    /// Track and Not a subscription: what is in flight, the payees marked on this visit, and errors.
    @State var store = BillsStore()
    @State var attempt = 0
    /// iPadBills: the subscription in the pane. Nil shows the biggest bill.
    @State private var selected: Int?
    @State private var allFound = false

    struct Data {
        let subscriptions: [Subscription]
        let budget: BudgetMonth?
        /// Nil when the request failed.
        let suggestions: [RecurringSuggestion]?
        /// The account that pays each loan, for the loan rows' account.
        var loanPayers: [Int: (id: Int, name: String)] = [:]
        /// Payees marked not a subscription; nil when the request failed or the server predates it.
        var dismissals: [SubscriptionDismissal]?
    }

    var today: Date { Fixtures.today }
    var currency: String { session.currency }
    /// iPadBills: a list and a detail pane. The Mac keeps its single column.
    private var padWide: Bool {
        #if os(iOS)
        width == .wide
        #else
        false
        #endif
    }

    var body: some View {
        Reloader(id: "\(session.revision)|\(attempt)", source: "bills") { try await load() } content: { data in
            #if os(macOS)
            if LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.bills) {
                MacBills(page: self, data: data)
            } else {
                content(data)
            }
            #else
            content(data)
            #endif
        }
        .background(Theme.page)
        .navigationTitle(segment == nil ? "Bills" : "Plan")
        #if os(iOS)
        .rootPageTitle()
        #endif
        .routeDestinations(segment == nil)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add bill".macTitleCase, systemImage: "calendar.badge.plus") { present(.addBill) }.pageActionLabel()
            }
        }
        .alert("Couldn't track this bill", isPresented: Binding { store.trackError != nil } set: { if !$0 { store.trackError = nil } }) {
            Button("OK") {}
        } message: {
            Text(store.trackError ?? "")
        }
        .alert("Couldn't change the suggestion",
               isPresented: Binding { store.dismissError != nil } set: { if !$0 { store.dismissError = nil } }) {
            Button("OK") {}
        } message: {
            Text(store.dismissError ?? "")
        }
    }

    private func load() async throws -> Data {
        let api = session.api
        async let subscriptions = api.subscriptions()
        async let budget = optionalLoad("bills budget") { try await api.budgetMonth(BudgetModel.monthKey(Fixtures.today)) }
        async let suggestions = optionalLoad("recurring") { try await api.recurringSuggestions() }
        async let dismissals = optionalLoad("subscription dismissals") { try await api.subscriptionDismissals() }
        let loadedBudget = await budget
        return try await Data(subscriptions: subscriptions, budget: loadedBudget, suggestions: suggestions,
                              loanPayers: session.loanPayers(loadedBudget), dismissals: dismissals)
    }

    // MARK: Figures

    func active(_ data: Data) -> [Subscription] { BillsModel.active(data.subscriptions) }

    func perMonth(_ data: Data) -> Double { BillsModel.perMonth(data.subscriptions) }

    /// Every bill and loan payment due in the next 30 days, as Due this week counts them.
    func next30Days(_ data: Data) -> Double { BillsModel.next30Days(data.subscriptions, budget: data.budget, today: today) }

    func untracked(_ data: Data) -> [RecurringSuggestion] {
        BillsModel.untracked(data.suggestions ?? [], subscriptions: data.subscriptions, categories: session.categories)
    }

    func subscription(of bill: Bill, in data: Data) -> Subscription? { BillsModel.subscription(of: bill, in: data.subscriptions) }
}

// MARK: Layout

extension BillsView {

    private func content(_ data: Data) -> some View {
        let week = HomeModel.billsThisWeek(data.subscriptions, budget: data.budget, loanPayers: data.loanPayers, today: today)
        let later = BillsModel.laterThisMonth(data.subscriptions, budget: data.budget, loanPayers: data.loanPayers, today: today)
        let wide = width == .wide
        return ScrollView {
            VStack(spacing: 12) {
                if let segment { SegmentBar("Plan page", options: PlanSegment.options, selection: segment) }
                // The stacked summary on iPhone too: two 34pt figures side by side ran edge to edge.
                if wide && !padWide { summary(data) } else if !wide { portraitSummary(data) }
                if padWide {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(spacing: 12) {
                            summary(data)
                            billsCard("Due this week", week, empty: "Nothing due in the next 7 days.", data: data)
                            allBillsCard(data)
                        }
                        .frame(width: 410)
                        VStack(spacing: 12) {
                            if let bill = BillsModel.selected(data.subscriptions, id: selected) {
                                BillPane(bill: bill, monthlyTotal: perMonth(data))
                            }
                            foundCard(data)
                        }
                    }
                } else if wide {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 12) {
                            billsCard("Due this week", week, empty: "Nothing due in the next 7 days.", data: data)
                            billsCard("Later this month", later, empty: "Nothing else due this month.", data: data)
                        }
                        foundCard(data)
                    }
                } else {
                    billsCard("Due this week", week, empty: "Nothing due in the next 7 days.", data: data)
                    if !later.isEmpty { billsCard("Later this month", later, empty: "", data: data) }
                    // Every bill, so one due after this month (rent on the 1st) can still be opened.
                    allBillsCard(data)
                    foundCard(data)
                }
            }
            .padding(.horizontal, wide ? 28 : 20).padding(.top, 4).padding(.bottom, 12)
            .frame(maxWidth: wide ? 980 : .infinity)
            .frame(maxWidth: .infinity)
        }
    }

    private func summary(_ data: Data) -> some View {
        let monthly = perMonth(data)
        let count = active(data).count
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                AdaptiveStack(alignment: .top) {
                    figure("Per month", monthly.wholeMoney(currency))
                    figure("Per year", (monthly * 12).wholeMoney(currency))
                }
                Divider()
                AdaptiveStack {
                    Text("\(count) \(count == 1 ? "bill" : "bills") tracked" + loanPayments(data))
                    Spacer()
                    let next = Text(next30Days(data).money(currency, cents: !padWide)).fontWeight(.semibold).foregroundStyle(Theme.text)
                    Text("Next 30 days \(next)")
                }
                .font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(2).minimumScaleFactor(0.8)
            }
        }
    }

    /// ", 1 loan payment" on iPad landscape, whose Next 30 days total counts them.
    private func loanPayments(_ data: Data) -> String {
        let loans = BillsModel.unpaidLoans(data.budget)
        guard padWide, loans > 0 else { return "" }
        return ", \(loans) loan \(loans == 1 ? "payment" : "payments")"
    }

    /// iPadPBills: the monthly cost on its own line, the yearly cost and count below it.
    private func portraitSummary(_ data: Data) -> some View {
        let monthly = perMonth(data)
        let count = active(data).count
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                figure("Per month", monthly.wholeMoney(currency))
                AdaptiveStack {
                    let year = Text((monthly * 12).wholeMoney(currency)).fontWeight(.semibold).foregroundStyle(Theme.text)
                    Text("Per year \(year)")
                    Spacer()
                    Text("\(count) \(count == 1 ? "bill" : "bills") tracked")
                }
                Divider()
                AdaptiveStack {
                    Text("Next 30 days")
                    Spacer()
                    Text(next30Days(data).money(currency)).fontWeight(.semibold).foregroundStyle(Theme.text)
                }
            }
            .font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit()
        }
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
            Text(value).font(.largeTitle.bold()).foregroundStyle(Theme.text).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func billsCard(_ title: String, _ bills: [Bill], empty: String, data: Data) -> some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HomeCardHeader(
                    title: title, detail: bills.isEmpty ? nil : bills.reduce(0) { $0 + $1.amount }.money(currency),
                    layout: width == .compact ? .phone : .pad  // iPadPBills titles its cards at 17pt
                )
                if bills.isEmpty {
                    Text(empty).font(.footnote).foregroundStyle(Theme.secondary).padding(.top, 4)
                } else {
                    DividedRows(items: bills) { bill in
                        if let subscription = subscription(of: bill, in: data) {
                            // iPhone leaves out the chevron, so the account fits beside the date.
                            Button { open(subscription) } label: { billRow(bill, native: subscription, chevron: width != .compact) }
                                .buttonStyle(.plain).accessibilityHint(padWide ? "Shows this bill" : "Edit or delete this bill")
                        } else {
                            billRow(bill, chevron: false)
                        }
                    }
                }
            }
        }
    }

    /// iPad landscape shows the bill in the pane. Elsewhere the row opens its edit sheet.
    private func open(_ subscription: Subscription) {
        if padWide { selected = subscription.id } else { present(.editBill(subscription)) }
    }

    /// The bill's own amount, in iPad landscape only, when it is charged in another currency.
    private func nativeAmount(_ subscription: Subscription?) -> String? {
        padWide ? BillsModel.native(subscription, currency: currency) : nil
    }

    private func billRow(_ bill: Bill, native subscription: Subscription? = nil, chevron: Bool) -> some View {
        // No weekday on iPhone, so the account fits beside the date. iPad landscape's 410pt column drops it too.
        let date = bill.date.formatted(width == .compact || padWide ? .dateTime.month(.abbreviated).day()
            : .dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let due = [nativeAmount(subscription), HomeModel.dueIn(bill.date, today: today)].compactMap { $0 }
        return BillRow(
            icon: Icons.bill(name: bill.name, category: bill.category, isLoan: bill.isLoan), name: bill.name,
            detail: [date, bill.account].compactMap { $0 }.joined(separator: " \u{00B7} "),
            amount: bill.amount.money(currency), secondary: due.joined(separator: " \u{00B7} "), chevron: chevron
        )
    }

    /// iPadBills: every tracked bill, soonest first, so one due after this month (rent on the 1st) is still listed.
    private func allBillsCard(_ data: Data) -> some View {
        let bills = data.subscriptions.sorted { ($0.nextDate ?? "~") < ($1.nextDate ?? "~") }
        let current = padWide ? BillsModel.selected(data.subscriptions, id: selected)?.id : nil
        return Card(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HomeCardHeader(title: "All bills", detail: "By next date", layout: width == .compact ? .phone : .pad)
                DividedRows(items: bills) { sub in
                    let next = APIDate.parse(sub.nextDate ?? "")?.formatted(.dateTime.month(.abbreviated).day())
                    let schedule = [AddBillSheet.frequencyLabel(sub.frequency), next.map { "next \($0)" }].compactMap { $0 }
                    let detail = sub.status == "paused" ? "Paused" : schedule.joined(separator: " \u{00B7} ")
                    Button { open(sub) } label: {
                        let icon = Icons.bill(name: sub.displayName, category: sub.categoryName, isLoan: false)
                        BillRow(icon: icon, name: sub.displayName, detail: detail, amount: BillsModel.amount(sub).money(currency),
                                secondary: nativeAmount(sub), chevron: true)
                            .padding(.horizontal, 10)
                            .background(sub.id == current ? Theme.accentTint : .clear, in: RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal, -10)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(padWide && sub.id == current ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private func foundCard(_ data: Data) -> some View {
        let found = NotSubscription.rows(untracked(data), dismissed: data.dismissals ?? [], marked: store.marked)
        let notSubs = NotSubscription.items(dismissed: data.dismissals ?? [], marked: store.marked)
        if data.suggestions == nil || !found.isEmpty || !notSubs.isEmpty {
            Card(padding: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Found in your transactions").font(.headline).foregroundStyle(Theme.text)
                        Spacer()
                        // iPad landscape lists four beside the pane, with the rest a tap away.
                        if padWide && !allFound && found.count > 4 {
                            Button("\(found.count - 4) more") { allFound = true }
                                .buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        }
                    }
                    Text("Recurring payments you don't track yet").font(.subheadline).foregroundStyle(Theme.secondary)
                        .padding(.bottom, 4)
                    if data.suggestions == nil {
                        InlineError(message: "Couldn't load recurring payments") { attempt += 1 }
                    } else {
                        DividedRows(items: padWide && !allFound ? Array(found.prefix(4)) : found) { row in
                            if row.marked {
                                NotSubscriptionUndoRow(payee: row.suggestion.payee) { Task { await undoDismiss(row.suggestion.payee) } }
                            } else {
                                suggestionRow(row.suggestion)
                            }
                        }
                    }
                    if !notSubs.isEmpty {
                        Divider()
                        NavigationLink {
                            NotSubscriptionList(items: notSubs) { await restore($0) }
                        } label: {
                            HStack {
                                Text("Marked not a subscription").foregroundStyle(Theme.text)
                                Spacer()
                                Text("\(notSubs.count)").foregroundStyle(Theme.secondary).monospacedDigit()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                            }
                            .padding(.vertical, 10).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func suggestionRow(_ suggestion: RecurringSuggestion) -> some View {
        let category = session.categories.first { $0.id == suggestion.categoryId }?.displayName
        let icon = Icons.bill(name: suggestion.payee, category: category, isLoan: false)
        let amount = abs(suggestion.avgAmountDisplay ?? suggestion.avgAmount)
        let busy = store.tracking.contains(suggestion.id)
        return HStack(spacing: 14) {
            IconTile(symbol: icon.symbol, tint: icon.tint, background: icon.tint.opacity(0.14), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.payee).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                let code = suggestion.avgAmountDisplay == nil ? suggestion.currency : currency
                let cost = "\(amount.money(code)) \(BillPane.per(suggestion.frequency))"
                // The count drops off, then the cents, when the line doesn't fit beside Track and the × button, so the
                // frequency always shows.
                ViewThatFits(in: .horizontal) {
                    Text("\(cost) \u{00B7} seen \(suggestion.count) times")
                    Text(cost)
                    Text("\(amount.wholeMoney(code)) \(BillPane.per(suggestion.frequency))")
                    Text(amount.wholeMoney(code) + BillPane.shortPer(suggestion.frequency))
                }
                .lineLimit(1).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 8)
            Button { Task { await track(suggestion) } } label: {
                Group {
                    if busy { ProgressView().controlSize(.small) } else { Text("Track") }
                }
                .font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                .padding(.horizontal, 16).frame(height: 34)
                .background(Theme.accentTint, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel("Track \(suggestion.payee)")
            Button { Task { await dismiss([suggestion.payee]) } } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary)
                    .frame(width: 34, height: 34).background(Theme.fill, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not a subscription: \(suggestion.payee)")
        }
        .padding(.vertical, 9)
    }

    /// Adds the suggestion as a subscription with the payee's average amount, in its own currency.
    func track(_ suggestion: RecurringSuggestion) async {
        await store.track(suggestion, api: session.api) { await session.didSave() }
    }
}

/// A bill: its icon, name and date or schedule, with the amount and a second line on the right.
private struct BillRow: View {
    let icon: (symbol: String, tint: Color)
    let name: String
    let detail: String
    let amount: String
    let secondary: String?
    let chevron: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Spacing is set per gap, not on the stack, so the spacer adds no extra 14pt on each side and "Nov 10 · Visa
    /// Rewards" fits beside "US$16.49 · tomorrow" in iPad landscape's 410pt column (iPadBills.dc.html).
    var body: some View {
        HStack(spacing: 0) {
            IconTile(symbol: icon.symbol, tint: icon.tint, background: icon.tint.opacity(0.14), size: 34)
                .padding(.trailing, 14)
            // At accessibility sizes the amount goes under the name, so neither truncates nor splits.
            AdaptiveStack(spacing: 2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 12)
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Text(amount).font(.body.weight(.semibold)).foregroundStyle(Theme.text).monospacedDigit()
                    if let secondary { Text(secondary).font(.subheadline).foregroundStyle(Theme.secondary).monospacedDigit() }
                }
                .amountFit()
            }
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .padding(.leading, 12)
            }
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

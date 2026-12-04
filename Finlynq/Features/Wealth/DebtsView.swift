import SwiftUI

/// Debts (Debts.dc.html, MacLoan.dc.html): what is owed, when it is paid off and the projected balance, then the
/// loans and credit cards. iPhone and iPad portrait (iPadPDebts.dc.html) push a loan; iPad landscape and a wide Mac
/// window show the selected loan beside the list.
struct DebtsView: View {
    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @State private var data: DebtsData?
    @State private var error: String?
    @State private var selected: Int?
    @Environment(\.presentEditor) private var present

    /// `loan` starts the wide layout on that loan (a Mac link to a loan from another page).
    init(loan: Int? = nil) { _selected = State(initialValue: loan) }

    struct DebtsData {
        let dashboard: Dashboard
        let loans: [Loan]
        let today: Date
        /// Each loan's server schedule by loan id. A loan whose schedule failed to load is missing.
        var schedules: [Int: Amortization] = [:]
        /// The latest payment into each card account, by account id.
        var cardPayments: [Int: Transaction] = [:]
        var schedulesFailed = false

        func facts(_ loan: Loan) -> WealthModel.LoanFacts { WealthModel.facts(loan, schedule: schedules[loan.id], today: today) }

        /// Liabilities with no loan linked to them, such as credit cards.
        var cards: [Dashboard.Balance] { WealthModel.cards(dashboard.balances, loans: loans) }
        /// Loans that still have a balance.
        var active: [Loan] { loans.filter { WealthModel.remaining($0) > 0.005 } }
    }

    /// iPad landscape and a wide Mac window show the loan beside the list; narrower columns push it.
    private var isWide: Bool { width == .wide }

    var body: some View {
        LoadState(value: data, error: error, retry: reload) { data in
            if data.active.isEmpty && data.cards.isEmpty {
                EmptyState(title: "No debts", message: "Loans and credit cards you track in Finlynq show here.", symbol: "checkmark.seal")
            } else if isWide {
                wide(data)
            } else {
                ScrollView { phone(data) }
            }
        }
        .background(Theme.page)
        .navigationTitle("Debts")
        #if os(iOS)
        .rootPageTitle()
        #endif
        .navigationDestination(for: AppRoute.self) { RouteDestination(route: $0) }
        .task(id: session.revision) { await load() }
        .debugOpen("loan-new", when: data != nil) { present(.addLoan) }
        .refreshable { await load() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add loan".macTitleCase, systemImage: "creditcard.badge.plus") { present(.addLoan) }
                    .pageActionLabel().help("Add a loan")
            }
        }
    }

    // MARK: iPhone

    private func phone(_ data: DebtsData) -> some View {
        VStack(spacing: 12) {
            summaryCard(data)
            if !data.active.isEmpty {
                WealthSectionHeader(title: "Loans") { EmptyView() }
                ForEach(data.active) { loan in
                    NavigationLink(value: AppRoute.loan(loan.id)) { Card(padding: 16) { loanRow(loan, data: data) } }.buttonStyle(.plain)
                }
            }
            if !data.cards.isEmpty {
                WealthSectionHeader(title: "Credit cards") { EmptyView() }
                Card(padding: 16) {
                    DividedRows(items: data.cards) { card in
                        NavigationLink(value: AppRoute.account(card.accountId)) {
                            cardRow(card, payment: data.cardPayments[card.accountId])
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            tip(data)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private func summaryCard(_ data: DebtsData) -> some View {
        let currency = data.dashboard.displayCurrency
        let debts = WealthModel.debts(data.dashboard.balances)
        let owed = WealthModel.owed(debts).total(currency, over: debts.map(\.currency))
        let projection = WealthModel.debtProjection(data.active.map { ($0, data.schedules[$0.id]?.schedule ?? []) }, today: data.today)
        let year = Calendar(identifier: .gregorian).component(.year, from: data.today)
        let summary = WealthModel.debtSummary(data.active, schedules: data.schedules, today: data.today)
        let debtFree = summary.debtFree
        return Card(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Total owed").font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
                        Text(owed).font(.system(size: 36, weight: .bold)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer()
                    if let end = debtFree, width == .compact {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Debt-free").font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
                            Text(end.monthYear).font(.title3.weight(.bold)).foregroundStyle(Theme.positive)
                        }
                    }
                }
                // iPadPDebts.dc.html: the hero keeps its line and the payoff goes under it.
                if let end = debtFree, width != .compact {
                    Chip(text: "Debt-free in \(end.monthYear)", tint: Theme.positive, background: Theme.positiveTint)
                }
                if projection.count > 1 {
                    TimeSeriesChart(points: projection, color: Theme.spendBar, height: 110, xAxis: .nowAndYears,
                                    currency: currency, fromZero: true)
                        .accessibilityLabel("Projected total debt falling to zero by \(projection.last?.day.monthYear ?? "")")
                }
                if data.schedulesFailed { InlineError(message: "Couldn't load every loan's schedule", retry: reload) }
                let frequency = data.active.count == 1 ? data.active[0].paymentFrequency : "monthly"
                if let note = WealthModel.payoffNote(payoff: debtFree, scheduleEnd: projection.last?.day, frequency: frequency) {
                    Text(note).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Divider()
                HStack(alignment: .top) {
                    Figure(label: "Monthly", value: summary.monthly.wholeMoney(currency))
                    Figure(label: "Interest \(String(year))", value: summary.interestThisYear.wholeMoney(currency))
                    Figure(label: "Interest left", value: summary.interestLeft.wholeMoney(currency))
                }
            }
        }
    }

    private func loanRow(_ loan: Loan, data: DebtsData) -> some View {
        let facts = data.facts(loan)
        let parts = [
            WealthModel.rateText(loan), WealthModel.paymentLabel(loan, short: true),
            facts.next.flatMap { APIDate.parse($0.date) }.map { "next \($0.monthDay)" }
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile(symbol: Self.symbol(loan), tint: Theme.warning, background: Theme.warningTint, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(loan.displayName).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(parts.joined(separator: " \u{00B7} ")).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Text(WealthModel.remaining(loan).wholeMoney(loan.currency)).font(.body.weight(.semibold)).monospacedDigit()
            }
            ProgressLine(value: WealthModel.percentPaid(loan), color: Theme.spendBar, height: 6, meaning: "paid")
            HStack {
                Text("\(Int((WealthModel.percentPaid(loan) * 100).rounded()))% paid")
                Spacer()
                Text(facts.payoff.map { "Paid off \($0.monthYear)" } ?? "No payoff date")
            }
            .font(.footnote).foregroundStyle(Theme.secondary)
        }
        .contentShape(Rectangle())
    }

    private func cardRow(_ card: Dashboard.Balance, payment: Transaction?) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: "creditcard", size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                if let payment { Text(WealthModel.lastPaidText(payment)).font(.subheadline).foregroundStyle(Theme.secondary) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(abs(card.balance).wholeMoney(card.currency)).font(.body.weight(.semibold)).monospacedDigit()
                // An overpaid card (positive balance) holds a credit, not a debt.
                if WealthModel.isCredit(card) { Text("Credit").font(.subheadline).foregroundStyle(Theme.secondary) }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// "Pay $200 more a month on the car loan…" for the largest loan, when it would finish sooner.
    @ViewBuilder
    private func tip(_ data: DebtsData) -> some View {
        let owed = { (loan: Loan) in WealthModel.remaining(loan) * WealthModel.displayRate(loan) }
        if let loan = data.active.filter(WealthModel.supportsWhatIf).max(by: { owed($0) < owed($1) }),
           let result = WealthModel.whatIf(loan, extra: 200, today: data.today), result.monthsSooner > 0 {
            let extra = 200.0.wholeMoney(loan.currency)
            let months = "\(result.monthsSooner) \(result.monthsSooner == 1 ? "month" : "months")"
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "lightbulb").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 40, height: 40).background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                let lead = Text("Pay \(extra) more a month").fontWeight(.bold)
                let saved = result.interestSaved.wholeMoney(loan.currency)
                Text("\(lead) on the \(loan.displayName.lowercased()) to finish \(months) sooner and save \(saved) in interest.")
                    .font(.subheadline).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
    }

    static func symbol(_ loan: Loan) -> String {
        let text = "\(loan.type) \(loan.displayName)".lowercased()
        if text.contains("car") || text.contains("auto") || text.contains("lease") { return "car.fill" }
        if text.contains("mortgage") || text.contains("home") { return "house.fill" }
        if text.contains("student") { return "graduationcap.fill" }
        return "doc.text.fill"
    }
}

extension DebtsView {
    // MARK: iPad and Mac

    private func wide(_ data: DebtsData) -> some View {
        let current = selected ?? data.active.first?.id
        return HStack(spacing: 0) {
            ScrollView {
                #if os(iOS)
                padList(data, current: current)
                #else
                VStack(alignment: .leading, spacing: 10) {
                    sideSummary(data)
                    if !data.active.isEmpty {
                        sideHeader("Loans")
                        ForEach(data.active) { loan in
                            Button { selected = loan.id } label: { sideLoan(loan, selected: loan.id == current) }.buttonStyle(.plain)
                        }
                    }
                    if !data.cards.isEmpty {
                        sideHeader("Credit cards")
                        ForEach(data.cards) { card in
                            NavigationLink(value: AppRoute.account(card.accountId)) {
                                sideCard(card, payment: data.cardPayments[card.accountId])
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(12)
                #endif
            }
            .frame(maxWidth: Self.listWidth)
            Divider()
            Group {
                if let current {
                    // The loan picks its layout from the pane's width, not the whole column's.
                    LoanView(id: current, embedded: true).id(current).measuresLayoutWidth()
                } else {
                    EmptyState(title: "No loans", message: "Credit cards are listed on the left.", symbol: "creditcard")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// iPadDebts.dc.html draws 340pt cards inside the list's margins. The Mac list is 300pt, which leaves the loan
    /// pane the 900pt MacLoan needs (`MacDesignWidth.loan`) in a 1440pt window.
    #if os(iOS)
    private static let listWidth: CGFloat = 374
    #else
    private static let listWidth: CGFloat = 300
    #endif

    private func sideSummary(_ data: DebtsData) -> some View {
        let currency = data.dashboard.displayCurrency
        let debts = WealthModel.debts(data.dashboard.balances)
        let owed = WealthModel.owed(debts).total(currency, over: debts.map(\.currency))
        let end = WealthModel.debtSummary(data.active, schedules: data.schedules, today: data.today).debtFree
        return VStack(spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Total owed").font(.subheadline).foregroundStyle(Theme.secondary)
                    Text(owed).font(.title2.weight(.bold)).monospacedDigit()
                }
                Spacer()
                if let end {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Debt-free").font(.subheadline).foregroundStyle(Theme.secondary)
                        Text(end.monthYear).font(.subheadline.weight(.semibold))
                    }
                }
            }
            Divider()
        }
        .padding(.horizontal, 12).padding(.top, 8)
    }

    private func sideHeader(_ title: String) -> some View {
        Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.horizontal, 12).padding(.top, 6)
    }

    private func sideLoan(_ loan: Loan, selected: Bool) -> some View {
        let tint: Color = selected ? .white : Theme.text
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconTile(symbol: Self.symbol(loan), tint: selected ? .white : Theme.accent,
                         background: selected ? .white.opacity(0.2) : Theme.accentTint, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(loan.displayName).font(.subheadline.weight(.semibold))
                    Text("\(WealthModel.rateText(loan)) \u{00B7} \(WealthModel.paymentLabel(loan, short: true))")
                        .font(.footnote.weight(.medium)).opacity(0.85).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 6)
                Text(WealthModel.remaining(loan).wholeMoney(loan.currency)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .fixedSize()
            }
            ProgressLine(value: WealthModel.percentPaid(loan), color: selected ? .white : Theme.spendBar, height: 4, meaning: "paid")
                .padding(.leading, 38)
        }
        .foregroundStyle(tint)
        .padding(12)
        .background(selected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private func sideCard(_ card: Dashboard.Balance, payment: Transaction?) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: "creditcard", size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(card.name).font(.subheadline.weight(.semibold))
                if let payment {
                    Text(WealthModel.lastPaidText(payment)).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                Text(abs(card.balance).wholeMoney(card.currency)).font(.subheadline.weight(.semibold)).monospacedDigit().fixedSize()
                if WealthModel.isCredit(card) { Text("Credit").font(.footnote).foregroundStyle(Theme.secondary) }
            }
        }
        .padding(12)
        .contentShape(Rectangle())
    }

    // MARK: Loading

    private func reload() { Task { await load() } }

    private func load() async {
        let api = session.api
        do {
            async let dashboard = api.dashboard()
            async let loans = api.loans()
            var next = DebtsData(dashboard: try await dashboard, loans: try await loans, today: Fixtures.today)
            for loan in next.active {
                do {
                    next.schedules[loan.id] = try await api.loanAmortization(id: loan.id)
                } catch is CancellationError {
                    return
                } catch {
                    WealthView.log.error("amortization failed for \(loan.id): \(String(describing: error), privacy: .public)")
                    next.schedulesFailed = true
                }
            }
            next.cardPayments = await api.lastPayments(accountIds: next.cards.map(\.accountId))
            data = next
            error = nil
        } catch is CancellationError {
        } catch {
            WealthView.log.error("debts failed: \(String(describing: error), privacy: .public)")
            self.error = error.localizedDescription
        }
    }
}

#if os(iOS)
/// iPadDebts.dc.html: the list beside the loan pane. Cards for the total, each loan and each credit card, with amounts
/// in the display currency over the account's own.
extension DebtsView {
    private func padList(_ data: DebtsData, current: Int?) -> some View {
        let display = data.dashboard.displayCurrency
        return VStack(alignment: .leading, spacing: 10) {
            Card(padding: 16) { padTotal(data) }
            if !data.active.isEmpty {
                padHeader("Loans")
                ForEach(data.active) { loan in
                    Button { selected = loan.id } label: { padLoan(loan, data: data, selected: loan.id == current) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(loan.id == current ? .isSelected : [])
                }
            }
            if !data.cards.isEmpty {
                padHeader("Credit cards")
                ForEach(data.cards) { card in
                    NavigationLink(value: AppRoute.account(card.accountId)) {
                        padRow(symbol: "creditcard", name: card.name,
                               lines: [data.cardPayments[card.accountId].map(WealthModel.lastPaidText)].compactMap { $0 },
                               amounts: [card.convertedBalance.wholeMoney(display),
                                         card.currency == display ? nil : MoneyText.format(card.balance, currency: card.currency),
                                         WealthModel.isCredit(card) ? "Credit" : nil].compactMap { $0 },
                               selected: false)
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, 20).padding(.trailing, 14).padding(.vertical, 8)
    }

    private func padTotal(_ data: DebtsData) -> some View {
        let currency = data.dashboard.displayCurrency
        let debts = WealthModel.debts(data.dashboard.balances)
        let owed = WealthModel.owed(debts).total(currency, over: debts.map(\.currency))
        return HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Total owed").font(.subheadline).foregroundStyle(Theme.secondary)
                Text(owed).font(.title.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 8)
            if let end = WealthModel.debtSummary(data.active, schedules: data.schedules, today: data.today).debtFree {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Debt-free").font(.subheadline).foregroundStyle(Theme.secondary)
                    Text(end.monthYear).font(.body.weight(.semibold))
                }
            }
        }
    }

    private func padHeader(_ title: String) -> some View {
        Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.horizontal, 4).padding(.top, 6)
    }

    /// "5.9% · Jun 2030" over "US$352 a month", so neither wraps in the 340pt card.
    private func padLoan(_ loan: Loan, data: DebtsData, selected: Bool) -> some View {
        let display = data.dashboard.displayCurrency
        let payoff = data.facts(loan).payoff.map(\.monthYear)
        let payment = WealthModel.monthlyText(loan)
        let owed = WealthModel.remaining(loan)
        return VStack(alignment: .leading, spacing: 10) {
            padRow(symbol: Self.symbol(loan), name: loan.displayName,
                   lines: [[WealthModel.rateText(loan), payoff].compactMap { $0 }.joined(separator: " \u{00B7} "), payment],
                   amounts: [(-owed * WealthModel.displayRate(loan)).wholeMoney(display),
                             loan.currency == display ? nil : owed.money(loan.currency)].compactMap { $0 },
                   selected: selected)
            ProgressLine(value: WealthModel.percentPaid(loan), color: selected ? .white : Theme.spendBar, height: 4, meaning: "paid")
        }
        .padding(14)
        .background(selected ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .contentShape(Rectangle())
    }

    /// `amounts` is the display-currency amount, then the account's own when it differs.
    private func padRow(symbol: String, name: String, lines: [String], amounts: [String], selected: Bool) -> some View {
        let secondary: Color = selected ? .white.opacity(0.85) : Theme.secondary
        return HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: symbol, tint: selected ? .white : Theme.accent,
                     background: selected ? .white.opacity(0.2) : Theme.accentTint, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.body.weight(.semibold)).foregroundStyle(selected ? .white : Theme.text)
                ForEach(lines, id: \.self) { Text($0).font(.footnote).foregroundStyle(secondary) }
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 1) {
                ForEach(Array(amounts.enumerated()), id: \.offset) { index, text in
                    Text(text).font(index == 0 ? .body.weight(.semibold) : .footnote)
                        .foregroundStyle(index == 0 ? (selected ? .white : Theme.text) : secondary)
                }
            }
            .monospacedDigit().fixedSize()
        }
    }
}
#endif

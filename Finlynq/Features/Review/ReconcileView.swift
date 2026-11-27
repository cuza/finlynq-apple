import SwiftUI

#if os(macOS)
struct ReconcileView: View {
    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    /// The toolbar's search, which filters both panes.
    @State private var search = ""
    @State private var model = ReconcileModel()
    @State private var picking = false
    /// The row the arrow keys are on, in either pane. Space checks or unchecks it.
    @State private var cursor: Cursor?
    @FocusState private var keyboardFocus: Bool
    private let today = Fixtures.today

    private var account: Account? { session.accounts.first { $0.id == model.accountId } }
    private var currency: String? { account?.currency }

    var body: some View {
        VStack(spacing: 0) {
            content
            footer
        }
        .background(Theme.page)
        .navigationTitle("Review imports")
        // The title is drawn in the toolbar item, before the popups, as in the design. A narrow window keeps the
        // system title and puts the popups above the panes.
        .toolbar(removing: popupsInBar ? .title : nil)
        .toolbar { toolbar }
        .task(id: "\(model.accountId ?? 0)|\(model.window.rawValue)") { await model.load(session, today: today) }
        .importsDroppedStatements()
        .sheet(isPresented: $picking) {
            ReviewCategoryPicker(amount: model.selectedBank.first?.amount ?? 0, selected: nil) { id in
                picking = false
                Task { await model.addAsNew(session, categoryId: id, today: today) }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // MacReview.dc.html: the account and date popups sit after the title; Approve all sits on the right.
        if popupsInBar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 8) {
                    Text("Review imports").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text).padding(.trailing, 8)
                        .accessibilityAddTraits(.isHeader)
                    popups
                }
                .fixedSize()
            }
            .sharedBackgroundHidden()
        }
        if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
        ToolbarItem(placement: .primaryAction) {
            Button { Task { await model.approveAllSuggested(session, today: today) } } label: {
                Label("Approve all suggested (\(model.snapshot?.suggestions.count ?? 0))", systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairline))
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .help("Link every suggested match (Shift-Command-A)")
            .disabled((model.snapshot?.suggestions.isEmpty ?? true) || model.isWorking)
        }
        .sharedBackgroundHidden()
        // Filters both panes, on this page only. It is the last item (the Mac search rule).
        ToolbarItem(placement: .primaryAction) { MacSearchField(text: $search, prompt: "Search rows") }
            .sharedBackgroundHidden()
    }

    /// The toolbar holds the title and popups from about 640pt; a narrower column hides that item.
    private var popupsInBar: Bool { (column ?? .infinity) >= MacDesignWidth.reviewToolbar }

    /// The account and date popups.
    @ViewBuilder
    private var popups: some View {
        Menu {
            Picker("Account", selection: $model.accountId) {
                ForEach(session.accounts.filter { !$0.archived && !$0.isInvestment }) { Text($0.displayName).tag(Optional($0.id)) }
            }
        } label: {
            ReconcilePopup(symbol: "building.columns", text: account?.displayName ?? "Account")
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .accessibilityLabel("Account: \(account?.displayName ?? "none")")
        Menu {
            Picker("Dates", selection: $model.window) {
                ForEach(ReconcileModel.Window.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } label: {
            ReconcilePopup(symbol: "calendar", text: rangeLabel.text, detail: rangeLabel.detail)
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
    }

    /// "Oct 10 to Nov 8" and "· 30 days".
    private var rangeLabel: (text: String, detail: String?) {
        guard let start = model.dateMin(today: today) else { return ("All dates", nil) }
        return ("\(reviewDay(start)) to \(reviewDay(APIDate.string(today)))", "· \(model.window.label)")
    }

    @ViewBuilder
    private var content: some View {
        if let message = model.loadError {
            ContentUnavailableView {
                Label("Couldn't load the bank rows", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await model.load(session, today: today) } }
            }
        } else if model.snapshot == nil {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                if !popupsInBar { HStack(spacing: 8) { popups; Spacer() } }
                if !model.staged.isEmpty { stagedBanner }
                // MacReview sets the panes side by side; a narrower window stacks them, as each needs about 550pt.
                Group {
                    if LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.review) {
                        HStack(alignment: .top, spacing: 16) { bankPane; ledgerPane }
                    } else {
                        VStack(spacing: 12) { bankPane; ledgerPane }
                    }
                }
                .focusable()
                .focused($keyboardFocus)
                .focusEffectDisabled()
                // Key presses, not onMoveCommand, which the panes' scroll views took for scrolling.
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                    move(press.key)
                    return .handled
                }
                .onKeyPress(.space) { toggleCursor(); return .handled }
                if let message = model.error {
                    Text(message).foregroundStyle(Theme.negative).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !model.bankSelection.isEmpty || !model.ledgerSelection.isEmpty { actionBar }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)
        }
    }

    private func matches(_ text: String?) -> Bool { search.isEmpty || (text ?? "").localizedCaseInsensitiveContains(search) }

    // MARK: Panes

    private var stagedBanner: some View {
        HStack(spacing: 12) {
            IconTile(symbol: "tray.and.arrow.down", size: 32)
            Text("\(model.staged.count) imported row\(model.staged.count == 1 ? " isn't" : "s aren't") in the bank ledger yet.")
                .fontWeight(.semibold)
            Spacer()
            Button("Load into bank rows") { Task { await model.loadStaged(session, today: today) } }
                .disabled(model.isWorking)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var bankPane: some View {
        let rows = bankVisible
        let uploaded = model.snapshot?.bankTransactions.values.compactMap(\.firstSeenAt).max().flatMap { APIDate.parse($0) }
        let statement = account.map { name in
            "\(name.displayName) statement" + (uploaded.map { ", uploaded \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "")
        }
        let subtitle = [statement, "\(rows.count) rows"].compactMap(\.self).joined(separator: " · ")
        let allSelected = !rows.isEmpty && rows.allSatisfy { model.bankSelection.contains($0.id) }
        return ReconcilePane(
            title: "Bank rows", symbol: "doc.text", subtitle: subtitle, selected: model.bankSelection.count,
            columns: ("Description", "Status"), allSelected: allSelected,
            onSelectAll: { model.bankSelection = $0 ? Set(rows.map(\.id)) : [] },
            rows: {
                ForEach(rows, id: \.id) { row in
                    let isSelected = model.bankSelection.contains(row.id)
                    ReconcilePaneRow(
                        isSelected: isSelected, date: row.date, amount: row.amount, currency: row.currency,
                        status: model.status(bank: row.id), label: "Select \(row.payee ?? "row"), \(reviewDay(row.date))",
                        isCursor: keyboardFocus && cursor == .bank(row.id),
                        onToggle: { click(.bank(row.id)) },
                        description: {
                            Text(row.payee ?? "").font(.system(size: 12, design: .monospaced))
                                .fontWeight(isSelected ? .semibold : .regular).lineLimit(2)
                        }
                    )
                }
            }
        )
    }

    private var ledgerPane: some View {
        let rows = ledgerVisible
        let subtitle = [account.map { "\($0.displayName), same dates" }, "\(rows.count) transactions"]
            .compactMap(\.self).joined(separator: " · ")
        let bankTotal = model.selectedBank.reduce(0) { $0 + $1.amount }
        let allSelected = !rows.isEmpty && rows.allSatisfy { model.ledgerSelection.contains($0.id) }
        return ReconcilePane(
            title: "Finlynq transactions", symbol: "arrow.left.arrow.right", subtitle: subtitle, selected: model.ledgerSelection.count,
            columns: ("Payee · category", "Status"), allSelected: allSelected,
            onSelectAll: { model.ledgerSelection = $0 ? Set(rows.map(\.id)) : [] },
            rows: {
                ForEach(rows, id: \.id) { row in
                    let isSelected = model.ledgerSelection.contains(row.id)
                    ReconcilePaneRow(
                        isSelected: isSelected, date: row.date, amount: row.amount, currency: row.currency,
                        status: model.status(ledger: row.id), label: "Select \(row.payee ?? "transaction"), \(reviewDay(row.date))",
                        isCursor: keyboardFocus && cursor == .ledger(row.id),
                        onToggle: { click(.ledger(row.id)) },
                        description: {
                            VStack(alignment: .leading, spacing: 0) {
                                (Text(row.payee ?? "No payee").fontWeight(.medium)
                                    + Text(row.categoryName.map { " · \($0)" } ?? "").foregroundStyle(Theme.secondary))
                                    .lineLimit(2)
                                if isSelected, model.selectedBank.count > 1, abs(bankTotal - row.amount) < 0.005 {
                                    Text("Best match for the \(model.selectedBank.count) selected rows")
                                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    )
                }
            }
        )
    }

    /// "1 bank row", "2 bank rows".
    private func plural(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }

    private func toggle<T: Hashable>(_ set: inout Set<T>, _ value: T) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }

    // MARK: Selection actions

    private var actionBar: some View {
        let banks = model.selectedBank
        let ledger = model.selectedLedger
        let bankTotal = banks.reduce(0) { $0 + $1.amount }
        let ledgerTotal = ledger.reduce(0) { $0 + $1.amount }
        let difference = ledgerTotal - bankTotal
        var summary = Text("\(plural(banks.count, "bank row")), \(reviewMoney(bankTotal, currency)) · ")
            + Text("\(plural(ledger.count, "transaction")), \(reviewMoney(ledgerTotal, currency))")
        if !banks.isEmpty, !ledger.isEmpty {
            summary = summary + Text(" · ") + (abs(difference) < 0.005
                ? Text("No difference").foregroundStyle(Theme.positive)
                : Text("\(reviewMoney(difference, currency)) difference").foregroundStyle(Theme.warning))
        }
        let addable = model.selectedUnlinked
        let needsCategory = addable.contains { $0.suggestedCategoryId == nil }
        return HStack(spacing: 12) {
            IconTile(symbol: "link", size: 32)
            VStack(alignment: .leading, spacing: 1) {
                summary.fontWeight(.semibold)
                if let reason = model.selectionReason { Text(reason).font(.system(size: 12)).foregroundStyle(Theme.secondary) }
            }
            Spacer()
            Button { model.clearSelection() } label: {
                Image(systemName: "xmark").foregroundStyle(Theme.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Clear selection (Esc)")
            .accessibilityLabel("Clear selection")
            barButton("Ignore") { model.ignoreSelection() }.disabled(banks.isEmpty)
            barButton("Add as new") {
                if needsCategory { picking = true } else { Task { await model.addAsNew(session, categoryId: nil, today: today) } }
            }
            .disabled(addable.isEmpty || !ledger.isEmpty)
            .help(addable.count < banks.count ? "Linked bank rows are left out" : "Book the selected bank rows as new transactions")
            Button { Task { await model.link(session, today: today) } } label: {
                Text("Link \(plural(banks.count, "bank row")) to \(plural(ledger.count, "transaction"))")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("l")
            .help("Link (Command-L)")
            .disabled(banks.isEmpty || ledger.isEmpty)
            .opacity(banks.isEmpty || ledger.isEmpty ? 0.45 : 1)
        }
        .disabled(model.isWorking)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.accent.opacity(0.2)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for the selected rows")
    }

    private func barButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                .padding(.horizontal, 12).frame(height: 30)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.hairline))
        }
        .buttonStyle(.plain)
    }
}

extension ReconcileView {
    // MARK: Keyboard

    enum Cursor: Hashable { case bank(String), ledger(Int) }

    private var bankVisible: [ReconcileSnapshot.Bank] { model.bankRows.filter { matches($0.payee) } }
    private var ledgerVisible: [ReconcileSnapshot.Ledger] {
        model.ledgerRows.filter { matches($0.payee) || matches($0.categoryName) }
    }

    /// A click checks the row and puts the arrow keys on it.
    private func click(_ row: Cursor) {
        cursor = row
        keyboardFocus = true
        toggleCursor()
    }

    private func toggleCursor() {
        switch cursor {
        case .bank(let id): toggle(&model.bankSelection, id)
        case .ledger(let id): toggle(&model.ledgerSelection, id)
        case nil: break
        }
    }

    /// Up and down move within a pane; left and right go to the first row of the bank or Finlynq pane.
    private func move(_ key: KeyEquivalent) {
        let banks = bankVisible.map { Cursor.bank($0.id) }
        let ledger = ledgerVisible.map { Cursor.ledger($0.id) }
        let list: [Cursor]
        if case .ledger = cursor { list = ledger } else { list = banks }
        switch key {
        case .leftArrow: cursor = banks.first ?? cursor
        case .rightArrow: cursor = ledger.first ?? cursor
        default:
            guard !list.isEmpty else { return }
            let index = cursor.flatMap { list.firstIndex(of: $0) }
            cursor = list[index.map { key == .upArrow ? max($0 - 1, 0) : min($0 + 1, list.count - 1) } ?? 0]
        }
    }

    // MARK: Footer

    /// One line in a wide window. A narrower one moves the counts to a second line, then the date to a line of its
    /// own, so no amount is cut.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                balanceLine(dated: true)
                Spacer()
                counts
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) { balanceLine(dated: true) }
                counts
            }
            VStack(alignment: .leading, spacing: 2) {
                balanceLines
                counts
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 20).padding(.vertical, 8).frame(minHeight: 36)
        .background(Theme.toolbar)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private var counts: some View {
        Text(model.countsLine).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize()
    }

    /// The balance check on two lines: the date, then the two sides and the badge.
    @ViewBuilder
    private var balanceLines: some View {
        if let balance = model.balance, let date = balance.latestAnchor?.statementDate ?? balance.latestAnchor?.date {
            Text("Balance on \(reviewDay(date))").foregroundStyle(Theme.secondary).fixedSize()
        }
        HStack(spacing: 10) { balanceLine(dated: false) }
    }

    @ViewBuilder
    private func balanceLine(dated: Bool) -> some View {
        Group {
            if let balance = model.balance {
                if dated, let date = balance.latestAnchor?.statementDate ?? balance.latestAnchor?.date {
                    Text("Balance on \(reviewDay(date))").foregroundStyle(Theme.secondary)
                }
                if let bank = balance.bankSideLatest {
                    Text("Bank ") + Text(bank.money(balance.currency ?? currency)).fontWeight(.bold)
                    Text("·").foregroundStyle(Theme.secondary.opacity(0.7))
                }
                if let ledger = balance.systemSideLatest {
                    Text("Finlynq ") + Text(ledger.money(balance.currency ?? currency)).fontWeight(.bold)
                }
                switch balance.status {
                case "balanced":
                    Text("·").foregroundStyle(Theme.secondary.opacity(0.7))
                    ReviewBadge(text: "Balanced", symbol: "checkmark", tint: Theme.positive, background: Theme.positiveTint)
                case "mismatch":
                    Text("·").foregroundStyle(Theme.secondary.opacity(0.7))
                    let delta = (balance.delta ?? 0).money(balance.currency ?? currency)
                    ReviewBadge(text: "Off by \(delta)", tint: Theme.warning, background: Theme.warningTint)
                default:
                    Text("· No bank balance yet").foregroundStyle(Theme.secondary)
                }
            }
        }
        .fixedSize()
    }
}
#endif

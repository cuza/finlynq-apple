import SwiftUI

/// iPadBills' detail pane: the selected bill's cost, schedule and recent payments, with Edit, Pause and Delete.
struct BillPane: View {
    let bill: Subscription
    /// What every active bill costs a month, in the display currency, for the share figure.
    let monthlyTotal: Double
    @Environment(Session.self) private var session
    @Environment(\.presentEditor) private var present
    @State private var history: [Transaction]?
    @State private var historyFailed = false
    @State private var attempt = 0
    @State private var busy = false
    @State private var error: String?
    @State private var confirmDelete = false

    private var currency: String { session.currency }
    private var display: Double { BillsModel.amount(bill) }
    private var paused: Bool { bill.status == "paused" }
    private var next: Date? { APIDate.parse(bill.nextDate ?? "") }

    var body: some View {
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                header
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(display.wholeMoney(currency)).font(.system(size: 34, weight: .bold)).monospacedDigit()
                        .foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                    Text([native, Self.per(bill.frequency)].compactMap { $0 }.joined(separator: " "))
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                }
                stats
                Text("Last paid").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.top, 4)
                payments
                if let error { Text(error).font(.footnote).foregroundStyle(Theme.negative) }
                actions
            }
        }
        .task(id: "\(bill.id)|\(session.revision)|\(attempt)") { await loadHistory() }
        .confirmationDialog("Delete this bill?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text("Finlynq stops tracking it. Past transactions stay.")
        }
    }

    /// The bill's own amount when it is charged in another currency than the display one.
    private var native: String? { BillsModel.native(bill, currency: currency) }

    private var header: some View {
        let icon = Icons.bill(name: bill.displayName, category: bill.categoryName, isLoan: false)
        let detail = [bill.categoryName, bill.accountName.map { "from \($0)" }].compactMap { $0 }.joined(separator: " \u{00B7} ")
        return HStack(spacing: 12) {
            IconTile(symbol: icon.symbol, tint: icon.tint, background: icon.tint.opacity(0.14), size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(bill.displayName).font(.title3.weight(.bold)).foregroundStyle(Theme.text).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            Button("Edit") { present(.editBill(bill)) }
                .font(.body.weight(.medium)).foregroundStyle(Theme.accent)
                .padding(.horizontal, 18).frame(height: 44)
                .overlay(Capsule().strokeBorder(Theme.hairline))
                .buttonStyle(.plain)
        }
    }

    private var stats: some View {
        let share = monthlyTotal > 0 && !paused ? BudgetModel.perMonth(display, frequency: bill.frequency) / monthlyTotal : nil
        return HStack(alignment: .top, spacing: 10) {
            stat("Next", paused ? "Paused" : next?.formatted(.dateTime.month(.abbreviated).day()) ?? "None",
                 paused ? nil : next.map { HomeModel.dueIn($0, today: Fixtures.today) })
            stat("Repeats", AddBillSheet.frequencyLabel(bill.frequency), repeatsOn)
            stat("Share", share.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "None", "of bills a month")
        }
    }

    /// "on the 1st" for a monthly bill, "on Mondays" for a weekly one.
    private var repeatsOn: String? {
        guard let next else { return nil }
        let day = Calendar.current.component(.day, from: next)
        switch bill.frequency {
        case "monthly": return "on the \(day)\(Self.ordinalSuffix(day))"
        case "weekly", "biweekly": return "on \(next.formatted(.dateTime.weekday(.wide)))s"
        default: return nil
        }
    }

    private static func ordinalSuffix(_ day: Int) -> String {
        if (11...13).contains(day % 100) { return "th" }
        switch day % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    private func stat(_ label: String, _ value: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.subheadline).foregroundStyle(Theme.secondary)
            Text(value).font(.headline).foregroundStyle(Theme.text).monospacedDigit().lineLimit(1)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var payments: some View {
        if historyFailed {
            InlineError(message: "Couldn't load payments") { attempt += 1 }
        } else if let history {
            if history.isEmpty {
                Text("No payments to \(bill.displayName) found yet.").font(.subheadline).foregroundStyle(Theme.secondary)
            } else {
                DividedRows(items: history) { payment in
                    HStack {
                        Text(payment.day.formatted(.dateTime.month(.abbreviated).day().year())).foregroundStyle(Theme.text)
                        Spacer()
                        Text(paid(payment)).foregroundStyle(Theme.secondary).monospacedDigit()
                    }
                    .font(.subheadline).padding(.vertical, 8)
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    /// "₹173,752 · US$1,850.00": the payment in the display currency at the bill's rate, then as charged.
    private func paid(_ payment: Transaction) -> String {
        let amount = abs(payment.amount)
        let charged = amount.money(payment.currency)
        guard payment.currency != currency, payment.currency == bill.currency, bill.amount != 0 else { return charged }
        return "\((amount * display / bill.amount).wholeMoney(currency)) \u{00B7} \(charged)"
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button(paused ? "Resume" : "Pause") { Task { await setPaused(!paused) } }
                .font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 44).background(Theme.accentTint, in: Capsule())
            Button("Delete bill") { confirmDelete = true }
                .font(.body.weight(.semibold)).foregroundStyle(Theme.negative)
                .frame(maxWidth: .infinity, minHeight: 44).overlay(Capsule().strokeBorder(Theme.hairline))
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .padding(.top, 2)
    }

    // MARK: Loading and writes

    /// The bill's three latest payments: outgoing rows with its name as the payee, newest first.
    private func loadHistory() async {
        historyFailed = false
        do {
            let page = try await session.api.transactions(TransactionQuery(search: bill.displayName, accountId: bill.accountId, limit: 50))
            let name = bill.displayName.lowercased()
            history = Array(page.data.filter { $0.amount < 0 && $0.payee?.lowercased() == name }
                .sorted { $0.date > $1.date }.prefix(3))
        } catch is CancellationError {
        } catch {
            historyFailed = true
        }
    }

    private func setPaused(_ pause: Bool) async {
        busy = true
        defer { busy = false }
        do {
            try await session.api.updateSubscription(id: bill.id, BillsModel.pauseInput(bill, paused: pause))
            await session.didSave()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func delete() async {
        busy = true
        defer { busy = false }
        do {
            try await session.api.deleteSubscription(id: bill.id)
            await session.didSave()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// "/mo" after an amount where "a month" doesn't fit.
    static func shortPer(_ frequency: String) -> String {
        switch frequency {
        case "weekly": "/wk"
        case "monthly": "/mo"
        case "quarterly": "/qtr"
        case "annual", "yearly": "/yr"
        default: " " + per(frequency)
        }
    }

    /// "a month" after a monthly bill's own amount.
    static func per(_ frequency: String) -> String {
        switch frequency {
        case "weekly": "a week"
        case "monthly": "a month"
        case "annual", "yearly": "a year"
        default: AddBillSheet.frequencyLabel(frequency).lowercased()
        }
    }
}

extension APIClient {
    /// PUT on the collection with `id` in the body, as the other collection routes take it.
    func updateSubscription(id: Int, _ input: SubscriptionInput) async throws {
        try await send("PUT", "/api/subscriptions", body: SubscriptionUpdateBody(id: id, input: input))
    }

    func deleteSubscription(id: Int) async throws {
        try await send("DELETE", "/api/subscriptions", query: ["id": String(id)])
    }
}

/// A subscription's fields with its `id` beside them, flat in one object.
private struct SubscriptionUpdateBody: Encodable {
    let id: Int
    let input: SubscriptionInput

    private enum CodingKeys: String, CodingKey { case id }

    func encode(to encoder: Encoder) throws {
        try input.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
    }
}

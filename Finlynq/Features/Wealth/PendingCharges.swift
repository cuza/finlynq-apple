import SwiftUI

/// The account's pending card charges at the top of its transactions (iPadAccountPending.dc.html): charges the bank
/// feed saw that the bank hasn't posted, so they are not in the balance. `.phone` matches the iPhone day groups,
/// `.wide` the iPad transactions card. Nothing shows without any.
struct PendingChargesGroup: View {
    enum Style { case phone, wide }

    let charges: [PendingCharge]
    let currency: String
    let today: Date
    var style = Style.phone

    var body: some View {
        if !charges.isEmpty {
            let header = HStack {
                Text("Pending \u{00B7} not in the balance").accessibilityAddTraits(.isHeader)
                Spacer()
                Text(MoneyText.format(charges.reduce(0) { $0 + $1.amount }, currency: currency)).monospacedDigit()
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            if style == .wide {
                VStack(spacing: 0) {
                    header.padding(.horizontal, 18).frame(height: 34)
                        .background(Theme.page.opacity(0.6))
                        .overlay(alignment: .top) { Divider() }
                    ForEach(Array(charges.enumerated()), id: \.element.id) { index, charge in
                        if index > 0 { Divider().padding(.leading, 18) }
                        row(charge).padding(.horizontal, 18).padding(.vertical, 11)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    header.padding(.horizontal, 4).padding(.top, 6)
                    VStack(spacing: 0) {
                        ForEach(Array(charges.enumerated()), id: \.element.id) { index, charge in
                            if index > 0 { Divider() }
                            row(charge).padding(.vertical, 11)
                        }
                    }
                    .padding(.horizontal, 16)
                    .listCard()
                }
            }
        }
    }

    private func row(_ charge: PendingCharge) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: "clock", tint: Theme.secondary, background: Theme.fill)
            VStack(alignment: .leading, spacing: 2) {
                Text(charge.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text("\(Self.dayName(charge.day, today: today)) \u{00B7} waiting for the bank to post it")
                    .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            RowAmount(amount: charge.amount, currency: charge.currency, color: Theme.secondary)
            // Keeps the amounts in line with the posted rows' amounts, which have a chevron after them.
            if style == .wide { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).hidden() }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Today", "Yesterday" or "Nov 7".
    static func dayName(_ day: Date, today: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        if calendar.isDate(day, inSameDayAs: today) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return day.monthDay
    }

    /// "SimpleFIN · synced 12 minutes ago", from the newest sync time the charges carry.
    static func syncLine(_ charges: [PendingCharge]) -> String {
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let synced = charges.compactMap { $0.syncedAt.flatMap { try? style.parse($0) } }.max()
        return "SimpleFIN" + (synced.map { " \u{00B7} synced " + $0.formatted(.relative(presentation: .named)) } ?? "")
    }
}

#if os(macOS)
/// MacAccount.dc.html: the Pending section's header inside the transactions table, a note that its rows are not in
/// the balance and when the feed last synced.
struct MacPendingHeader: View {
    let charges: [PendingCharge]

    var body: some View {
        HStack(spacing: 8) {
            Text("Pending").fontWeight(.semibold).foregroundStyle(Theme.text)
            Text("Not posted by your bank yet, so not in this balance. A reversed hold just disappears.")
                .foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer()
            Text(PendingChargesGroup.syncLine(charges)).foregroundStyle(Theme.secondary).lineLimit(1)
        }
    }
}

extension PendingCharge {
    /// The charge as a table row, so it can sit in the same Table as the posted rows. Pending rows get negative ids,
    /// which never match a real transaction, and the columns draw negative ids as pending.
    func tableRow(index: Int) -> Transaction {
        Transaction(
            id: -(index + 1), date: date, accountId: accountId, accountName: nil, accountAlias: nil, categoryId: nil,
            categoryName: nil, categoryType: nil, currency: currency, amount: amount, quantity: nil, portfolioHoldingId: nil,
            portfolioHolding: nil, payee: title, note: nil, tags: nil, linkId: nil, kind: nil
        )
    }
}
#endif

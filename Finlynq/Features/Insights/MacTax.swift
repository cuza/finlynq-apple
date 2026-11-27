#if os(macOS)
import SwiftUI

/// MacTax.dc.html: the year and Export CSV in the toolbar, four totals, the realized gains split into long and short
/// term over a sortable table of the sales, and the dividends.
struct MacTax: View {
    let page: TaxView
    let data: TaxView.Data
    @Environment(Session.self) private var session
    @State private var sortOrder = [KeyPathComparator(\RealizedGains.Row.closeDate, order: .reverse)]
    @State private var selection: Int?
    @State private var exporting: CSVExport?
    /// Rates into the display currency, for the realized gain in it.
    @State private var rates: [String: Double] = [:]

    private var currency: String { page.currency(data) }
    private var sales: [RealizedGains.Row] { data.gains?.rows ?? [] }
    private var long: Double { sales.filter(\.isLong).reduce(0) { $0 + $1.realizedGain } }
    private var short: Double { sales.filter { !$0.isLong }.reduce(0) { $0 + $1.realizedGain } }
    /// The accounts the year's sales and dividends came from, for the subtitle and the empty dividends text.
    private var accounts: [String] {
        let names = sales.compactMap(\.accountName) + (data.dividends?.rows ?? []).compactMap(\.accountName)
        return Array(Set(names)).sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(subtitle).foregroundStyle(Theme.secondary)
                totals
                gainsCard
                dividendsCard
                Text("Gains use simple average cost basis. Short term means held 365 days or less. Check figures with your tax forms.")
                    .font(.callout).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .task(id: session.currency) {
            rates = await optionalLoad("exchange rates") { try await session.api.fxRates(target: session.currency) } ?? [:]
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("Tax year", selection: page.$year) {
                    ForEach(page.yearOptions, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Export \(String(page.year)) CSV", systemImage: "square.and.arrow.up") { exporting = page.export(data) }
                    .labelStyle(.titleAndIcon)
                    .fileExporter(
                        isPresented: Binding { exporting != nil } set: { if !$0 { exporting = nil } },
                        document: exporting.map { CSVFile(text: $0.text) }, contentType: .commaSeparatedText,
                        defaultFilename: exporting?.name
                    ) { _ in exporting = nil }
            }
        }
    }

    /// "2026 so far, through Nov 9 · Brokerage · amounts in USD".
    private var subtitle: String {
        let year = page.year == page.thisYear
            ? "\(String(page.year)) so far, through \(Fixtures.today.formatted(.dateTime.month(.abbreviated).day()))"
            : String(page.year)
        let codes = page.currencies(data)
        let amounts = "amounts in " + (codes.isEmpty ? session.currency : ListFormatter.localizedString(byJoining: codes))
        return ([year] + accounts + [amounts]).joined(separator: " \u{00B7} ")
    }

    // MARK: Totals

    private var totals: some View {
        let gain = data.gains?.totals.realizedGain ?? 0
        let count = "\(sales.count) \(sales.count == 1 ? "sale" : "sales")"
        let converted = rates[currency].flatMap { rate in
            currency == session.currency ? nil : (gain * rate).total(session.currency, over: [currency]) + " in \(session.currency)"
        }
        let dividends = data.dividends?.totals.amount ?? 0
        let payments = data.dividends?.rows?.filter { $0.isWithholding != true }.count ?? 0
        return HStack(spacing: 12) {
            MacKPI(label: "Realized gains", value: signed(gain), color: tint(gain),
                   detail: ([count] + [converted].compactMap { $0 }).joined(separator: " \u{00B7} "))
            MacKPI(label: "Dividends", value: MoneyText.format(dividends, currency: currency),
                   color: dividends > 0 ? Theme.positive : Theme.text,
                   detail: payments == 0 ? "None in \(String(page.year))" : "\(payments) \(payments == 1 ? "payment" : "payments")")
            MacKPI(label: "Short term", value: signed(short), color: tint(short), detail: "Held 365 days or less")
            MacKPI(label: "Long term", value: signed(long), color: tint(long), detail: "Held more than a year")
        }
    }

    private func signed(_ amount: Double) -> String {
        MoneyText.format(amount, currency: currency, signed: amount != 0)
    }

    private func tint(_ amount: Double) -> Color { amount > 0 ? Theme.positive : amount < 0 ? Theme.negative : Theme.text }

    // MARK: Realized gains

    private var gainsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Realized gains").fontWeight(.bold)
                    Spacer()
                    Text("\(sales.count) \(sales.count == 1 ? "sale" : "sales")").foregroundStyle(Theme.secondary)
                }
                if data.gains == nil {
                    InlineError(message: "Couldn't load realized gains") { page.attempt += 1 }
                } else if !sales.isEmpty {
                    CategoryBar(segments: [.init(id: "long", label: "Long term", amount: max(long, 0), color: Theme.accent),
                                           .init(id: "short", label: "Short term", amount: max(short, 0), color: Theme.spendBar)],
                                total: max(long, 0) + max(short, 0), height: 8)
                    HStack(spacing: 20) { swatch("Long term", long, Theme.accent); swatch("Short term", short, Theme.spendBar) }
                } else {
                    Text("No sales in \(String(page.year)).").foregroundStyle(Theme.secondary)
                }
            }
            .padding(16)
            if !sales.isEmpty {
                table
                Divider()
                totalRow.padding(.horizontal, 16).frame(height: 36)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private func swatch(_ label: String, _ amount: Double, _ color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(label)
            Text(signed(amount)).fontWeight(.semibold).foregroundStyle(tint(amount)).monospacedDigit()
        }
    }

    private var table: some View {
        let rows = sales.sorted(using: sortOrder)
        return Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Sold", value: \.closeDate) { row in
                Text(APIDate.parse(row.closeDate)?.formatted(.dateTime.month(.abbreviated).day()) ?? row.closeDate)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Holding", value: \.name) { row in Text(row.name).fontWeight(.semibold).lineLimit(1) }
            TableColumn("Shares", value: \.qtyClosed) { row in
                Text(row.qtyClosed.formatted(.number.precision(.fractionLength(0...4)))).monospacedDigit()
            }
            .width(min: 50, ideal: 70).alignment(.numeric)
            TableColumn("Held", value: \.held) { row in Text(row.daysHeld.map { "\($0) days" } ?? "").monospacedDigit() }
                .width(min: 70, ideal: 90).alignment(.numeric)
            TableColumn("Term", value: \.termOrder) { row in
                Chip(text: row.isLong ? "Long" : "Short", tint: row.isLong ? Theme.accent : Theme.warning,
                     background: row.isLong ? Theme.accentTint : Theme.warningTint)
            }
            .width(min: 60, ideal: 70)
            TableColumn("Proceeds", value: \.proceeds) { row in Text(row.proceeds.money(row.currency)).monospacedDigit() }
                .width(min: 90, ideal: 110).alignment(.numeric)
            TableColumn("Cost", value: \.cost) { row in Text(row.cost.money(row.currency)).monospacedDigit() }
                .width(min: 90, ideal: 110).alignment(.numeric)
            TableColumn("Gain", value: \.realizedGain) { row in
                Text(MoneyText.format(row.realizedGain, currency: row.currency, signed: true)).fontWeight(.semibold)
                    .foregroundStyle(tint(row.realizedGain)).monospacedDigit()
            }
            .width(min: 90, ideal: 110).alignment(.numeric)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .environment(\.defaultMinListRowHeight, 32)
        .scrollContentBackground(.hidden)
        .frame(height: CGFloat(rows.count) * 32 + 36)
    }

    /// The sales' sums under the table. Sales in more than one currency would need converting first, so then only the
    /// count shows.
    private var totalRow: some View {
        let codes = Set(sales.map(\.currency))
        let proceeds = sales.reduce(0) { $0 + $1.proceeds }, cost = sales.reduce(0) { $0 + $1.cost }
        let gain = sales.reduce(0) { $0 + $1.realizedGain }
        return HStack(spacing: 20) {
            Text("Total").fontWeight(.bold)
            Text("\(sales.count) \(sales.count == 1 ? "sale" : "sales")").fontWeight(.semibold)
            Spacer()
            if codes.count == 1, let code = codes.first {
                Text("Proceeds \(proceeds.money(code))")
                Text("Cost \(cost.money(code))")
                Text(MoneyText.format(gain, currency: code, signed: true)).fontWeight(.bold).foregroundStyle(tint(gain))
            }
        }
        .monospacedDigit()
    }

    // MARK: Dividends

    private var dividendsCard: some View {
        let rows = (data.dividends?.rows ?? []).sorted { $0.date > $1.date }
        return Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Dividends").fontWeight(.bold)
                if data.dividends == nil {
                    InlineError(message: "Couldn't load dividends") { page.attempt += 1 }
                } else if rows.isEmpty {
                    let source = accounts.isEmpty ? "your brokerage" : ListFormatter.localizedString(byJoining: accounts)
                    Text("No dividends in \(String(page.year)). They appear here by holding when \(source) records them.")
                        .foregroundStyle(Theme.secondary)
                } else {
                    ForEach(rows) { row in
                        Divider()
                        HStack {
                            Text(APIDate.parse(row.date)?.formatted(.dateTime.month(.abbreviated).day()) ?? row.date)
                                .foregroundStyle(Theme.secondary).frame(width: 70, alignment: .leading)
                            Text(row.holdingName ?? row.payee ?? "Dividend").fontWeight(.semibold)
                            if row.isReinvested == true { Text("reinvested").foregroundStyle(Theme.secondary) }
                            if row.isWithholding == true { Text("withheld").foregroundStyle(Theme.secondary) }
                            Spacer()
                            Text(MoneyText.format(row.amount, currency: row.currency, signed: true)).fontWeight(.semibold)
                                .foregroundStyle(tint(row.amount)).monospacedDigit()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Sort keys for the sales table: the optional and derived fields as plain comparable values.
private extension RealizedGains.Row {
    var name: String { holdingName ?? "" }
    var held: Int { daysHeld ?? 0 }
    var termOrder: Int { isLong ? 1 : 0 }
    var proceeds: Double { qtyClosed * proceedsPerShare }
    var cost: Double { qtyClosed * costPerShare }
}
#endif

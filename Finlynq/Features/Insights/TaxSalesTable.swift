import SwiftUI

extension RealizedGains.Row {
    /// Held over a year, by the server's term or, without one, by the days held.
    var isLong: Bool { term == "long" || (daysHeld ?? 0) > 365 }
}

/// iPadTax: every sale of the year in one table under the dividends and gains cards, with its dates, cost and term.
struct TaxSalesTable: View {
    let rows: [RealizedGains.Row]
    let total: Double
    let currency: String

    private static let headers = ["Bought", "Sold", "Held", "Proceeds", "Cost", "Gain", "Term"]

    var body: some View {
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Sales").font(.headline).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text("Average cost basis").font(.footnote).foregroundStyle(Theme.secondary)
                }
                Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text("Holding").gridColumnAlignment(.leading)
                        ForEach(Self.headers, id: \.self) { Text($0) }
                    }
                    .font(.footnote).foregroundStyle(Theme.secondary)
                    Divider()
                    ForEach(rows) { row in
                        sale(row)
                        Divider()
                    }
                    GridRow {
                        Text("Total").font(.body.weight(.semibold)).foregroundStyle(Theme.text).gridColumnAlignment(.leading)
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]).gridCellColumns(5)
                        gain(total, currency: currency)
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }

    private func sale(_ row: RealizedGains.Row) -> some View {
        let name = row.holdingName ?? "Holding"
        let quantity = row.qtyClosed.formatted(.number.precision(.fractionLength(0...4)))
        return GridRow {
            HStack(spacing: 10) {
                SymbolTile(symbol: name, tint: row.isLong ? Theme.invest : Theme.warning,
                           background: row.isLong ? Theme.investTint : Theme.warningTint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    Text("\(quantity) shares").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(date(row.openDate))
            Text(date(row.closeDate))
            Text(row.daysHeld.map { "\($0) days" } ?? "")
            Text((row.qtyClosed * row.proceedsPerShare).money(row.currency))
            Text((row.qtyClosed * row.costPerShare).money(row.currency))
            gain(row.realizedGain, currency: row.currency)
            Chip(text: row.isLong ? "Long" : "Short", tint: row.isLong ? Theme.accent : Theme.warning,
                 background: row.isLong ? Theme.accentTint : Theme.warningTint)
        }
        .font(.subheadline).foregroundStyle(Theme.text).monospacedDigit().lineLimit(1)
    }

    private func gain(_ amount: Double, currency: String) -> some View {
        Text(MoneyText.format(amount, currency: currency, signed: true)).font(.subheadline.weight(.semibold)).monospacedDigit()
            .foregroundStyle(amount >= 0 ? Theme.positive : Theme.negative)
    }

    private func date(_ text: String?) -> String {
        text.flatMap(APIDate.parse)?.formatted(.dateTime.month(.abbreviated).day().year()) ?? ""
    }
}

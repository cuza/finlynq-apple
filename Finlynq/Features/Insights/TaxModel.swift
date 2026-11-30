import Foundation

/// Tax time's figures and CSV, shared by TaxView and MacTax.
enum TaxModel {
    /// The year's currencies, the most used first, then by code, so a tie picks the same one every launch. Dividends and
    /// gains are in each holding's own currency.
    static func currencies(_ data: TaxView.Data) -> [String] {
        let codes = (data.dividends?.rows ?? []).map(\.currency) + (data.gains?.rows ?? []).map(\.currency)
        return Dictionary(grouping: codes, by: { $0 }).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
    }

    /// The realized gain held over a year and held a year or less.
    static func split(_ rows: [RealizedGains.Row]) -> (long: Double, short: Double) {
        (rows.filter(\.isLong).reduce(0) { $0 + $1.realizedGain }, rows.filter { !$0.isLong }.reduce(0) { $0 + $1.realizedGain })
    }

    /// The accounts the year's sales and dividends came from, by name.
    static func accounts(_ data: TaxView.Data) -> [String] {
        let names = (data.gains?.rows ?? []).compactMap(\.accountName) + (data.dividends?.rows ?? []).compactMap(\.accountName)
        return Array(Set(names)).sorted()
    }

    /// Every dividend, then every sale, one row each in its own currency.
    static func export(_ data: TaxView.Data, year: Int) -> CSVExport {
        var lines = ["Kind,Date,Holding,Account,Quantity,Amount,Currency,Term"]
        for row in data.dividends?.rows ?? [] {
            let kind = row.isWithholding == true ? "Withholding" : row.isReinvested == true ? "Dividend reinvested" : "Dividend"
            let text = [kind, String(row.date.prefix(10)), row.holdingName ?? row.payee ?? "", row.accountName ?? ""]
            lines.append((text.map(CSV.text) + ["", CSV.number(row.amount), row.currency, ""])
                .joined(separator: ","))
        }
        for row in data.gains?.rows ?? [] {
            let text = ["Realized gain", String(row.closeDate.prefix(10)), row.holdingName ?? "", row.accountName ?? ""]
            let numbers = [
                CSV.number(row.qtyClosed), CSV.number(row.realizedGain), row.currency, row.term ?? ""
            ]
            lines.append((text.map(CSV.text) + numbers).joined(separator: ","))
        }
        return CSVExport(name: "Finlynq tax \(year).csv", text: lines.joined(separator: "\n") + "\n")
    }
}

import Foundation

/// The figures behind CategorySpendingView: payees ranked by amount and transactions grouped by month.
nonisolated enum CategorySpendingModel {
    struct Payee: Identifiable, Equatable {
        let name: String
        /// In the display currency, positive for spending (or income on an income category).
        let total: Double
        let count: Int
        var id: String { name }
    }

    /// Every payee, largest first. `sign` is -1 for an expense category, so spending adds up as a positive amount.
    /// Rows in a currency with no rate are left out, as in Activity's totals.
    static func payees(_ rows: [Transaction], rates: ActivityModel.Rates, sign: Double) -> [Payee] {
        let groups = Dictionary(grouping: rows.filter(ActivityModel.counts), by: \.title)
        let payees: [Payee] = groups.compactMap { name, rows in
            let converted: [Double] = rows.compactMap { row in rates[row.currency].map { rate in sign * row.amount * rate } }
            return converted.isEmpty ? nil : Payee(name: name, total: converted.reduce(0, +), count: rows.count)
        }
        return payees.sorted { $0.total == $1.total ? $0.name < $1.name : $0.total > $1.total }
    }

    /// `YYYY-MM` keys newest first, each with its rows in the order they came in.
    /// "Finlynq Dining 2026-11-01 to 2026-11-30.csv". A slash or colon in the category's name becomes a dash, since
    /// neither can be in a file name.
    static func exportName(category: String?, start: String, end: String) -> String {
        let name = (category ?? "category").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "Finlynq \(name) \(start) to \(end).csv"
    }

    static func groupByMonth(_ rows: [Transaction]) -> [(month: String, rows: [Transaction])] {
        Dictionary(grouping: rows) { String($0.date.prefix(7)) }.map { (month: $0.key, rows: $0.value) }.sorted { $0.month > $1.month }
    }

    /// The range's first and last day for a month or quarter column, clipped to `bounds`.
    static func bounds(of months: [String], within bounds: (start: String, end: String)) -> (start: String, end: String) {
        let calendar = Calendar(identifier: .gregorian)
        let first = (months.first ?? "") + "-01"
        let lastStart = StatementModel.date(ofMonth: months.last ?? "")
        let last = calendar.dateInterval(of: .month, for: lastStart).map { APIDate.string($0.end.addingTimeInterval(-1)) } ?? first
        return (max(first, bounds.start), min(last, bounds.end))
    }
}

// Mirrors src/lib/forecast/compare.ts.
import Foundation

/// Compares two forecast results: live against live, against a saved snapshot, or two snapshots. Results are aligned
/// by month and line key, never by position, so different horizons, start months and line sets compare cleanly: a
/// month or line on one side only comes back with the other side nil. Different currencies are not converted.
nonisolated enum ForecastCompare {
    struct Pair: Hashable {
        var valueA: Double?
        var valueB: Double?
        var diff: Double?
    }

    struct Line: Hashable {
        var key: String
        var label: String
        var type: ForecastLineType
        var totalA: Double?
        var totalB: Double?
        var diff: Double?
    }

    struct MilestoneShift: Hashable {
        var kind: ForecastMilestone.Kind
        var ref: String?
        var label: String
        var monthA: String?
        var monthB: String?
    }

    struct CurrencyMismatch: Hashable {
        var valueA: String
        var valueB: String
    }

    struct EndNetWorth: Hashable {
        var month: String?
        var valueA: Double?
        var valueB: Double?
        var diff: Double?
    }

    struct Interest: Hashable {
        var valueA: Double
        var valueB: Double
        var diff: Double
    }

    struct Comparison: Hashable {
        var months: [String]
        var currencyMismatch: CurrencyMismatch?
        /// Per balance series (`cash`, `investments`, `otherAssets`, `loans`, `otherLiabilities`, `netWorth`), one pair a month.
        var balances: [String: [Pair]]
        var lines: [Line]
        var milestones: [MilestoneShift]
        /// Net worth at the last month both sides cover.
        var endNetWorth: EndNetWorth
        /// Loan interest over the months both cover (not a cash flow; inside the payments).
        var interest: Interest
    }

    static func series(_ block: ForecastSeriesBlock) -> [(String, [Double])] {
        [("cash", block.cash), ("investments", block.investments), ("otherAssets", block.otherAssets), ("loans", block.loans),
         ("otherLiabilities", block.otherLiabilities), ("netWorth", block.netWorth)]
    }

    // swiftlint:disable:next function_body_length
    static func compareResults(_ resultA: ForecastResult, _ resultB: ForecastResult) -> Comparison {
        let months = Array(Set(resultA.months + resultB.months)).sorted()
        let idxA = Dictionary(resultA.months.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        let idxB = Dictionary(resultB.months.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        var balances: [String: [Pair]] = [:]
        for ((name, seriesA), (_, seriesB)) in zip(series(resultA.balances), series(resultB.balances)) {
            balances[name] = months.map { monthKey in
                let valueA = idxA[monthKey].map { seriesA[$0] }
                let valueB = idxB[monthKey].map { seriesB[$0] }
                return Pair(valueA: valueA, valueB: valueB, diff: valueA.flatMap { valueA in valueB.map { round2($0 - valueA) } })
            }
        }

        // Line totals over the months both sides cover, so a longer horizon on one side does not read as a difference.
        let shared = months.filter { idxA[$0] != nil && idxB[$0] != nil }
        let linesA = Dictionary(resultA.lines.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        let linesB = Dictionary(resultB.lines.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        var lineKeys: [String] = []
        for key in resultA.lines.map(\.key) + resultB.lines.map(\.key) where !lineKeys.contains(key) { lineKeys.append(key) }
        func totalOver(_ idx: [String: Int], _ line: ForecastLineResult?) -> Double? {
            guard let line else { return nil }
            let vals = shared.map { line.amounts[idx[$0]!] }
            if vals.allSatisfy({ $0 == nil }) { return nil }
            return round2(vals.reduce(0) { $0 + ($1 ?? 0) })
        }
        let lines = lineKeys.map { key in
            let any = (linesB[key] ?? linesA[key])!
            let totalA = totalOver(idxA, linesA[key])
            let totalB = totalOver(idxB, linesB[key])
            return Line(key: key, label: any.label, type: any.type, totalA: totalA, totalB: totalB,
                        diff: totalA == nil && totalB == nil ? nil : round2((totalB ?? 0) - (totalA ?? 0)))
        }

        func mKey(_ milestone: ForecastMilestone) -> String { "\(milestone.kind.rawValue)|\(milestone.ref ?? "")" }
        let msA = Dictionary(resultA.milestones.map { (mKey($0), $0) }, uniquingKeysWith: { _, last in last })
        let msB = Dictionary(resultB.milestones.map { (mKey($0), $0) }, uniquingKeysWith: { _, last in last })
        var msKeys: [String] = []
        for key in resultA.milestones.map(mKey) + resultB.milestones.map(mKey) where !msKeys.contains(key) { msKeys.append(key) }
        let milestones = msKeys.map { msKey in
            let any = (msB[msKey] ?? msA[msKey])!
            return MilestoneShift(kind: any.kind, ref: any.ref, label: any.label, monthA: msA[msKey]?.month, monthB: msB[msKey]?.month)
        }

        let endMonth = shared.last
        let endA = endMonth.map { resultA.balances.netWorth[idxA[$0]!] }
        let endB = endMonth.map { resultB.balances.netWorth[idxB[$0]!] }
        func sumShared(_ result: ForecastResult, _ idx: [String: Int]) -> Double {
            round2(shared.reduce(0) { $0 + result.totals.interest[idx[$1]!] })
        }
        let interestA = sumShared(resultA, idxA)
        let interestB = sumShared(resultB, idxB)

        return Comparison(
            months: months,
            currencyMismatch: resultA.currency == resultB.currency
                ? nil : CurrencyMismatch(valueA: resultA.currency, valueB: resultB.currency),
            balances: balances, lines: lines, milestones: milestones,
            endNetWorth: EndNetWorth(month: endMonth, valueA: endA, valueB: endB,
                                     diff: endA.flatMap { startValue in endB.map { round2($0 - startValue) } }),
            interest: Interest(valueA: interestA, valueB: interestB, diff: round2(interestB - interestA)))
    }

    struct PlanLine: Hashable {
        var key: String
        var label: String
        var type: ForecastLineType
        var planned: [Double?]
        var actual: [Double]
        var plannedTotal: Double
        var actualTotal: Double
        var diff: Double
    }

    struct PlanVsActual: Hashable {
        /// Snapshot months that have finished (and that history covers), oldest first.
        var months: [String]
        var lines: [PlanLine]
        var plannedIncome = 0.0
        var actualIncome = 0.0
        var plannedSpending = 0.0
        var actualSpending = 0.0
        /// Lines planned in the snapshot that have no actual to compare with (events, debt payments).
        var skipped = 0
    }

    /// What a frozen snapshot planned against what actually happened, for the snapshot's months that have finished.
    /// Actuals come from the forecast inputs' history. Income and spending lines only.
    static func planVsActual(_ snapshot: ForecastResult, _ inputs: ForecastInputs) -> PlanVsActual {
        let finished = Set(inputs.historyMonths)
        let months = snapshot.months.filter { finished.contains($0) }
        let idx = Dictionary(snapshot.months.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        var out = PlanVsActual(months: months, lines: [])
        for line in snapshot.lines {
            if line.type == .debt || !(line.key.hasPrefix("c:") || line.key.hasPrefix("g:")) {
                if line.amounts.contains(where: { $0 != nil && $0 != 0 }) { out.skipped += 1 }
                continue
            }
            let planned = months.map { line.amounts[idx[$0]!] }
            let hist = inputs.history[line.key] ?? [:]
            let actual = months.map { round2(hist[$0] ?? 0) }
            let plannedTotal = round2(planned.reduce(0) { $0 + ($1 ?? 0) })
            let actualTotal = round2(actual.reduce(0, +))
            if plannedTotal == 0 && actualTotal == 0 { continue }
            out.lines.append(PlanLine(key: line.key, label: line.label, type: line.type, planned: planned, actual: actual,
                                      plannedTotal: plannedTotal, actualTotal: actualTotal, diff: round2(actualTotal - plannedTotal)))
            if line.type == .income {
                out.plannedIncome += plannedTotal
                out.actualIncome += actualTotal
            } else {
                out.plannedSpending += plannedTotal
                out.actualSpending += actualTotal
            }
        }
        out.lines = stableSorted(out.lines) { abs($1.diff) - abs($0.diff) }
        (out.plannedIncome, out.actualIncome) = (round2(out.plannedIncome), round2(out.actualIncome))
        (out.plannedSpending, out.actualSpending) = (round2(out.plannedSpending), round2(out.actualSpending))
        return out
    }
}

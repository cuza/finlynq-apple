// Mirrors src/lib/forecast/engine.ts.
import Foundation

/// runForecast = plan stage (ForecastLayers) + simulate stage (ForecastSimulate). Pure and deterministic: the same inputs
/// and settings always give the same result, so a screen can re-run it on every change.
nonisolated enum ForecastEngine {
    // swiftlint:disable:next function_body_length
    static func runForecast(_ inputs: ForecastInputs, _ config: ForecastScenarioConfig, computedAt: String? = nil) -> ForecastResult {
        let horizon = max(1, min(config.horizonMonths, inputs.maxHorizonMonths, ForecastConfig.maxHorizonMonths))
        let months = ForecastLayers.forecastMonths(inputs.startMonth, horizon)
        let loanKeys = Set(inputs.loans.map { "debt:\($0.accountId)" })
        let expanded = ForecastEvents.expand(config, months, loanKeys)
        // Events' generated layers (income changes, lines a home purchase stops) run after the scenario's own layers.
        var planConfig = config
        planConfig.layers += expanded.layers
        var planned = ForecastLayers.planLines(inputs, planConfig, months)
        for (key, amounts) in expanded.amounts.entries { planned[key] = amounts }
        var typeOf: [String: ForecastLineType] = [:]
        for line in inputs.lines + expanded.lines { typeOf[line.key] = line.type }
        let sim = ForecastSimulate.simulate(inputs, config, months, planned, typeOf, expanded)

        let debtDefs = inputs.lines.filter { $0.type == .debt }
        let newLoanDefs = sim.debtLines.map { ForecastLineDef(key: $0.key, label: $0.label, type: .debt, group: "Debt payments") }
        let lineDefs = inputs.lines.filter { $0.type != .debt } + expanded.lines + debtDefs + newLoanDefs
        let blank = [Double?](repeating: nil, count: months.count)
        let lines = lineDefs.map { def in
            let amounts: [Double?] = def.type == .debt
                ? sim.debtLineAmounts[def.key] ?? [Double](repeating: 0, count: months.count)
                : planned[def.key] ?? blank
            let total = round2(amounts.reduce(0) { $0 + ($1 ?? 0) })
            return ForecastLineResult(key: def.key, label: def.label, type: def.type, group: def.group, amounts: amounts, total: total)
        }

        let blankLines = lines
            .filter { $0.type != .debt && !$0.key.hasPrefix("ev:") && $0.amounts.allSatisfy { $0 == nil } }
            .map { ForecastResult.BlankLine(key: $0.key, label: $0.label, type: $0.type) }

        var warnings = inputs.notes.map { ForecastWarning(code: "note", message: $0) } + sim.warnings
        let budgetLayerOn = config.layers.contains { $0.kind == "budget" && $0.enabled }
        let valued = lines.filter { $0.type != .debt && $0.amounts.contains { $0 != nil } }
        if budgetLayerOn && valued.isEmpty {
            warnings.append(ForecastWarning(
                code: "no_budget",
                message: "Nothing to forecast for income and spending: none of your categories has a budget in these months. "
                    + "Add budgets, or add a layer that fills them."))
        }
        if config.shortfall == .negative, let first = sim.balances.cash.firstIndex(where: { $0 < -0.01 }) {
            warnings.append(ForecastWarning(code: "cash_negative", message: "Cash goes below zero in \(months[first]). "
                + "Choose \"Sell investments to cover it\" to model drawing on investments instead."))
        }

        let rate = config.assumptions.inflationPct / 100
        let deflator = months.indices.map { pow(1 + rate, Double($0 + 1) / 12) }

        let birthYear = inputs.birthYear
        func ageAt(_ monthKey: String?) -> Int? {
            guard let monthKey, let birthYear, birthYear != 0, let year = Int(monthKey.prefix(4)) else { return nil }
            return year - birthYear
        }
        var milestones = sim.milestones
        var retirement: ForecastResult.Retirement?
        if let state = sim.retirement, expanded.retirement != nil {
            let month = months[state.idx]
            let label = ageAt(month).map { "Retire at \($0)" } ?? "Retire"
            milestones.append(ForecastMilestone(kind: .retired, month: month, label: label))
            milestones = stableSorted(milestones) { $0.month < $1.month ? -1 : $0.month > $1.month ? 1 : 0 }
            let end = months[months.count - 1]
            retirement = ForecastResult.Retirement(
                month: month, age: ageAt(month), investmentsAtRetirement: state.investmentsAtRetirement,
                netWorthAtRetirement: state.netWorthAtRetirement, runsOutMonth: state.runsOutMonth, runsOutAge: ageAt(state.runsOutMonth),
                horizonEndMonth: end, horizonEndAge: ageAt(end))
        }

        return ForecastResult(
            resultSchemaVersion: ForecastConfig.resultSchemaVersion,
            engineVersion: ForecastConfig.engineVersion,
            computedAt: computedAt ?? ISO8601DateFormatter.forecast.string(from: Date()),
            inputsAsOf: inputs.inputsAsOf,
            currency: inputs.currency,
            startMonth: inputs.startMonth,
            months: months,
            assumptions: config.assumptions,
            shortfall: config.shortfall,
            layers: config.layers.map { ForecastResult.Layer(id: $0.id, kind: $0.kind, label: $0.label, enabled: $0.enabled) },
            lines: lines,
            totals: sim.totals,
            opening: sim.opening,
            balances: sim.balances,
            loans: sim.loans,
            events: config.events.map {
                ForecastResult.Event(id: $0.id, kind: $0.kind, label: $0.label, month: $0.month, enabled: $0.enabled)
            },
            birthYear: birthYear,
            retirement: retirement,
            milestones: milestones,
            warnings: warnings,
            deflator: deflator,
            blankLines: blankLines)
    }

    /// How months are grouped into years in the yearly table and chart: 12 months from the first forecast month
    /// ("Dec 26 – Nov 27"), or January to December.
    enum YearMode: String, Codable { case rolling, calendar }

    private static let monthShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// The horizon to run so the last year has 12 months: rolling rounds up to whole years; calendar runs on to the
    /// December of the last year. Under 12 months nothing changes. Capped at the engine maximum.
    static func alignHorizonToYears(_ startMonth: String, _ horizonMonths: Int, _ mode: YearMode,
                                    max cap: Int = ForecastConfig.maxHorizonMonths) -> Int {
        if horizonMonths < 12 { return horizonMonths }
        let startIdx = (Int(startMonth.dropFirst(5).prefix(2)) ?? 1) - 1
        let aligned = mode == .rolling
            ? Int((Double(horizonMonths) / 12).rounded(.up)) * 12
            : horizonMonths + (12 - (startIdx + horizonMonths) % 12) % 12
        return min(aligned, cap)
    }

    struct YearlyLine: Hashable {
        var key: String
        var label: String
        var type: ForecastLineType
        var group: String
        /// The year's total; nil when every month of that year is blank.
        var amounts: [Double?]
        var total: Double
    }

    struct YearlyView: Hashable {
        /// One key per column: "2027" in calendar mode, the first month ("2026-12") in rolling mode.
        var years: [String]
        /// "2027" or "Dec 26 – Nov 27", with " · 1 mo" on a year with fewer than 12 months.
        var labels: [String]
        var monthCounts: [Int]
        /// Last month of each column, for chart dates and ages.
        var endMonths: [String]
        var lines: [YearlyLine]
        /// Flows summed per year. Has no `drawn`, like the web's yearly view.
        var totals: ForecastTotals
        /// Balances at the end of each year.
        var balances: ForecastSeriesBlock
        var deflator: [Double]
    }

    /// Year roll-up of a result: flows summed, balances at each year's end.
    static func yearlyView(_ result: ForecastResult, _ mode: YearMode = .calendar) -> YearlyView {
        var order: [String] = []
        var yearIdx: [String: [Int]] = [:]
        for (index, monthKey) in result.months.enumerated() {
            let y = mode == .rolling ? result.months[index - index % 12] : String(monthKey.prefix(4))
            if yearIdx[y] == nil { order.append(y) }
            yearIdx[y, default: []].append(index)
        }
        let groups = order.map { yearIdx[$0]! }
        func short(_ monthKey: String) -> String {
            "\(monthShort[(Int(monthKey.dropFirst(5).prefix(2)) ?? 1) - 1]) \(monthKey.dropFirst(2).prefix(2))"
        }
        let monthCounts = groups.map(\.count)
        let endMonths = groups.map { result.months[$0[$0.count - 1]] }
        let labels = order.indices.map { column in
            let base = mode == .rolling ? "\(short(order[column])) – \(short(endMonths[column]))" : order[column]
            return monthCounts[column] < 12 ? "\(base) · \(monthCounts[column]) mo" : base
        }
        func sum(_ arr: [Double]) -> [Double] { groups.map { idx in round2(idx.reduce(0) { $0 + arr[$1] }) } }
        func last(_ arr: [Double]) -> [Double] { groups.map { arr[$0[$0.count - 1]] } }
        func sumNullable(_ arr: [Double?]) -> [Double?] {
            groups.map { idx in idx.allSatisfy { arr[$0] == nil } ? nil : round2(idx.reduce(0) { $0 + (arr[$1] ?? 0) }) }
        }
        let flows = result.totals
        var totals = ForecastTotals(months: 0)
        (totals.income, totals.expense, totals.debtPayment, totals.interest, totals.net) =
            (sum(flows.income), sum(flows.expense), sum(flows.debtPayment), sum(flows.interest), sum(flows.net))
        (totals.toInvestments, totals.purchases, totals.borrowed, totals.withdrawn) =
            (sum(flows.toInvestments), sum(flows.purchases), sum(flows.borrowed), sum(flows.withdrawn))
        let ends = result.balances
        return YearlyView(
            years: order, labels: labels, monthCounts: monthCounts, endMonths: endMonths,
            lines: result.lines.map { YearlyLine(key: $0.key, label: $0.label, type: $0.type, group: $0.group,
                                                      amounts: sumNullable($0.amounts), total: $0.total) },
            totals: totals,
            balances: ForecastSeriesBlock(cash: last(ends.cash), investments: last(ends.investments), otherAssets: last(ends.otherAssets),
                                  loans: last(ends.loans), otherLiabilities: last(ends.otherLiabilities), netWorth: last(ends.netWorth)),
            deflator: last(result.deflator))
    }
}

extension ISO8601DateFormatter {
    /// `2026-11-25T12:00:00.000Z`, as JavaScript's `toISOString` writes it.
    nonisolated static var forecast: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }
}

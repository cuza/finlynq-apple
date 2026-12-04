// Mirrors src/lib/forecast/layers.ts.
import Foundation

/// The plan stage: for every line and month, fold the scenario's enabled layers top to bottom. A cell starts blank (nil)
/// and each layer that applies combines with the value so far:
///   fill   value so far, or this layer's where there is none
///   set    this layer's value
///   add    so far + amount (blank counts as 0)      scale  so far × amount (blank stays blank)
///   floor  max(so far, amount) (blank → amount)     cap    min(so far, amount) (blank stays blank)
///   grow   so far × (1 + rate)^(months / 12)
/// Debt lines are never touched by layers: their amounts come from the loan schedule in the simulate stage.
nonisolated enum ForecastLayers {
    static func shiftMonth(_ monthKey: String, _ delta: Int) -> String {
        let parts = monthKey.split(separator: "-").compactMap { Int($0) }
        let idx = parts[0] * 12 + (parts[1] - 1) + delta
        let year = Int((Double(idx) / 12).rounded(.down))
        let month = idx - year * 12 + 1
        return "\(year)-\(month < 10 ? "0" : "")\(month)"
    }

    static func monthsBetween(_ from: String, _ end: String) -> Int {
        let fromParts = from.split(separator: "-").compactMap { Int($0) }
        let endParts = end.split(separator: "-").compactMap { Int($0) }
        return (endParts[0] - fromParts[0]) * 12 + (endParts[1] - fromParts[1])
    }

    static func forecastMonths(_ startMonth: String, _ count: Int) -> [String] {
        (0..<max(0, count)).map { shiftMonth(startMonth, $0) }
    }

    /// Does this layer apply to this line at all (ignoring the month)?
    static func layerTouchesLine(_ layer: ForecastLayer, _ line: ForecastLineDef) -> Bool {
        if line.type == .debt { return false }
        let scope = layer.scope
        if let types = scope.lineTypes, !types.isEmpty, !types.contains(line.type) { return false }
        if let keys = scope.lineKeys, !keys.isEmpty, !keys.contains(line.key) { return false }
        if let groups = scope.groups, !groups.isEmpty, !groups.contains(line.group) { return false }
        return true
    }

    private static func inWindow(_ layer: ForecastLayer, _ month: String) -> Bool {
        if let from = layer.from, month < from { return false }
        if let last = layer.toMonth, month > last { return false }
        return true
    }

    // The budget layer's own value for a cell (before combining), and the month carrying started when it was carried.
    private static func budgetValue(_ inputs: ForecastInputs, _ params: ForecastLayer.Budget, _ key: String, _ month: String)
        -> (value: Double?, carriedFrom: String?, detail: String) { // swiftlint:disable:this large_tuple
        guard let series = inputs.budget[key] else { return (nil, nil, "no budget") }
        if let amount = series.months[month] { return (amount, nil, "budget") }
        if params.carryForwardBeyondHorizon, let from = series.carryFrom, let amount = series.carryAmount, month > from {
            return (amount, from, "budget of \(from) carried forward")
        }
        return (nil, nil, "no budget this month")
    }

    /// Average or median of the last N complete months (seasonal option). Nil when the line has no history.
    static func historyValue(_ inputs: ForecastInputs, _ params: ForecastLayer.History, _ key: String, _ month: String)
        -> (value: Double?, detail: String) {
        let all = inputs.historyMonths
        let count = min(params.lookbackMonths, all.count)
        if count == 0 { return (nil, "no history yet") }
        let window = Array(all.suffix(count))
        let series = inputs.history[key] ?? [:]
        if window.allSatisfy({ (series[$0] ?? 0) == 0 }) { return (nil, "no history in these months") }
        var pick = window
        var how = "\(params.method) of the last \(count) month\(count == 1 ? "" : "s")"
        if params.seasonal && count >= 12 {
            let same = window.filter { $0.dropFirst(5) == month.dropFirst(5) }
            if !same.isEmpty {
                pick = same
                how = "same month in the last \(same.count) year\(same.count == 1 ? "" : "s")"
            }
        }
        let vals = pick.map { series[$0] ?? 0 }
        let amount: Double
        if params.method == "median" {
            let sorted = vals.sorted()
            let mid = sorted.count / 2
            amount = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
        } else {
            amount = vals.reduce(0, +) / Double(vals.count)
        }
        // A few months where refunds beat spending must not plan negative amounts forever.
        if amount < 0 { return (0, "\(how), below zero so counted as 0") }
        return (amount, how)
    }

    /// Actual ÷ budget over the last N months that had a budget (nil when too few).
    static func realismRatio(_ inputs: ForecastInputs, _ params: ForecastLayer.Realism, _ key: String) -> (ratio: Double?, detail: String) {
        let window = Array(inputs.historyMonths.suffix(params.lookbackMonths))
        let budgets = inputs.pastBudget[key] ?? [:]
        let actual = inputs.history[key] ?? [:]
        let months = window.filter { (budgets[$0] ?? 0) > 0 }
        if months.count < params.minMonths {
            let plural = params.minMonths == 1 ? "" : "s"
            return (nil, "needs \(params.minMonths) budgeted month\(plural) in the last \(window.count), has \(months.count)")
        }
        let budgeted = months.reduce(0) { $0 + (budgets[$1] ?? 0) }
        let actualTotal = months.reduce(0) { $0 + (actual[$1] ?? 0) }
        let ratio = max(0, min(5, actualTotal / budgeted))
        let pct = String(format: "%.0f", ratio * 100)
        return (ratio, "actual was \(pct)% of budget over \(months.count) month\(months.count == 1 ? "" : "s")")
    }

    private static func combine(_ operation: ForecastCombineOp, _ before: Double?, _ amount: Double?) -> Double? {
        switch operation {
        case .fill: return before ?? amount
        case .set: return amount
        // add and floor on a blank cell give the amount; scale and cap on a blank cell keep it blank.
        case .add: return amount.map { (before ?? 0) + $0 } ?? before
        case .scale: return before.map { $0 * (amount ?? 1) }
        case .floor:
            guard let amount else { return before }
            return before.map { max($0, amount) } ?? amount
        case .cap: return before.map { min($0, amount ?? $0) }
        case .grow: return before
        }
    }

    // One cell through the stack. `trace` collects the steps when given.
    // swiftlint:disable:next cyclomatic_complexity
    static func foldCell(_ inputs: ForecastInputs, _ config: ForecastScenarioConfig, _ line: ForecastLineDef, _ month: String,
                         trace: ((ForecastTraceStep) -> Void)? = nil) -> Double? {
        var value: Double?
        /// Month the budget started carrying, when the value is a carried budget.
        var carriedFrom: String?
        for layer in config.layers {
            guard layer.enabled, layerTouchesLine(layer, line), inWindow(layer, month) else { continue }
            let before = value
            var detail: String?
            switch layer.params {
            case .budget(let params):
                let budgeted = budgetValue(inputs, params, line.key, month)
                detail = budgeted.detail
                let next = combine(layer.operation, before, budgeted.value)
                // Remember carrying only when the budget layer is where the value came from.
                if next != before { carriedFrom = budgeted.carriedFrom }
                value = next
            case .growth(let params):
                guard let before else { continue }
                let rate = (params.ratePct ?? config.assumptions.inflationPct) / 100
                let base = params.appliesTo == "carried" ? carriedFrom : layer.from ?? shiftMonth(inputs.startMonth, -1)
                if let base {
                    let count = max(0, monthsBetween(base, month))
                    value = before * pow(1 + rate, Double(count) / 12)
                    detail = "\(String(format: "%.2f", rate * 100))% a year for \(count) month\(count == 1 ? "" : "s")"
                } else {
                    detail = "a budget you set (not grown)"
                }
            case .history(let params):
                let hist = historyValue(inputs, params, line.key, month)
                detail = hist.detail
                let next = combine(layer.operation, before, hist.value)
                // History is at today's prices: the default (carried) inflation grows it from the forecast start.
                if next != before { carriedFrom = shiftMonth(inputs.startMonth, -1) }
                value = next
            case .budgetRealism(let params):
                guard let before else { continue }
                let realism = realismRatio(inputs, params, line.key)
                detail = realism.detail
                if let ratio = realism.ratio { value = before * ratio }
            case .scheduled:
                let amount = inputs.scheduled[line.key]?[month]
                detail = amount == nil ? "nothing scheduled" : "subscriptions and recurring payments due this month"
                let next = combine(layer.operation, before, amount)
                if next != before { carriedFrom = nil }
                value = next
            case .manual(let params):
                value = combine(layer.operation, before, params.amount)
            }
            if let amount = value, !amount.isFinite { value = nil }
            trace?(ForecastTraceStep(layerId: layer.id, label: layer.label.isEmpty ? layer.kind : layer.label, operation: layer.operation,
                                            before: before.map(round2), after: value.map(round2), detail: detail))
        }
        return value.map(round2)
    }

    /// Every line × month amount for the plan stage, in line order.
    static func planLines(_ inputs: ForecastInputs, _ config: ForecastScenarioConfig, _ months: [String]) -> ForecastOrderedMap<[Double?]> {
        var out = ForecastOrderedMap<[Double?]>()
        for line in inputs.lines where line.type != .debt {
            out[line.key] = months.map { foldCell(inputs, config, line, $0) }
        }
        return out
    }

    /// The steps behind one cell, for "why is this number".
    static func traceCell(_ inputs: ForecastInputs, _ config: ForecastScenarioConfig, _ key: String,
                          _ month: String) -> [ForecastTraceStep] {
        guard let line = inputs.lines.first(where: { $0.key == key }) else { return [] }
        var steps: [ForecastTraceStep] = []
        _ = foldCell(inputs, config, line, month) { steps.append($0) }
        return steps
    }
}

/// `Math.round(n * 100) / 100`: halves round toward +∞, as in JavaScript, so cents match the web to the last digit.
nonisolated func round2(_ value: Double) -> Double { jsRound(value * 100) / 100 }

/// JavaScript's `Math.round`: the nearest integer, halves toward +∞.
nonisolated func jsRound(_ x: Double) -> Double {
    guard x.isFinite else { return x }
    let floored = x.rounded(.down)
    return x - floored >= 0.5 ? floored + 1 : floored
}

/// A string-keyed map that keeps insertion order, like a JavaScript `Map`: setting an existing key keeps its place.
/// The engine sums lines in this order, so totals round the same way as the web's.
nonisolated struct ForecastOrderedMap<Value> {
    private(set) var keys: [String] = []
    private var values: [String: Value] = [:]

    subscript(key: String) -> Value? {
        get { values[key] }
        set {
            if values[key] == nil, newValue != nil { keys.append(key) }
            if newValue == nil { keys.removeAll { $0 == key } }
            values[key] = newValue
        }
    }

    var entries: [(key: String, value: Value)] { keys.map { ($0, values[$0]!) } }
    var isEmpty: Bool { keys.isEmpty }
}

// Mirrors src/lib/forecast/quick-fill.ts.
import Foundation

/// The "your forecast is mostly blank" start and the "Fill blanks from my history" action. Both turn on a History
/// layer (op fill, so budgets still win and a line with no history stays blank), right after the budget layer so the
/// scenario's inflation layer grows it like a carried amount.
nonisolated enum ForecastQuickFill {
    static let layerId = "history-fill"
    static let lookback = 12

    /// True when some enabled History layer fills blanks already.
    static func hasHistoryFill(_ config: ForecastScenarioConfig) -> Bool {
        config.layers.contains { $0.kind == "history" && $0.enabled }
    }

    /// The config with blanks filled from the last `lookback` months: an existing (switched-off) History layer is
    /// switched on, else a new one goes after the first budget layer (or first, when there is none).
    static func withHistoryFill(_ config: ForecastScenarioConfig, lookback: Int = lookback) -> ForecastScenarioConfig {
        if hasHistoryFill(config) { return config }
        var out = config
        if let existing = config.layers.firstIndex(where: { $0.kind == "history" }) {
            out.layers[existing].enabled = true
            return out
        }
        let layer = ForecastLayer(id: layerId, label: "Your history", operation: .fill,
                                  params: .history(.init(lookbackMonths: lookback, method: "average", seasonal: false)))
        let budgetAt = config.layers.firstIndex { $0.kind == "budget" } ?? -1
        out.layers.insert(layer, at: budgetAt + 1)
        return out
    }

    /// Income and spending lines the forecast could value (debt and event lines excluded).
    static func valueableLines(_ inputs: ForecastInputs) -> [ForecastLineDef] {
        inputs.lines.filter { $0.type == .income || $0.type == .expense }
    }

    /// At least 3 income and spending lines, and at least half of them, have no value anywhere, with no History layer filling them.
    static func isMostlyBlank(_ inputs: ForecastInputs, _ config: ForecastScenarioConfig, _ result: ForecastResult) -> Bool {
        if hasHistoryFill(config) { return false }
        let blank = result.blankLines.count
        return blank >= 3 && blank * 2 >= valueableLines(inputs).count
    }

    struct Preview: Hashable {
        /// Lines that were blank and get a value from history.
        var filled: Int
        var blankBefore: Int
        /// First forecast month's income and spending with history filling blanks.
        var monthlyIncome: Double
        var monthlySpending: Double
    }

    /// What turning on history would change, from a run of the filled config.
    static func preview(before: ForecastResult, after: ForecastResult) -> Preview {
        let stillBlank = Set(after.blankLines.map(\.key))
        return Preview(filled: before.blankLines.filter { !stillBlank.contains($0.key) }.count, blankBefore: before.blankLines.count,
                       monthlyIncome: after.totals.income.first ?? 0, monthlySpending: after.totals.expense.first ?? 0)
    }
}

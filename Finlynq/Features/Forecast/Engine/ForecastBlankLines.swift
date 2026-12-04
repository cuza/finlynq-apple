// Mirrors src/lib/forecast/blank-lines.ts.
import Foundation

/// Why a forecast line is blank, in words the user can act on. A line is blank when no layer gave it an amount in any
/// forecast month. The forecast starts next month, so a budget typed for this month alone is never used, and a History
/// layer leaves a line blank when it had no spending in the months it looks back over.
nonisolated enum ForecastBlankLines {
    struct Explanation: Hashable {
        /// First forecast month (next month).
        var startMonth: String
        /// The month before the forecast (this month).
        var currentMonth: String
        /// Labels of blank lines that have a budget for this month only.
        var thisMonthOnly: [String]
        /// Months the enabled History layer looks back over; nil when none is on.
        var historyLookback: Int?
    }

    static func explain(_ blank: [ForecastResult.BlankLine], inputs: ForecastInputs, layers: [ForecastLayer]) -> Explanation {
        let current = inputs.currentMonthBudget ?? [:]
        let available = inputs.historyMonths.count
        var lookback: Int?
        if let history = layers.first(where: { $0.kind == "history" && $0.enabled }), case .history(let params) = history.params {
            lookback = min(params.lookbackMonths, available > 0 ? available : params.lookbackMonths)
        }
        return Explanation(startMonth: inputs.startMonth, currentMonth: ForecastLayers.shiftMonth(inputs.startMonth, -1),
                           thisMonthOnly: blank.filter { current[$0.key] != nil }.map(\.label), historyLookback: lookback)
    }

    /// Every key the notes strip would show now: blank lines (`blank:<line key>`) plus each note's key, sorted.
    /// Dismissing the strip remembers these; it comes back as soon as a key appears that was not dismissed.
    static func noteKeys(blank: [String], notes: [String]) -> [String] {
        Array(Set(blank.map { "blank:\($0)" } + notes)).sorted()
    }

    /// Hidden while there is something to show and all of it was dismissed.
    static func areNotesDismissed(_ keys: [String], dismissed: [String]) -> Bool {
        if keys.isEmpty { return false }
        let dismissed = Set(dismissed)
        return keys.allSatisfy(dismissed.contains)
    }
}

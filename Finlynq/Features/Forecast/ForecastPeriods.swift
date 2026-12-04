import Foundation

/// One row of the year or month table, in future or today's money, with every line for its detail sheet.
struct ForecastPeriod: Identifiable, Hashable {
    struct Line: Hashable {
        var key: String
        var label: String
        var type: ForecastLineType
        var group: String
        /// Nil is blank: no layer gave it a value.
        var amount: Double?
    }

    let id: Int
    /// "Nov 2027" (the year's last month, or "2027" for calendar years) or "Mar 2027".
    let label: String
    let lastMonth: String
    /// The single month a month row covers, for its traces.
    let month: String?
    let age: Int?
    let netWorth: Double
    let cash: Double
    let investments: Double
    let loans: Double
    let net: Double
    let income: Double
    let expense: Double
    let debtPayment: Double
    let toInvestments: Double
    let lines: [Line]
}

extension ForecastModel {
    /// The table's rows for the period and money settings.
    var periods: [ForecastPeriod] {
        guard let result else { return [] }
        return Self.periods(result, period: period, yearMode: yearMode, real: real)
    }

    static func periods(_ result: ForecastResult, period: Period, yearMode: ForecastEngine.YearMode, real: Bool) -> [ForecastPeriod] {
        func age(_ month: String) -> Int? { result.birthYear.map { ForecastText.year(month) - $0 } }
        if period == .months {
            return result.months.indices.map { index in
                let deflate = real ? result.deflator[index] : 1
                let month = result.months[index]
                return ForecastPeriod(
                    id: index, label: ForecastText.monthLong(month), lastMonth: month, month: month, age: age(month),
                    netWorth: result.balances.netWorth[index] / deflate, cash: result.balances.cash[index] / deflate,
                    investments: result.balances.investments[index] / deflate, loans: result.balances.loans[index] / deflate,
                    net: result.totals.net[index] / deflate, income: result.totals.income[index] / deflate,
                    expense: result.totals.expense[index] / deflate, debtPayment: result.totals.debtPayment[index] / deflate,
                    toInvestments: result.totals.toInvestments[index] / deflate,
                    lines: result.lines.map { .init(key: $0.key, label: $0.label, type: $0.type, group: $0.group,
                                                    amount: $0.amounts[index].map { $0 / deflate }) })
            }
        }
        let years = ForecastEngine.yearlyView(result, yearMode)
        return years.years.indices.map { index in
            let deflate = real ? years.deflator[index] : 1
            let last = years.endMonths[index]
            let full = years.monthCounts[index] == 12
            let label = yearMode == .calendar ? years.years[index] : ForecastText.monthLong(last)
            return ForecastPeriod(
                id: index, label: full ? label : "\(label) · \(years.monthCounts[index]) mo", lastMonth: last, month: nil, age: age(last),
                netWorth: years.balances.netWorth[index] / deflate, cash: years.balances.cash[index] / deflate,
                investments: years.balances.investments[index] / deflate, loans: years.balances.loans[index] / deflate,
                net: years.totals.net[index] / deflate, income: years.totals.income[index] / deflate,
                expense: years.totals.expense[index] / deflate, debtPayment: years.totals.debtPayment[index] / deflate,
                toInvestments: years.totals.toInvestments[index] / deflate,
                lines: years.lines.map { .init(key: $0.key, label: $0.label, type: $0.type, group: $0.group,
                                               amount: $0.amounts[index].map { $0 / deflate }) })
        }
    }

    /// How one month's amount for a line was worked out, layer by layer. Event lines have no trace.
    func trace(_ key: String, month: String) -> [ForecastTraceStep] {
        guard let inputs, let config else { return [] }
        return ForecastLayers.traceCell(inputs, config, key, month)
    }
}

// MARK: Layers

extension ForecastText {
    struct LayerKind {
        let kind: String
        let title: String
        let hint: String
    }

    static let layerKinds: [LayerKind] = [
        LayerKind(kind: "history", title: "Your history", hint: "What you actually spent or received lately"),
        LayerKind(kind: "budget_realism", title: "Budget realism", hint: "Scales a line by how you really did against its budget"),
        LayerKind(kind: "scheduled", title: "Scheduled payments", hint: "Subscriptions and bills on their real dates"),
        LayerKind(kind: "growth", title: "Growth or inflation", hint: "Grows amounts by a yearly rate"),
        LayerKind(kind: "manual", title: "Manual change", hint: "Your own amount or factor for chosen lines"),
        LayerKind(kind: "budget", title: "Budget", hint: "Your budgets and budget rules")
    ]

    static let operationNames: [ForecastCombineOp: String] = [
        .fill: "Fill blanks only", .set: "Replace", .add: "Add", .scale: "Multiply by", .floor: "At least", .cap: "At most", .grow: "Grow"
    ]

    /// The ways each layer kind can combine with the layers above it.
    static func operations(_ kind: String) -> [ForecastCombineOp] {
        switch kind {
        case "budget": [.fill, .set]
        case "history": [.fill, .set, .floor]
        case "budget_realism": [.scale]
        case "scheduled": [.floor, .fill, .add, .set]
        case "growth": [.grow]
        default: [.set, .add, .scale, .floor, .cap, .fill]
        }
    }

    static func layerHelp(_ kind: String) -> String {
        switch kind {
        case "budget": "Your budgets and budget rules, from next month on. Lines with no budget there stay blank."
        case "history": "What you actually spent or received per line in recent months."
        case "budget_realism": "Scales a line by what you really spent against its budget lately."
        case "scheduled": "Subscriptions and recurring payments on their real dates."
        case "growth": "Grows amounts by a yearly rate. No rate uses the scenario's inflation."
        default: "Your own amount or factor for chosen lines and months."
        }
    }

    static func newLayer(_ kind: String) -> ForecastLayer {
        let id = "\(kind)-\(UUID().uuidString.prefix(6).lowercased())"
        let title = layerKinds.first { $0.kind == kind }?.title ?? kind
        switch kind {
        case "budget": return ForecastLayer(id: id, label: title, operation: .fill, params: .budget(.init()))
        case "history": return ForecastLayer(id: id, label: title, operation: .fill, params: .history(.init()))
        case "budget_realism": return ForecastLayer(id: id, label: title, operation: .scale, params: .budgetRealism(.init()))
        case "scheduled": return ForecastLayer(id: id, label: title, operation: .floor, params: .scheduled)
        case "growth":
            return ForecastLayer(id: id, label: title, scope: .init(lineTypes: [.expense]), operation: .grow,
                                 params: .growth(.init(ratePct: nil, appliesTo: "all")))
        default: return ForecastLayer(id: id, label: title, operation: .add, params: .manual(.init(amount: 0)))
        }
    }

    /// "Budget: fill blanks only, all lines" or "History: fill blanks with the average of 12 months".
    static func describe(_ layer: ForecastLayer) -> String {
        let keys = layer.scope.lineKeys ?? []
        var scope = "all lines"
        if !keys.isEmpty {
            scope = "\(keys.count) line\(keys.count == 1 ? "" : "s")"
        } else if let types = layer.scope.lineTypes, types.count == 1 {
            scope = types[0] == .income ? "income" : "spending"
        }
        let when = layer.from.map { ", from \(monthLong($0))" } ?? ""
        let operation = (operationNames[layer.operation] ?? "").lowercased()
        switch layer.params {
        case .budget: return "Budget: \(operation), \(scope)\(when)"
        case .history(let item):
            let seasonal = item.seasonal ? ", seasonal" : ""
            return "History: \(operation) with the \(item.method) of \(item.lookbackMonths) months\(seasonal)\(when)"
        case .budgetRealism(let item): return "Budget realism: last \(item.lookbackMonths) months, \(scope)\(when)"
        case .scheduled: return "Scheduled: \(operation), \(scope)\(when)"
        case .growth(let item):
            let rate = item.ratePct.map { "\(number($0))%" } ?? "inflation"
            return "Growth: \(rate) a year\(item.appliesTo == "carried" ? " on carried budgets" : ""), \(scope)\(when)"
        case .manual(let item): return "Manual change: \(operation) \(number(item.amount)), \(scope)\(when)"
        }
    }
}

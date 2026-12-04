// Mirrors src/lib/forecast/events.ts.
import Foundation

/// Events expanded at run time into what the two stages understand:
///  one_off          a one-month line in the "Events" group (income or expense)
///  recurring_item   a monthly line from `month` to `to`, optional growth
///  income_change    a generated manual layer (scale or set) on income lines
///  move_money       cash to and from investments (not income or spending)
///  extra_debt_payment, refinance, debt_strategy   loan changes for simulate
///  new_loan         a scenario loan (plus cash in, when the money lands in cash)
///  buy_home         down payment (cash to an asset), the home as an asset, a new mortgage, a yearly-costs line,
///                   and the chosen lines (rent) set to 0 from the purchase month
///  retire           income stops, spending scaled, pension lines, contributions stop, and a withdrawal strategy
///                   (only the first retire event counts)
/// Lines an event adds are not touched by layers.
nonisolated enum ForecastEvents {
    struct NewLoanPlan {
        var key: String
        var label: String
        var principal: Double
        var annualRatePct: Double
        var termMonths: Int
        var startIdx: Int
        var cashIn: Bool
    }

    struct Refinance {
        var idx: Int
        var annualRatePct: Double
        var termMonths: Int
        var label: String
    }

    struct Strategy {
        /// "snowball" or "avalanche".
        var method: String
        var extraPerMonth: Double
        var startIdx: Int
        var label: String
    }

    struct LoanPlan {
        /// Extra payment per month index, per loan key.
        var extras = ForecastOrderedMap<[Double]>()
        var refinances = ForecastOrderedMap<Refinance>()
        var newLoans: [NewLoanPlan] = []
        var strategy: Strategy?
    }

    struct RetirementPlan {
        var idx: Int
        var label: String
        var withdrawal: ForecastEvent.Withdrawal
    }

    struct Expanded {
        var lines: [ForecastLineDef] = []
        var amounts = ForecastOrderedMap<[Double?]>()
        var layers: [ForecastLayer] = []
        var toInvestments: [Double]
        var purchases: [Double]
        var assetAdds: [Double]
        var loanPlan = LoanPlan()
        var retirement: RetirementPlan?
        var warnings: [ForecastWarning] = []

        init(months count: Int) {
            toInvestments = [Double](repeating: 0, count: count)
            purchases = toInvestments
            assetAdds = toInvestments
        }
    }

    private static func idxOf(_ months: [String], _ month: String) -> Int {
        if let index = months.firstIndex(of: month) { return index }
        if let first = months.first, month < first { return 0 } // started before the forecast: applies from the start
        return -1 // after the horizon
    }

    private static func toIdx(_ months: [String], _ last: String?) -> Int {
        guard let last else { return months.count - 1 }
        if let index = months.firstIndex(of: last) { return index }
        return last < months[0] ? -1 : months.count - 1
    }

    // A manual layer an event generates (the zod defaults: enabled, no note).
    // swiftlint:disable:next function_parameter_count
    private static func layer(_ id: String, _ label: String, operation: ForecastCombineOp, amount: Double, scope: ForecastLayerScope,
                              from: String,
                              toMonth: String? = nil, updatedBy: String) -> ForecastLayer {
        ForecastLayer(id: id, label: label, scope: scope, from: from, toMonth: toMonth, updatedBy: updatedBy, operation: operation,
                      params: .manual(.init(amount: amount)))
    }

    /// JavaScript's number to text for a factor in a label: 0.8 is "0.8", 1 is "1".
    static func jsNumber(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func expand(_ config: ForecastScenarioConfig, _ months: [String], _ loanKeys: Set<String>) -> Expanded {
        let count = months.count
        var out = Expanded(months: count)
        let events = config.events.filter(\.enabled)
        // New loans first, so other events can point at them.
        var allLoanKeys = loanKeys
        for event in events {
            if case .newLoan = event.params { allLoanKeys.insert("newloan:\(event.id)") }
            if case .buyHome = event.params { allLoanKeys.insert("newloan:\(event.id)") }
        }
        func label(_ event: ForecastEvent, _ fallback: String) -> String { event.label.isEmpty ? fallback : event.label }
        func addLine(_ key: String, _ name: String, _ type: ForecastLineType, _ amounts: [Double?]) {
            out.lines.append(ForecastLineDef(key: key, label: name, type: type, group: "Events"))
            out.amounts[key] = amounts
        }
        let inflation = config.assumptions.inflationPct / 100

        for event in events {
            let start = idxOf(months, event.month)
            if start < 0 { continue } // starts after the horizon
            switch event.params {
            case .oneOff(let params):
                var cells = [Double?](repeating: nil, count: count)
                cells[start] = params.amount
                let isIn = params.direction == "in"
                addLine("ev:\(event.id)", label(event, isIn ? "One-off income" : "One-off expense"), isIn ? .income : .expense, cells)
            case .recurringItem(let params):
                let end = toIdx(months, params.toMonth)
                let rate = (params.growthPct ?? config.assumptions.inflationPct) / 100
                let cells: [Double?] = months.indices.map { index in
                    index >= start && index <= end ? round2(params.amount * pow(1 + rate, Double(index - start) / 12)) : nil
                }
                addLine("ev:\(event.id)", label(event, params.type == .income ? "New income" : "New expense"), params.type, cells)
            case .incomeChange(let params):
                let scope = params.lineKeys.isEmpty
                    ? ForecastLayerScope(lineTypes: [.income]) : ForecastLayerScope(lineKeys: params.lineKeys)
                let operation: ForecastCombineOp = params.operation == "set" ? .set : .scale
                out.layers.append(layer("event-\(event.id)", label(event, "Income change"), operation: operation, amount: params.value,
                                        scope: scope, from: months[start], toMonth: params.toMonth, updatedBy: event.updatedBy))
            case .moveMoney(let params):
                let sign: Double = params.direction == "to_investments" ? 1 : -1
                let end = params.frequency == "once" ? start : toIdx(months, params.toMonth)
                if start <= end { for index in start...end { out.toInvestments[index] += sign * params.amount } }
            case .extraDebtPayment(let params):
                guard allLoanKeys.contains(params.loanKey) else {
                    let message = "\(label(event, "Extra payment")): that loan isn't in this forecast."
                    out.warnings.append(ForecastWarning(code: "event_unknown_loan", message: message, ref: event.id))
                    continue
                }
                var arr = out.loanPlan.extras[params.loanKey] ?? [Double](repeating: 0, count: count)
                let end = params.frequency == "once" ? start : toIdx(months, params.toMonth)
                if start <= end { for index in start...end { arr[index] += params.amount } }
                out.loanPlan.extras[params.loanKey] = arr
            case .refinance(let params):
                guard allLoanKeys.contains(params.loanKey) else {
                    let message = "\(label(event, "Refinance")): that loan isn't in this forecast."
                    out.warnings.append(ForecastWarning(code: "event_unknown_loan", message: message, ref: event.id))
                    continue
                }
                out.loanPlan.refinances[params.loanKey] = Refinance(idx: start, annualRatePct: params.annualRatePct,
                                                                    termMonths: params.termMonths,
                                                               label: label(event, "Refinance"))
            case .newLoan(let params):
                out.loanPlan.newLoans.append(NewLoanPlan(key: "newloan:\(event.id)", label: label(event, "New loan"),
                                                         principal: params.principal, annualRatePct: params.annualRatePct,
                                                         termMonths: params.termMonths, startIdx: start,
                                                         cashIn: params.cashIn))
            case .buyHome(let params):
                let down = min(params.downPayment, params.price)
                out.purchases[start] += down
                out.assetAdds[start] += params.price
                if params.price - down > 0.005 {
                    out.loanPlan.newLoans.append(NewLoanPlan(key: "newloan:\(event.id)", label: "\(label(event, "Home")): mortgage",
                                                             principal: round2(params.price - down), annualRatePct: params.mortgageRatePct,
                                                             termMonths: params.mortgageTermMonths, startIdx: start, cashIn: false))
                }
                if params.yearlyCostsPct > 0 {
                    let monthly = (params.price * params.yearlyCostsPct) / 100 / 12
                    addLine("ev:\(event.id):costs", "\(label(event, "Home")): tax, insurance, upkeep", .expense,
                            months.indices.map { index in
                                index >= start ? round2(monthly * pow(1 + inflation, Double(index - start) / 12)) : nil
                            })
                }
                if !params.stopLineKeys.isEmpty {
                    out.layers.append(layer("event-\(event.id)-stop", "\(label(event, "Home")): stops", operation: .set, amount: 0,
                                            scope: ForecastLayerScope(lineKeys: params.stopLineKeys), from: months[start],
                                            updatedBy: event.updatedBy))
                }
            case .retire(let params):
                if out.retirement != nil {
                    let message = "Only the first retirement is used."
                    out.warnings.append(ForecastWarning(code: "event_two_retirements", message: message, ref: event.id))
                    continue
                }
                let name = label(event, "Retire")
                out.retirement = RetirementPlan(idx: start, label: name, withdrawal: params.withdrawal)
                let scope = params.stopIncomeLineKeys.isEmpty
                    ? ForecastLayerScope(lineTypes: [.income]) : ForecastLayerScope(lineKeys: params.stopIncomeLineKeys)
                out.layers.append(layer("event-\(event.id)-income", "\(name): income stops", operation: .set, amount: 0, scope: scope,
                                        from: months[start], updatedBy: event.updatedBy))
                if params.spendingFactor != 1 {
                    let spendingLabel = "\(name): spending × \(jsNumber(params.spendingFactor))"
                    out.layers.append(layer("event-\(event.id)-spending", spendingLabel, operation: .scale, amount: params.spendingFactor,
                                            scope: ForecastLayerScope(lineTypes: [.expense]), from: months[start],
                                            updatedBy: event.updatedBy))
                }
                for (pensionIndex, pen) in params.pensions.enumerated() {
                    let pStart = pen.startMonth.map { idxOf(months, $0) } ?? start
                    if pStart < 0 { continue }
                    // growthPct nil: the amount is in today's money and grows with inflation from today.
                    let rate = (pen.growthPct ?? config.assumptions.inflationPct) / 100
                    let from = pen.growthPct == nil ? -1 : pStart
                    addLine("ev:\(event.id):p\(pensionIndex)", pen.label.isEmpty ? "Pension" : pen.label, .income,
                            months.indices.map { index in
                                index >= pStart ? round2(pen.amount * pow(1 + rate, Double(index - from) / 12)) : nil
                            })
                }
            case .debtStrategy(let params):
                if out.loanPlan.strategy != nil {
                    let message = "Only the first debt strategy is used."
                    out.warnings.append(ForecastWarning(code: "event_two_strategies", message: message, ref: event.id))
                    continue
                }
                out.loanPlan.strategy = Strategy(method: params.method, extraPerMonth: params.extraPerMonth, startIdx: start,
                                                 label: label(event, "Debt strategy"))
            }
        }
        // Contributions to investments stop at retirement (when asked).
        if let ret = out.retirement, let first = events.first(where: { $0.kind == "retire" }),
           case .retire(let params) = first.params, params.stopContributions {
            for index in ret.idx..<count where out.toInvestments[index] > 0 { out.toInvestments[index] = 0 }
        }
        return out
    }

    /// Monthly payment that pays `principal` off over `months` at `annualRatePct` (annuity).
    static func annuityPayment(_ principal: Double, _ annualRatePct: Double, _ months: Int) -> Double {
        let monthlyRate = annualRatePct / 100 / 12
        if months <= 0 { return principal }
        if monthlyRate == 0 { return principal / Double(months) }
        return (principal * monthlyRate) / (1 - pow(1 + monthlyRate, Double(-months)))
    }
}

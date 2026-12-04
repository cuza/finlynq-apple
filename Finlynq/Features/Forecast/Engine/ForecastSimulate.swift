// Mirrors src/lib/forecast/simulate.ts.
import Foundation

/// The simulate stage: month by month, where the money goes.
///  - Income lines add to cash, expense lines take from cash.
///  - A debt payment is the cash flow; the interest inside it accrues on the loan and is never an expense line.
///  - Investment growth is not cash. Cards are assumed paid in full each month, so card balances stay flat.
///  - Moving money between cash and investments, a down payment, or borrowing changes balances, never income or spending.
///  - When cash would go below zero: leave it negative (and warn) or sell investments to cover it (`shortfall`).
///  - After a retire event, a withdrawal strategy moves money from investments to cash (a transfer, never income).
///    Money "runs out" in the first month after retiring when cash is below zero and nothing is left to sell.
///
/// Each loan follows its schedule rows until the first month a scenario change touches it (an extra payment, a
/// refinance, a debt strategy). From then on it is amortized here: interest = balance × rate / 12, payment = its
/// monthly payment (+ extras). A loan whose schedule can't be re-amortized keeps its rows and the change is skipped
/// with a warning.
///
/// Debt strategy: a fixed order set at the start (avalanche = highest rate first, snowball = smallest balance
/// first), the extra goes to the first unpaid loan, and a paid-off loan's payment rolls into the extra. Money left
/// over in a loan's final month goes to the next loan in that same month.
nonisolated enum ForecastSimulate {
    static let eps = 0.01

    struct Output {
        var debtLineAmounts: [String: [Double]]
        var debtLines: [(key: String, label: String)]
        var totals: ForecastTotals
        var opening: ForecastOpeningBalances
        var balances: ForecastSeriesBlock
        var loans: [ForecastResult.Loan]
        var milestones: [ForecastMilestone]
        var warnings: [ForecastWarning]
        var retirement: Retirement?
    }

    struct Retirement {
        var idx: Int
        var investmentsAtRetirement: Double
        var netWorthAtRetirement: Double
        var runsOutMonth: String?
    }

    static func openingBalances(_ inputs: ForecastInputs) -> ForecastOpeningBalances {
        var cash = 0.0, investments = 0.0, otherAssets = 0.0, otherLiabilities = 0.0
        for account in inputs.accounts {
            switch account.pool {
            case .cash: cash += account.balance
            case .investments: investments += account.balance
            case .otherAssets: otherAssets += account.balance
            case .otherLiabilities: otherLiabilities += -account.balance // owed = −balance
            case .loans: break
            }
        }
        let loans = inputs.loans.reduce(0) { $0 + $1.openingBalance }
        return ForecastOpeningBalances(cash: round2(cash), investments: round2(investments), otherAssets: round2(otherAssets),
                                       loans: round2(loans),
                               otherLiabilities: round2(otherLiabilities),
                               netWorth: round2(cash + investments + otherAssets - loans - otherLiabilities))
    }

}

nonisolated extension ForecastSimulate {
    final class LoanState {
        let key: String
        let accountId: Int?
        let label: String
        let isNew: Bool
        var openingBalance: Double
        var balance: Double
        let rows: [String: ForecastLoanInput.Month]?
        let fixedPayment: Double?
        var annualRatePct: Double
        var monthlyPayment: Double
        var residual: Double
        let reamortizable: Bool
        /// Month index from which this loan is amortized here instead of following its rows.
        var amortizeFrom: Int
        /// New loans: month index the loan starts (balance before it is 0).
        let startIdx: Int
        let cashIn: Bool
        var payoffMonth: String?
        var interestTotal = 0.0
        var amounts: [Double]
        var active: Bool

        init(input loan: ForecastLoanInput, months count: Int) {
            key = "debt:\(loan.accountId)"
            accountId = loan.accountId
            label = loan.label
            isNew = false
            openingBalance = loan.openingBalance
            balance = loan.openingBalance
            rows = loan.months
            fixedPayment = loan.fixedPayment
            annualRatePct = loan.terms?.annualRatePct ?? 0
            monthlyPayment = loan.terms?.monthlyPayment ?? loan.fixedPayment ?? 0
            residual = loan.terms?.residual ?? 0
            reamortizable = loan.terms?.reamortizable ?? false
            amortizeFrom = .max
            startIdx = 0
            cashIn = false
            amounts = [Double](repeating: 0, count: count)
            active = true
        }

        init(plan newLoan: ForecastEvents.NewLoanPlan, months count: Int) {
            key = newLoan.key
            accountId = nil
            label = newLoan.label
            isNew = true
            openingBalance = 0
            balance = 0
            rows = nil
            fixedPayment = nil
            annualRatePct = newLoan.annualRatePct
            monthlyPayment = round2(ForecastEvents.annuityPayment(newLoan.principal, newLoan.annualRatePct, newLoan.termMonths))
            residual = 0
            reamortizable = true
            amortizeFrom = newLoan.startIdx + 1
            startIdx = newLoan.startIdx
            cashIn = newLoan.cashIn
            amounts = [Double](repeating: 0, count: count)
            active = false
        }
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity function_parameter_count
    static func simulate(_ inputs: ForecastInputs, _ config: ForecastScenarioConfig, _ months: [String],
                         _ planned: ForecastOrderedMap<[Double?]>,
                         _ typeOf: [String: ForecastLineType], _ expanded: ForecastEvents.Expanded) -> Output {
        let opening = openingBalances(inputs)
        let count = months.count
        let zeros = [Double](repeating: 0, count: count)
        var totals = ForecastTotals(months: count)
        var balances = ForecastSeriesBlock(cash: zeros, investments: zeros, otherAssets: zeros, loans: zeros, otherLiabilities: zeros,
                                   netWorth: zeros)
        var warnings = expanded.warnings
        var plan = expanded.loanPlan

        // Loan states
        var loans = inputs.loans.map { LoanState(input: $0, months: count) }
        loans += plan.newLoans.map { LoanState(plan: $0, months: count) }
        let byKey = Dictionary(loans.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        let principalOf = Dictionary(plan.newLoans.map { ($0.key, $0.principal) }, uniquingKeysWith: { _, last in last })

        // When does each existing loan switch to amortizing here?
        func switchAt(_ loan: LoanState, _ idx: Int, _ why: String) -> Bool {
            if !loan.reamortizable {
                warnings.append(ForecastWarning(
                    code: "loan_not_reamortizable",
                    message: "\(loan.label): \(why) is skipped, because its schedule is typed by hand, uses a flat or total "
                        + "interest amount, or the account has several loans.",
                    ref: loan.key))
                return false
            }
            loan.amortizeFrom = min(loan.amortizeFrom, idx)
            return true
        }
        for (key, arr) in plan.extras.entries {
            let first = arr.firstIndex { $0 > 0 }
            if let loan = byKey[key], let first, !loan.isNew, !switchAt(loan, first, "the extra payment") { plan.extras[key] = nil }
        }
        var refis = ForecastOrderedMap<ForecastEvents.Refinance>()
        for (key, refi) in plan.refinances.entries {
            guard let loan = byKey[key] else { continue }
            if loan.isNew || switchAt(loan, refi.idx, "the refinance") { refis[key] = refi }
        }
        // Strategy: participating loans, fixed order at the start.
        var strategyOrder: [LoanState] = []
        let strat = plan.strategy
        if let strat {
            strategyOrder = loans.filter { loan in
                if loan.isNew { return true }
                if loan.balance <= eps && (loan.rows?.isEmpty ?? true) { return false }
                return switchAt(loan, strat.startIdx, "the debt strategy")
            }
        }

        // Month loop
        var cash = opening.cash
        var investments = opening.investments
        var otherAssets = opening.otherAssets
        let invMonthly = pow(1 + config.assumptions.investmentReturnPct / 100, 1.0 / 12)
        let assetMonthly = pow(1 + config.assumptions.otherAssetGrowthPct / 100, 1.0 / 12)
        var milestones: [ForecastMilestone] = []
        var cashNegativeSeen = false
        var depletedSeen = opening.investments <= eps
        var debtFreeSeen = !loans.contains { $0.balance > eps } && plan.newLoans.isEmpty
        var freedPool = 0.0
        var orderFixed = false
        let ret = expanded.retirement
        var retireState: Retirement?
        var fixedPctAnnual = 0.0
        var shortWarned = false
        let inflMonthly = pow(1 + config.assumptions.inflationPct / 100, 1.0 / 12)

        for index in 0..<count {
            let month = months[index]
            var income = 0.0
            var expense = 0.0
            for (key, amounts) in planned.entries {
                guard let value = amounts[index] else { continue }
                if typeOf[key] == .income { income += value } else { expense += value }
            }

            // New loans start this month.
            var borrowed = 0.0
            for loan in loans where loan.isNew && loan.startIdx == index {
                loan.active = true
                loan.balance = principalOf[loan.key] ?? 0
                loan.openingBalance = loan.balance
                if loan.cashIn { borrowed += loan.balance }
            }
            // Refinances: new payment from the balance at the start of the month.
            for (key, refi) in refis.entries where refi.idx == index {
                guard let loan = byKey[key] else { continue }
                loan.annualRatePct = refi.annualRatePct
                loan.monthlyPayment = round2(ForecastEvents.annuityPayment(loan.balance, refi.annualRatePct, refi.termMonths))
                loan.residual = 0
            }
            // Strategy order is fixed at its first month, from the balances then.
            if let strat, !orderFixed, index >= strat.startIdx {
                strategyOrder = stableSorted(strategyOrder) { lhs, rhs in
                    strat.method == "avalanche" ? rhs.annualRatePct - lhs.annualRatePct : lhs.balance - rhs.balance
                }
                orderFixed = true
            }

            var debtPay = 0.0
            var interest = 0.0
            var room: [String: Double] = [:] // what each amortized loan can still take this month
            for loan in loans where loan.active {
                var pay = 0.0
                if index < loan.amortizeFrom {
                    if let row = loan.rows?[month] {
                        pay = row.payment
                        interest += row.interest
                        loan.interestTotal += row.interest
                        loan.balance = row.balance
                    } else if let fixed = loan.fixedPayment, loan.balance > eps {
                        pay = min(fixed, loan.balance)
                        loan.balance -= pay
                    }
                } else if loan.balance > eps {
                    let int = (loan.balance * loan.annualRatePct) / 100 / 12
                    let owedNow = loan.balance + int
                    pay = min(owedNow - min(loan.residual, loan.balance), loan.monthlyPayment)
                    if pay < 0 { pay = 0 }
                    let extra = plan.extras[loan.key]?[index] ?? 0
                    let extraPaid = min(extra, max(0, owedNow - pay))
                    pay += extraPaid
                    interest += int
                    loan.interestTotal += int
                    loan.balance = owedNow - pay
                    room[loan.key] = max(0, loan.balance)
                }
                loan.amounts[index] = round2(pay)
                debtPay += pay
            }

            // Debt strategy: the extra + freed payments, in order, leftovers to the next.
            if let strat, index >= strat.startIdx {
                var pool = strat.extraPerMonth + freedPool
                for loan in strategyOrder {
                    if pool <= eps { break }
                    if !loan.active || loan.balance <= eps || index < loan.amortizeFrom { continue }
                    let take = min(pool, room[loan.key] ?? loan.balance)
                    if take <= 0 { continue }
                    loan.balance -= take
                    loan.amounts[index] = round2(loan.amounts[index] + take)
                    debtPay += take
                    pool -= take
                }
            }

            for loan in loans where loan.active && loan.payoffMonth == nil && loan.openingBalance > eps && loan.balance <= eps {
                loan.payoffMonth = month
                milestones.append(ForecastMilestone(kind: .loanPaidOff, month: month, label: "\(loan.label) paid off", ref: loan.key))
                if let strat, index >= strat.startIdx, strategyOrder.contains(where: { $0 === loan }) { freedPool += loan.monthlyPayment }
            }

            if let ret, index == ret.idx {
                // What there is on the day of retiring (end of the month before).
                let inv0 = index == 0 ? opening.investments : balances.investments[index - 1]
                let nw0 = index == 0 ? opening.netWorth : balances.netWorth[index - 1]
                retireState = Retirement(idx: index, investmentsAtRetirement: round2(inv0), netWorthAtRetirement: round2(nw0),
                                         runsOutMonth: nil)
                if case .fixedPct(let pct, _) = ret.withdrawal { fixedPctAnnual = (inv0 * pct) / 100 }
            }

            let toInv = expanded.toInvestments[index]
            let purchase = expanded.purchases[index]
            cash += income - expense - debtPay - purchase + borrowed
            investments *= invMonthly
            otherAssets = otherAssets * assetMonthly + expanded.assetAdds[index]
            var moved = toInv
            if moved < 0 { moved = -min(-moved, max(0, investments)) } // can't take out more than is there
            cash -= moved
            investments += moved

            // Retirement withdrawals: investments to cash (a transfer, not income).
            var withdrawn = 0.0
            if let ret, index >= ret.idx {
                func grow(_ isOn: Bool) -> Double { isOn ? pow(inflMonthly, Double(index - ret.idx)) : 1 }
                var want = 0.0
                switch ret.withdrawal {
                case .fixedPct(_, let grows): want = (fixedPctAnnual / 12) * grow(grows)
                case .fixedAmount(let amount, let grows): want = amount * grow(grows)
                case .coverShortfall: if cash < 0 { want = -cash }
                }
                withdrawn = max(0, min(want, investments))
                investments -= withdrawn
                cash += withdrawn
                if ret.withdrawal != .coverShortfall && !shortWarned && cash < -eps && investments > 1 {
                    shortWarned = true
                    warnings.append(ForecastWarning(
                        code: "withdrawals_short",
                        message: "From \(month), the retirement withdrawals don't cover spending, so cash goes below zero while "
                            + "investments are left. Raise the withdrawal or choose \"Sell only what's needed\"."))
                }
            }

            var drawn = 0.0
            if cash < 0 && config.shortfall == .drawInvestments && investments > 0 {
                drawn = min(-cash, investments)
                investments -= drawn
                cash += drawn
            }

            let loansOwed = loans.reduce(0) { $0 + ($1.active ? max(0, $1.balance) : 0) }
            balances.cash[index] = round2(cash)
            balances.investments[index] = round2(investments)
            balances.otherAssets[index] = round2(otherAssets)
            balances.loans[index] = round2(loansOwed)
            balances.otherLiabilities[index] = opening.otherLiabilities
            balances.netWorth[index] = round2(cash + investments + otherAssets - loansOwed - opening.otherLiabilities)
            totals.income[index] = round2(income)
            totals.expense[index] = round2(expense)
            totals.debtPayment[index] = round2(debtPay)
            totals.interest[index] = round2(interest)
            totals.net[index] = round2(income - expense - debtPay)
            totals.drawn[index] = round2(drawn)
            totals.toInvestments[index] = round2(moved)
            totals.purchases[index] = round2(purchase)
            totals.borrowed[index] = round2(borrowed)
            totals.withdrawn[index] = round2(withdrawn)
            if let state = retireState, state.runsOutMonth == nil, index >= state.idx, cash < -eps, investments <= 1 {
                retireState?.runsOutMonth = month
                milestones.append(ForecastMilestone(kind: .moneyRunsOut, month: month, label: "Money runs out"))
            }

            let anyOwed = loans.contains { $0.active && $0.balance > eps }
            let futureNew = loans.contains { $0.isNew && !$0.active }
            if !debtFreeSeen && !anyOwed && !futureNew {
                debtFreeSeen = true
                milestones.append(ForecastMilestone(kind: .debtFree, month: month, label: "All loans paid off"))
            }
            if !cashNegativeSeen && cash < -eps {
                cashNegativeSeen = true
                milestones.append(ForecastMilestone(kind: .cashNegative, month: month, label: "Cash goes below zero"))
            }
            if !depletedSeen && investments <= eps {
                depletedSeen = true
                milestones.append(ForecastMilestone(kind: .investmentsDepleted, month: month, label: "Investments used up"))
            }
        }

        return Output(
            debtLineAmounts: Dictionary(loans.map { ($0.key, $0.amounts) }, uniquingKeysWith: { _, last in last }),
            debtLines: loans.filter(\.isNew).map { ($0.key, $0.label) },
            totals: totals, opening: opening, balances: balances,
            loans: loans.map {
                ForecastResult.Loan(key: $0.key, accountId: $0.accountId, label: $0.label, openingBalance: round2($0.openingBalance),
                                    payoffMonth: $0.payoffMonth, interestTotal: round2($0.interestTotal), isNew: $0.isNew)
            },
            milestones: milestones, warnings: warnings, retirement: retireState)
    }
}

/// JavaScript's `Array.prototype.sort` with a numeric comparator: stable, so equal elements keep their order.
nonisolated func stableSorted<T>(_ items: [T], by compare: (T, T) -> Double) -> [T] {
    items.enumerated().sorted { lhs, rhs in
        let order = compare(lhs.element, rhs.element)
        return order != 0 ? order < 0 : lhs.offset < rhs.offset
    }.map(\.element)
}

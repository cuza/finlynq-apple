import Foundation
import Testing
@testable import Finlynq

/// The web app's tests for the history, budget realism and scheduled layers, variants, the history quick fill,
/// blank-line explanations and reading older snapshots, case by case.
struct ForecastLayersTests {
    private func amounts(_ layers: [ForecastLayer], _ inputs: ForecastInputs = ForecastSample.layers(),
                         months: Int = 2) -> [String: [Double?]] {
        ForecastSample.amounts(ForecastSample.run(inputs, .with(months, layers: layers)))
    }

    // MARK: History

    @Test func historyFillsUnbudgetedLinesFromTheAverage() {
        let lines = amounts([.budget(), .history(lookback: 6)])
        #expect(lines["c:2"] == [500, 500], "budget wins (fill)")
        #expect(lines["c:3"] == [50, 50], "June to November average")
        #expect(lines["c:4"] == [nil, nil], "no history: stays blank")
        #expect(lines["c:5"] == [100, 100], "600 in one of 6 months")
    }

    @Test func historyNeverPlansBelowZero() {
        var inputs = ForecastSample.layers()
        inputs.history = ["c:4": ["2026-10": -80, "2026-11": 20]]
        let layer = ForecastLayer.history(operation: .set, lookback: 2)
        #expect(amounts([layer], inputs)["c:4"] == [0, 0])
        let steps = ForecastLayers.traceCell(inputs, .with(2, layers: [layer]), "c:4", "2027-01")
        #expect(steps[0].detail?.contains("below zero so counted as 0") == true)
    }

    @Test func historyMedianAndSeasonal() {
        #expect(amounts([.history(operation: .set, lookback: 12, method: "median")])["c:5"] == [0, 0], "600 once in 12 months")
        #expect(amounts([.history(operation: .set, lookback: 12, seasonal: true)])["c:3"] == [300, 300], "January and February last year")
    }

    @Test func inflationGrowsHistoryAmountsButNeverTypedBudgets() throws {
        let inflation = ForecastAssumptions(inflationPct: 12, investmentReturnPct: 0, otherAssetGrowthPct: 0)
        let config = ForecastScenarioConfig.with(12, layers: [.budget(), .history(lookback: 6), .inflation], assumptions: inflation)
        let lines = ForecastSample.amounts(ForecastSample.run(ForecastSample.layers(), config))
        #expect(lines["c:2"]?[0] == 500)
        let heating = try #require(lines["c:3"])
        #expect(abs((heating[0] ?? 0) - 50 * pow(1.12, 1.0 / 12)) < 0.005)
        #expect(abs((heating[11] ?? 0) - 50 * 1.12) < 0.005)
    }

    // MARK: Budget realism and scheduled

    private func realism(minMonths: Int = 2) -> ForecastLayer {
        ForecastLayer(id: "real", label: "Realism", operation: .scale,
                      params: .budgetRealism(.init(lookbackMonths: 6, minMonths: minMonths)))
    }

    @Test func realismScalesABudgetByActualAgainstBudget() {
        #expect(amounts([.budget(), realism()])["c:2"] == [550, 550], "550 spent against 500 budgeted")
        let steps = ForecastLayers.traceCell(ForecastSample.layers(), .with(2, layers: [.budget(), realism()]), "c:2", "2027-01")
        #expect(steps[1].before == 500 && steps[1].after == 550 && steps[1].detail == "actual was 110% of budget over 6 months")
    }

    @Test func realismLeavesALineAloneWithoutEnoughBudgetedMonths() {
        let lines = amounts([.budget(), realism(minMonths: 7)])
        #expect(lines["c:2"] == [500, 500])
        #expect(lines["c:1"] == [5000, 5000], "no past budget at all")
    }

    @Test func scheduledFloorsLinesAndFillsUnbudgetedOnes() {
        let scheduled = ForecastLayer(id: "sched", label: "Scheduled", operation: .floor, params: .scheduled)
        let lines = amounts([.budget(), scheduled])
        #expect(lines["c:4"] == [15, 15])
        #expect(lines["c:2"] == [500, 500], "500 budget beats 20 scheduled")
    }

    // MARK: Variants

    private let parent = ForecastScenarioConfig.baseline(horizonMonths: 60)

    @Test func variantRoundTripsThroughDiffAndApply() {
        var edited = parent
        edited.horizonMonths = 120
        edited.assumptions.investmentReturnPct = 7
        var budgetOff = parent.layers[0]
        budgetOff.enabled = false
        edited.layers = [parent.layers[1], budgetOff, .history("hist", lookback: 12)]
        let patch = ForecastVariants.diffFromParent(parent, edited)
        #expect(patch.horizonMonths == 120)
        #expect(patch.assumptions == .init(investmentReturnPct: 7))
        #expect(Array(patch.layerOverrides.keys) == ["budget"])
        #expect(patch.addedLayers.map(\.id) == ["hist"])
        #expect(patch.order == ["inflation", "budget", "hist"])
        #expect(ForecastVariants.applyPatch(parent, patch) == edited)
    }

    @Test func anUnchangedVariantIsEmptyAndParentChangesFlowThrough() {
        #expect(ForecastVariants.isEmptyPatch(ForecastVariants.diffFromParent(parent, parent)))
        var edited = parent
        edited.assumptions.inflationPct = 3
        let patch = ForecastVariants.diffFromParent(parent, edited)
        var changedParent = parent
        changedParent.assumptions.investmentReturnPct = 9
        let applied = ForecastVariants.applyPatch(changedParent, patch).assumptions
        #expect(applied.inflationPct == 3 && applied.investmentReturnPct == 9)
    }

    @Test func removingAParentLayerIsRemembered() {
        var edited = parent
        edited.layers = [parent.layers[0]]
        let patch = ForecastVariants.diffFromParent(parent, edited)
        #expect(patch.removedLayerIds == ["inflation"])
        #expect(ForecastVariants.applyPatch(parent, patch).layers.map(\.id) == ["budget"])
    }

    @Test func resolvesVariantsOfVariantsAndSurvivesCyclesAndMissingParents() {
        var longer = parent
        longer.horizonMonths = 120
        var drawing = parent
        drawing.shortfall = .drawInvestments
        let same = ForecastVariants.diffFromParent(parent, parent)
        let docs: [Int: ForecastScenarioDoc] = [
            1: .variant(parent: .builtin, patch: ForecastVariants.diffFromParent(parent, longer)),
            2: .variant(parent: .scenario(id: 1), patch: ForecastVariants.diffFromParent(parent, drawing)),
            3: .variant(parent: .scenario(id: 3), patch: same),
            4: .variant(parent: .scenario(id: 99), patch: same)
        ]
        let resolve = { (id: Int) in ForecastVariants.resolveDoc(docs[id]!) { docs[$0] } }
        #expect(resolve(2).horizonMonths == 120 && resolve(2).shortfall == .drawInvestments)
        #expect(resolve(3) == parent)
        #expect(resolve(4) == parent)
    }

    // MARK: Quick fill

    @Test func historyFillGoesRightAfterTheBudgetBeforeInflation() throws {
        let config = ForecastQuickFill.withHistoryFill(.baseline(horizonMonths: 2))
        #expect(config.layers.map(\.kind) == ["budget", "history", "growth"])
        let history = config.layers[1]
        #expect(history.id == ForecastQuickFill.layerId && history.operation == .fill && history.enabled)
        guard case .history(let params) = history.params else { throw CancellationError() }
        #expect(params.lookbackMonths == 12)
        #expect(ForecastQuickFill.hasHistoryFill(config))
    }

    @Test func historyFillSwitchesAnExistingHistoryLayerBackOn() {
        var base = ForecastScenarioConfig.baseline(horizonMonths: 2)
        base.layers.append(.history("mine", lookback: 3, enabled: false))
        let config = ForecastQuickFill.withHistoryFill(base)
        #expect(config.layers.filter { $0.kind == "history" }.count == 1)
        #expect(config.layers.first { $0.id == "mine" }?.enabled == true)
    }

    @Test func historyFillLeavesAConfigThatAlreadyFills() {
        let once = ForecastQuickFill.withHistoryFill(.baseline(horizonMonths: 2))
        #expect(ForecastQuickFill.withHistoryFill(once) == once)
        var empty = ForecastScenarioConfig.baseline(horizonMonths: 2)
        empty.layers = []
        #expect(ForecastQuickFill.withHistoryFill(empty).layers.map(\.kind) == ["history"], "first when there is no budget layer")
    }

    @Test func mostlyBlankAndThePreviewOfFillingFromHistory() {
        var winterless = ForecastSample.layers()
        winterless.history["c:3"] = Dictionary(uniqueKeysWithValues: ForecastSample.history12.map { ($0, 120) })
        var config = ForecastScenarioConfig.baseline(horizonMonths: 2)
        config.assumptions.inflationPct = 0
        let before = ForecastSample.run(winterless, config)
        #expect(ForecastQuickFill.valueableLines(winterless).count == 5)
        #expect(before.blankLines.map(\.key).sorted() == ["c:3", "c:4", "c:5"])
        #expect(ForecastQuickFill.isMostlyBlank(winterless, config, before))

        let filled = ForecastQuickFill.withHistoryFill(config)
        let after = ForecastSample.run(winterless, filled)
        #expect(!ForecastQuickFill.isMostlyBlank(winterless, filled, after), "history on: never mostly blank")
        let preview = ForecastQuickFill.preview(before: before, after: after)
        #expect(preview.filled == 2 && preview.blankBefore == 3 && preview.monthlyIncome == 5000)
        #expect(abs(preview.monthlySpending - (500 + 120 + 50)) < 1e-6, "budget wins for groceries; gifts 600 / 12")
    }

    @Test func notMostlyBlankWithFewerThanThreeBlankLines() {
        var inputs = ForecastSample.layers()
        inputs.budget = ["c:1": ForecastSample.series(["2027-01": 5000]), "c:2": ForecastSample.series(["2027-01": 500]),
                         "c:3": ForecastSample.series(["2027-01": 100])]
        let config = ForecastScenarioConfig.baseline(horizonMonths: 2)
        #expect(!ForecastQuickFill.isMostlyBlank(inputs, config, ForecastSample.run(inputs, config)))
    }

    // MARK: Blank lines

    private let blank: [ForecastResult.BlankLine] = [
        .init(key: "c:1", label: "Rideshare", type: .expense), .init(key: "c:2", label: "Car payment", type: .expense),
        .init(key: "c:3", label: "Gifts", type: .expense)
    ]

    private func blankInputs(start: String, current: [String: Double]? = nil, history: Int = 24) -> ForecastInputs {
        var inputs = ForecastSample.inputs(startMonth: start, lines: [], accounts: [])
        inputs.currentMonthBudget = current
        inputs.historyMonths = Array(ForecastSample.months("2024-01", 24).prefix(history))
        return inputs
    }

    @Test func namesLinesBudgetedForThisMonthOnly() {
        let explained = ForecastBlankLines.explain(blank, inputs: blankInputs(start: "2026-04", current: ["c:1": 50, "c:2": 400]),
                                                   layers: [.budget()])
        #expect(explained.startMonth == "2026-04" && explained.currentMonth == "2026-03")
        #expect(explained.thisMonthOnly == ["Rideshare", "Car payment"])
        #expect(explained.historyLookback == nil)
    }

    @Test func crossesAYearBoundaryForTheCurrentMonth() {
        let explained = ForecastBlankLines.explain(blank, inputs: blankInputs(start: "2027-01"), layers: [])
        #expect(explained.currentMonth == "2026-12" && explained.thisMonthOnly.isEmpty)
    }

    @Test func reportsTheLookbackOfAnEnabledHistoryLayerCappedAtWhatIsLoaded() {
        let inputs = blankInputs(start: "2026-04")
        #expect(ForecastBlankLines.explain(blank, inputs: inputs, layers: [.budget(), .history(lookback: 6)]).historyLookback == 6)
        #expect(ForecastBlankLines.explain(blank, inputs: inputs, layers: [.budget(), .history(enabled: false)]).historyLookback == nil)
        let short = blankInputs(start: "2026-04", history: 3)
        #expect(ForecastBlankLines.explain(blank, inputs: short, layers: [.history(lookback: 12)]).historyLookback == 3)
    }

    @Test func notesStripKeysAndDismissal() {
        let notes = ["warn:scheduled_excluded::1 category", "left:c:9:covered"]
        let keys = ForecastBlankLines.noteKeys(blank: ["c:1", "c:2", "c:1"], notes: notes)
        #expect(keys == ["blank:c:1", "blank:c:2", "left:c:9:covered", "warn:scheduled_excluded::1 category"])
        #expect(ForecastBlankLines.areNotesDismissed(keys, dismissed: keys))
        let warningsOnly = ForecastBlankLines.noteKeys(blank: [], notes: notes)
        #expect(ForecastBlankLines.areNotesDismissed(warningsOnly, dismissed: warningsOnly))
        let newBlank = ForecastBlankLines.noteKeys(blank: ["c:1", "c:2", "g:Food"], notes: notes)
        #expect(!ForecastBlankLines.areNotesDismissed(newBlank, dismissed: keys))
        let newWarning = ForecastBlankLines.noteKeys(blank: ["c:1", "c:2"], notes: notes + ["warn:cash_negative::x"])
        #expect(!ForecastBlankLines.areNotesDismissed(newWarning, dismissed: keys))
        #expect(ForecastBlankLines.areNotesDismissed(ForecastBlankLines.noteKeys(blank: ["c:1"], notes: []), dismissed: keys))
        #expect(!ForecastBlankLines.areNotesDismissed([], dismissed: keys))
        #expect(!ForecastBlankLines.areNotesDismissed(keys, dismissed: []))
    }

    // MARK: Older snapshots

    @Test func anOlderSnapshotReadsWithNeutralValuesForLaterFields() throws {
        var inputs = ForecastSample.inputs(lines: [ForecastSample.line("c:1", "Salary", .income, "Pay"),
                                                   ForecastSample.line("c:2", "Groceries", .expense, "Food")],
                                           budget: ["c:1": ForecastSample.series(["2027-01": 5000]),
                                                    "c:2": ForecastSample.series(["2027-01": 500])],
                                           accounts: [ForecastSample.account(1, "Chequing", .cash, 1000)])
        inputs.maxHorizonMonths = 120
        let fresh = ForecastSample.run(inputs, .baseline(horizonMonths: 24))
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(fresh)) as? [String: Any])
        var totals = try #require(old["totals"] as? [String: Any])
        for key in ["toInvestments", "purchases", "borrowed", "withdrawn"] { totals[key] = nil }
        old["totals"] = totals
        for key in ["retirement", "birthYear", "events"] { old[key] = nil }
        let upgraded = try JSONDecoder().decode(ForecastResult.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(upgraded.totals.withdrawn == [Double](repeating: 0, count: 24))
        #expect(upgraded.retirement == nil && upgraded.events.isEmpty)
        #expect(ForecastEngine.yearlyView(upgraded).balances.netWorth == ForecastEngine.yearlyView(fresh).balances.netWorth)
        #expect(ForecastCompare.compareResults(fresh, upgraded).endNetWorth.diff == 0)

        let year = ForecastSample.run(inputs, .baseline(horizonMonths: 12))
        let current = try JSONDecoder().decode(ForecastResult.self, from: JSONEncoder().encode(year))
        #expect(current == year, "a current result keeps its values")
    }
}

import Foundation
import Testing
@testable import Finlynq

private final class BundleToken {}

/// `forecast-goldens.json` holds results of the web app's forecast engine for these inputs and scenarios: the
/// baseline, each event type alone and all together, inflation on and off, rolling and calendar years, 50 years, a
/// variant and retirement withdrawals. The port must match them to the cent in every month.
nonisolated private enum Goldens {
    struct Case: Decodable {
        let name: String
        let inputs: String
        let config: ForecastScenarioConfig
        let result: ForecastResult
        let yearly: Yearly?
    }

    struct Yearly: Decodable {
        let rolling: YearlyView
        let calendar: YearlyView
    }

    struct YearlyLine: Decodable {
        let key: String
        let amounts: [Double?]
    }

    struct YearlyView: Decodable {
        let years: [String]
        let labels: [String]
        let monthCounts: [Int]
        let endMonths: [String]
        let lines: [YearlyLine]
        let totals: [String: [Double]]
        let balances: [String: [Double]]
        let deflator: [Double]
    }

    struct Pair: Decodable {
        // swiftlint:disable:next identifier_name
        let a: Double?
        // swiftlint:disable:next identifier_name
        let b: Double?
        let diff: Double?
    }

    struct ComparedLine: Decodable {
        let key: String
        let label: String
        let totalA: Double?
        let totalB: Double?
        let diff: Double?
    }

    struct Shift: Decodable {
        let kind: String
        let monthA: String?
        let monthB: String?
    }

    struct Comparison: Decodable {
        let months: [String]
        let balances: [String: [Pair]]
        let lines: [ComparedLine]
        let milestones: [Shift]
        let endNetWorth: Pair
        let interest: Pair
    }

    struct Compared: Decodable {
        // swiftlint:disable:next identifier_name
        let a: String
        // swiftlint:disable:next identifier_name
        let b: String
        let comparison: Comparison
    }

    struct File: Decodable {
        let inputs: [String: ForecastInputs]
        let cases: [Case]
        let comparisons: [Compared]
    }

    static let file: File? = {
        guard let url = Bundle(for: BundleToken.self).url(forResource: "forecast-goldens", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(File.self, from: data)
    }()

    static var names: [String] { file?.cases.map(\.name) ?? [] }
}

struct ForecastParityTests {
    private func same(_ mine: [Double], _ theirs: [Double], _ what: String) {
        #expect(mine.count == theirs.count, "\(what): month count")
        if let month = zip(mine, theirs).enumerated().first(where: { abs($0.element.0 - $0.element.1) > 0.001 })?.offset {
            Issue.record("\(what) differs in month \(month): \(mine[month]) against \(theirs[month])")
        }
    }

    private func same(_ mine: [Double?], _ theirs: [Double?], _ what: String) {
        same(mine.map { $0 ?? -.infinity }, theirs.map { $0 ?? -.infinity }, what)
    }

    private func totals(_ totals: ForecastTotals) -> [String: [Double]] {
        ["income": totals.income, "expense": totals.expense, "debtPayment": totals.debtPayment, "interest": totals.interest,
         "net": totals.net, "drawn": totals.drawn, "toInvestments": totals.toInvestments, "purchases": totals.purchases,
         "borrowed": totals.borrowed, "withdrawn": totals.withdrawn]
    }

    private func balances(_ block: ForecastSeriesBlock) -> [String: [Double]] {
        Dictionary(uniqueKeysWithValues: ForecastCompare.series(block))
    }

    @Test func goldensLoad() {
        #expect(Goldens.names.count > 40)
        #expect(Goldens.names.contains("events-all-50y"))
    }

    @Test(arguments: Goldens.names)
    func matchesTheWebEngine(name: String) throws {
        let file = try #require(Goldens.file)
        let golden = try #require(file.cases.first { $0.name == name })
        let inputs = try #require(file.inputs[golden.inputs])
        let mine = ForecastEngine.runForecast(inputs, golden.config, computedAt: golden.result.computedAt)
        let theirs = golden.result
        #expect(mine.months == theirs.months)
        #expect(mine.lines.map(\.key) == theirs.lines.map(\.key))
        for (line, expected) in zip(mine.lines, theirs.lines) {
            #expect(line.label == expected.label && line.type == expected.type && line.group == expected.group, "\(line.key)")
            #expect(abs(line.total - expected.total) < 0.001, "\(line.key) total")
            same(line.amounts, expected.amounts, "line \(line.key)")
        }
        for (key, series) in totals(theirs.totals) { same(totals(mine.totals)[key] ?? [], series, "totals.\(key)") }
        for (key, series) in balances(theirs.balances) { same(balances(mine.balances)[key] ?? [], series, "balances.\(key)") }
        #expect(mine.opening == theirs.opening)
        #expect(mine.loans == theirs.loans)
        #expect(mine.milestones == theirs.milestones)
        #expect(mine.warnings == theirs.warnings)
        #expect(mine.retirement == theirs.retirement)
        #expect(mine.blankLines == theirs.blankLines)
        #expect(mine.layers == theirs.layers && mine.events == theirs.events)
        #expect(mine.assumptions == theirs.assumptions && mine.shortfall == theirs.shortfall && mine.birthYear == theirs.birthYear)
        // Not rounded: equal to the last few bits (whole-year powers can differ in the last one).
        #expect(zip(mine.deflator, theirs.deflator).allSatisfy { abs($0 - $1) <= 1e-12 * $1 })

        guard let yearly = golden.yearly else { return }
        for (mode, view) in [(ForecastEngine.YearMode.rolling, yearly.rolling), (.calendar, yearly.calendar)] {
            let mineYearly = ForecastEngine.yearlyView(mine, mode)
            #expect(mineYearly.years == view.years && mineYearly.labels == view.labels, "\(mode)")
            #expect(mineYearly.monthCounts == view.monthCounts && mineYearly.endMonths == view.endMonths, "\(mode)")
            for (line, expected) in zip(mineYearly.lines, view.lines) { same(line.amounts, expected.amounts, "\(mode) \(line.key)") }
            for (key, series) in view.totals { same(totals(mineYearly.totals)[key] ?? [], series, "\(mode) totals.\(key)") }
            for (key, series) in view.balances { same(balances(mineYearly.balances)[key] ?? [], series, "\(mode) balances.\(key)") }
            #expect(zip(mineYearly.deflator, view.deflator).allSatisfy { abs($0 - $1) <= 1e-12 * $1 })
        }
    }

    @Test func comparisonsMatchTheWebEngine() throws {
        let file = try #require(Goldens.file)
        #expect(file.comparisons.count == 2)
        for compared in file.comparisons {
            let run = { (name: String) throws -> ForecastResult in
                let golden = try #require(file.cases.first { $0.name == name })
                return ForecastEngine.runForecast(try #require(file.inputs[golden.inputs]), golden.config, computedAt: "x")
            }
            let mine = ForecastCompare.compareResults(try run(compared.a), try run(compared.b))
            let theirs = compared.comparison
            #expect(mine.months == theirs.months)
            for (key, pairs) in theirs.balances {
                let minePairs = mine.balances[key] ?? []
                same(minePairs.map(\.valueA), pairs.map(\.a), "\(key) a")
                same(minePairs.map(\.valueB), pairs.map(\.b), "\(key) b")
                same(minePairs.map(\.diff), pairs.map(\.diff), "\(key) diff")
            }
            #expect(mine.lines.map(\.key) == theirs.lines.map(\.key))
            for (line, expected) in zip(mine.lines, theirs.lines) {
                same([line.totalA, line.totalB, line.diff], [expected.totalA, expected.totalB, expected.diff], line.key)
                #expect(line.label == expected.label)
            }
            #expect(mine.milestones.map { [$0.kind.rawValue, $0.monthA, $0.monthB] }
                    == theirs.milestones.map { [$0.kind, $0.monthA, $0.monthB] })
            let end = mine.endNetWorth
            same([end.valueA, end.valueB, end.diff], [theirs.endNetWorth.a, theirs.endNetWorth.b, theirs.endNetWorth.diff], "end net worth")
            same([mine.interest.valueA, mine.interest.valueB, mine.interest.diff],
                 [theirs.interest.a ?? 0, theirs.interest.b ?? 0, theirs.interest.diff ?? 0], "interest")
        }
    }

    /// A 50-year run with every event type stays quick enough to re-run on every change.
    @Test func aFiftyYearRunWithEveryEventIsQuick() throws {
        let file = try #require(Goldens.file)
        let golden = try #require(file.cases.first { $0.name == "events-all-50y" })
        let inputs = try #require(file.inputs[golden.inputs])
        let clock = ContinuousClock()
        let elapsed = clock.measure { for _ in 0..<5 { _ = ForecastEngine.runForecast(inputs, golden.config) } }
        #expect(elapsed / 5 < .milliseconds(250))
    }
}

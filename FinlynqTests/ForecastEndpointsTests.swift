import Foundation
import Testing
@testable import Finlynq

/// The forecast calls in fixture mode: every read decodes, saves answer with the saved record, and the bodies the
/// server expects go out.
struct ForecastEndpointsTests {
    private let server = FixtureServer(set: "1")
    private var api: APIClient { APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: server) }

    private var lastBody: [String: Any] {
        let text = server.writes.last?.body ?? ""
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    @Test func runDecodesAndTheBaselineMatchesTheEngine() async throws {
        let run = try await api.forecastRun(years: 50)
        #expect(run.inputs.currency == "INR" && run.inputs.startMonth == "2026-12" && run.inputs.maxHorizonMonths == 600)
        #expect(run.scenario == .baseline(horizonMonths: 60))
        #expect(run.result.months.count == 60)
        #expect(run.inputs.loans.map(\.accountId) == [4104])
        var mine = ForecastEngine.runForecast(run.inputs, run.scenario, computedAt: run.result.computedAt)
        #expect(zip(mine.deflator, run.result.deflator).allSatisfy { abs($0 - $1) <= 1e-12 })
        mine.deflator = run.result.deflator
        #expect(mine == run.result, "the fixture's baseline is what the engine computes")
    }

    @Test func scenariosRevisionsAndSnapshotsDecode() async throws {
        let list = try await api.forecastScenarios()
        #expect(list.scenarios.map(\.name) == ["Retire at 55", "Retire at 60"] && !list.locked)
        let base = try await api.forecastScenario(id: 1)
        let variant = try await api.forecastScenario(id: 2)
        #expect(base.kind == "base" && variant.kind == "variant" && variant.parent == .scenario(id: 1))
        let baseConfig = try #require(base.config)
        let kinds = Set(baseConfig.events.map(\.kind))
        #expect(kinds.isSuperset(of: ["retire", "one_off", "move_money", "extra_debt_payment", "recurring_item"]))
        // The variant's stored differences, applied to its parent, give the settings the server resolved.
        guard case .variant(_, let patch) = try #require(variant.doc) else { throw CancellationError() }
        #expect(ForecastVariants.applyPatch(baseConfig, patch) == variant.config)
        #expect(variant.config?.events.first { $0.kind == "retire" }?.month == "2040-01")
        #expect(try await api.forecastRevisions(scenarioId: 1).map(\.version) == [3, 2, 1])
        let snapshots = try await api.forecastSnapshots()
        #expect(snapshots.snapshots.count == 1)
        let snapshot = try await api.forecastSnapshot(id: 1)
        #expect(snapshot.result?.months.count == snapshot.months && snapshot.config == .baseline(horizonMonths: 60))
        #expect(try await api.birthYear() == 1985)
    }

    @Test func savingAVariantSendsItsDifferencesAndGetsTheResolvedSettings() async throws {
        let parent = try #require(try await api.forecastScenario(id: 1).config)
        var edited = parent
        edited.horizonMonths = 600
        let patch = ForecastVariants.diffFromParent(parent, edited)
        let doc = ForecastScenarioDoc.variant(parent: .scenario(id: 1), patch: patch)
        let saved = try await api.createForecastScenario(name: "Retire at 60, 50 years", doc: doc)
        #expect(saved.id == 3 && saved.version == 1 && saved.kind == "variant")
        #expect(saved.config == edited)
        #expect(server.writes.last?.method == "POST" && server.writes.last?.path == "/api/forecast/scenarios")
        let sentDoc = try #require(lastBody["doc"] as? [String: Any])
        #expect(sentDoc["kind"] as? String == "variant")
        #expect((sentDoc["patch"] as? [String: Any])?["horizonMonths"] as? Int == 600)
    }

    @Test func updatingChecksTheVersionAndBumpsIt() async throws {
        let updated = try await api.updateForecastScenario(id: 1, name: "Retire early", expectedVersion: 3, summary: "Renamed")
        #expect(updated.name == "Retire early" && updated.version == 4)
        #expect(lastBody["expectedVersion"] as? Int == 3 && lastBody["doc"] == nil)
        do {
            _ = try await api.updateForecastScenario(id: 1, name: "Stale", expectedVersion: 1)
            Issue.record("a stale version should fail")
        } catch APIError.server(let status, _, let code) {
            #expect(status == 409 && code == "version_conflict")
        }
        let reverted = try await api.revertForecastScenario(id: 1, toVersion: 2, expectedVersion: 3)
        #expect(reverted.version == 4)
        #expect(lastBody["toVersion"] as? Int == 2)
    }

    @Test func deletingAParentWithVariantsIsRefused() async throws {
        await #expect(throws: APIError.self) { try await api.deleteForecastScenario(id: 1) }
        try await api.deleteForecastScenario(id: 2)
        try await api.deleteForecastSnapshot(id: 1)
        #expect(server.writes.map(\.method) == ["DELETE", "DELETE", "DELETE"])
    }

    @Test func freezingASnapshotSendsTheResultAndConfig() async throws {
        let run = try await api.forecastRun()
        let summary = try await api.createForecastSnapshot(name: "Before the raise", scenarioId: nil, result: run.result,
                                                           config: run.scenario)
        #expect(summary.id == 2 && summary.name == "Before the raise" && summary.months == 60 && summary.currency == "INR")
        #expect(lastBody["scenarioId"] == nil)
        let sent = try #require(lastBody["result"] as? [String: Any])
        let decoded = try JSONDecoder().decode(ForecastResult.self, from: JSONSerialization.data(withJSONObject: sent))
        #expect(decoded == run.result, "a result survives the round trip")
        #expect(try await api.setBirthYear(1984) == 1984)
        #expect(lastBody["birthYear"] as? Int == 1984)
    }

    @Test func configsEncodeTheWayTheServerReadsThem() throws {
        let item = ForecastEvent(id: "kid", month: "2027-06", params: .recurringItem(.init(type: .expense, amount: 900, growthPct: nil)))
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        let params = try #require(json["params"] as? [String: Any])
        #expect(json["kind"] as? String == "recurring_item")
        #expect(params["growthPct"] is NSNull, "null means inflation; a missing one would read as flat")
        let change = ForecastEvent(id: "gap", month: "2027-04",
                                   params: .incomeChange(.init(operation: "set", value: 0, toMonth: "2027-06")))
        let changeJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(change)) as? [String: Any]
        let changeParams = try #require(changeJSON?["params"] as? [String: Any])
        #expect(changeParams["op"] as? String == "set" && changeParams["to"] as? String == "2027-06")
        let baseline = try JSONDecoder().decode(ForecastScenarioConfig.self, from: JSONEncoder().encode(ForecastScenarioConfig.baseline()))
        #expect(baseline == .baseline())
    }
}

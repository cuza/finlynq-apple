import Foundation
import Testing
@testable import Finlynq

/// The forecast page's model against the fixture server: unsaved-changes tracking, what saves and Save As send, a save
/// that meets a newer version, and the settings kept on this device.
@MainActor
struct ForecastModelTests {
    private let server = FixtureServer(set: "1")
    private let defaults: UserDefaults

    init() {
        let suite = "ForecastModelTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func loaded() async -> ForecastModel {
        let api = APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: server)
        let model = ForecastModel(api: api, defaults: defaults)
        await model.load()
        await model.settle()
        return model
    }

    private var lastBody: [String: Any] {
        let text = server.writes.last?.body ?? ""
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    @Test func editsMarkTheScenarioUnsavedUntilItIsOpenedAgain() async throws {
        let model = await loaded()
        #expect(model.open?.id == nil && model.open?.name == "Baseline")
        #expect(!model.isDirty && model.result?.months.count == 60)
        model.config?.horizonMonths = 120
        #expect(model.isDirty)
        model.config?.horizonMonths = 60
        #expect(!model.isDirty, "changing it back is no change")
        await model.openScenario(1)
        #expect(model.open?.name == "Retire at 60" && model.open?.version == 3 && !model.isDirty)
        model.removeEvent(try #require(model.config?.events.first).id)
        #expect(model.isDirty)
        await model.openScenario(nil)
        #expect(!model.isDirty && model.config == model.baseline)
    }

    @Test func savingAVariantSendsItsDifferencesAndTheVersionItStartedFrom() async throws {
        let model = await loaded()
        await model.openScenario(2)
        #expect(model.open?.kind == "variant" && model.open?.parent == .scenario(id: 1))
        // The parent's settings arrive after the variant opens.
        for _ in 0..<50 where model.open?.parentConfig == nil { try await Task.sleep(for: .milliseconds(20)) }
        model.config?.assumptions.inflationPct = 3
        #expect(await model.save())
        let write = try #require(server.writes.last)
        #expect(write.method == "PUT" && write.path == "/api/forecast/scenarios/2")
        #expect(lastBody["expectedVersion"] as? Int == 1)
        let doc = try #require(lastBody["doc"] as? [String: Any])
        let patch = try #require(doc["patch"] as? [String: Any])
        #expect(doc["kind"] as? String == "variant")
        #expect((patch["assumptions"] as? [String: Any])?["inflationPct"] as? Double == 3)
        #expect(model.open?.version == 2 && !model.isDirty)
    }

    @Test func saveAsMakesAVariantOrAFullCopy() async throws {
        let model = await loaded()
        await model.openScenario(1)
        model.config?.horizonMonths = 600
        #expect(await model.saveAs(name: "Retire at 60, 50 years", asVariant: true))
        let variant = try #require(lastBody["doc"] as? [String: Any])
        #expect(variant["kind"] as? String == "variant")
        #expect((variant["parent"] as? [String: Any])?["id"] as? Int == 1)
        #expect((variant["patch"] as? [String: Any])?["horizonMonths"] as? Int == 600)
        #expect(model.open?.id == 3 && model.open?.name == "Retire at 60, 50 years" && !model.isDirty)
        #expect(model.scenarios.contains { $0.id == 3 }, "the new scenario is listed before the list reloads")

        model.config?.assumptions.investmentReturnPct = 7
        #expect(await model.saveAs(name: "A copy", asVariant: false))
        let copy = try #require(lastBody["doc"] as? [String: Any])
        #expect(copy["kind"] as? String == "base")
        #expect((copy["config"] as? [String: Any])?["horizonMonths"] as? Int == 600)
    }

    @Test func aSaveThatMeetsANewerVersionAsksInsteadOfOverwriting() async throws {
        let model = await loaded()
        await model.openScenario(1)
        model.open?.version = 2 // opened before someone else saved version 3
        model.config?.horizonMonths = 240
        #expect(await !model.save())
        #expect(model.conflict && model.error == nil)
        #expect(model.isDirty && model.config?.horizonMonths == 240, "the edits are kept")
        await model.loadLatest()
        #expect(!model.conflict && !model.isDirty && model.open?.version == 3)
        #expect(ForecastModel.isConflict(APIError.server(status: 409, message: "", code: "version_conflict")))
        #expect(!ForecastModel.isConflict(APIError.server(status: 409, message: "", code: "duplicate_name")))
    }

    @Test func todaysMoneyAndYearModeStayOnThisDevice() async throws {
        let model = await loaded()
        #expect(!model.real && model.yearMode == .rolling)
        model.real = true
        model.yearMode = .calendar
        model.dismissedNotes = ["blank:c:1"]
        let again = ForecastModel(api: model.api, defaults: defaults)
        #expect(again.real && again.yearMode == .calendar && again.dismissedNotes == ["blank:c:1"])
        #expect(server.writes.isEmpty, "nothing about them goes to the server")
    }

    @Test func toAge100OnlyWhenItFallsWithin50Years() async throws {
        let model = await loaded()
        #expect(model.inputs?.birthYear == 1985)
        #expect(!model.horizonOptions.contains { $0.label == "To age 100" }, "age 100 in 2085 is more than 50 years out")
        model.inputs?.birthYear = 1950
        let option = try #require(model.horizonOptions.first { $0.label == "To age 100" })
        #expect(option.months == ForecastModel.monthsToAge("2026-12", birthYear: 1950, age: 100) && option.months <= 600)
    }

    @Test func canIRetireAddsTheEventAndComparesWithBefore() async throws {
        let model = await loaded()
        let answers = ForecastModel.RetireAnswers(birthYear: 1985, age: 60, spendingPct: 70, pension: 1200, pensionAge: 65, fixedPct: false)
        #expect(await model.applyRetirePreset(answers, thisYear: 2026) == nil)
        let retire = try #require(model.config?.events.first { $0.kind == "retire" })
        #expect(retire.month == "2045-01" && retire.label == "Retire at 60")
        #expect(model.config?.horizonMonths == 600 && model.real && model.compare == .before)
        #expect(await model.applyRetirePreset(answers, thisYear: 2026) == nil, "a second run replaces the retirement")
        #expect(model.config?.events.filter { $0.kind == "retire" }.count == 1)
        var late = answers
        late.age = 20
        #expect(await model.applyRetirePreset(late, thisYear: 2026) == "Retirement age: from 30 to 90.")
    }

    @Test func aFiftyYearRunIsQuickEnoughToFollowTyping() async throws {
        let model = await loaded()
        model.config?.horizonMonths = 600
        await model.settle()
        #expect(model.result?.months.count == 600)
        let start = Date()
        _ = await model.preview(try #require(model.config))
        let seconds = Date().timeIntervalSince(start)
        print("Forecast run of 600 months: \(Int(seconds * 1000)) ms")
        #expect(seconds < 2)
    }
}

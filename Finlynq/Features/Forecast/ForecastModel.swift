import Foundation
import Observation

/// The forecast page's state: the real data from `GET /api/forecast/run`, the scenario that is open and the settings
/// being edited, the result of running the engine on them, and what they are compared with. Every change re-runs the
/// engine off the main thread; nothing is stored until a scenario is saved or a snapshot frozen. Scenario calls are in
/// ForecastModel+Scenarios.swift.
@Observable
final class ForecastModel {
    /// The scenario on screen and the settings it was opened or last saved with.
    struct Open: Equatable {
        /// Nil is the built-in Baseline, which is never stored.
        var id: Int?
        var name: String
        var kind = "base"
        var version = 0
        var parent: ForecastScenarioParent?
        /// A variant's parent settings, which its saves are diffed against.
        var parentConfig: ForecastScenarioConfig?
        var saved: ForecastScenarioConfig
        var updatedBy = "user"

        static func baseline(_ config: ForecastScenarioConfig) -> Open { Open(id: nil, name: "Baseline", saved: config) }
    }

    enum CompareTarget: Hashable {
        /// A saved scenario run on today's data; nil is the Baseline.
        case scenario(Int?)
        case snapshot(Int)
        /// The settings as they were before a preset changed them.
        case before
    }

    enum Period: String { case years, months }

    let api: APIClient
    let defaults: UserDefaults

    var inputs: ForecastInputs?
    /// The Baseline the server sent, with its default length.
    var baseline: ForecastScenarioConfig?
    var loadError: String?
    var config: ForecastScenarioConfig? { didSet { if config != oldValue { scheduleRun() } } }
    var open: Open?
    var scenarios: [ForecastScenarioSummary] = []
    var snapshots: [ForecastSnapshotSummary] = []
    /// The session's key can't read saved names and settings.
    var locked = false
    private(set) var result: ForecastResult?
    private(set) var compareResult: ForecastResult?
    private(set) var compareLabel: String?
    /// What a frozen snapshot that is being compared planned, against what happened since.
    private(set) var planActual: ForecastCompare.PlanVsActual?
    /// Seconds the last engine run took, for the live impact bar's choice to follow typing or wait for a pause.
    private(set) var lastRunSeconds: Double = 0
    var busy = false
    /// A refused call's message, shown in an alert.
    var error: String?
    /// A save hit someone else's newer version (409 "version_conflict").
    var conflict = false
    var beforePreset: (label: String, config: ForecastScenarioConfig)?
    var period = Period.years
    var compare: CompareTarget? { didSet { if compare != oldValue { Task { await loadCompare() } } } }

    /// Today's $: amounts divided by inflation since today. Kept on this device, as the web keeps it in the browser.
    var real: Bool { didSet { defaults.set(real, forKey: Keys.real) } }
    var yearMode: ForecastEngine.YearMode {
        didSet {
            defaults.set(yearMode.rawValue, forKey: Keys.yearMode)
            scheduleRun()
        }
    }
    var dismissedNotes: [String] { didSet { defaults.set(dismissedNotes, forKey: Keys.notes) } }
    var firstRunDismissed: Bool { didSet { defaults.set(firstRunDismissed, forKey: Keys.firstRun) } }

    private var compareConfig: ForecastScenarioConfig?
    private var compareFrozen: ForecastResult?
    private var runTask: Task<Void, Never>?

    enum Keys {
        static let real = "forecast.todaysMoney"
        static let yearMode = "forecast.yearMode"
        static let notes = "forecast.notesDismissed"
        static let firstRun = "forecast.firstRunDismissed"
    }

    init(api: APIClient, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
        real = defaults.bool(forKey: Keys.real)
        yearMode = ForecastEngine.YearMode(rawValue: defaults.string(forKey: Keys.yearMode) ?? "") ?? .rolling
        dismissedNotes = defaults.stringArray(forKey: Keys.notes) ?? []
        firstRunDismissed = defaults.bool(forKey: Keys.firstRun)
    }

    private static var cached: (account: String, model: ForecastModel)?

    /// One model per signed-in account, so the page keeps its unsaved edits when the width class changes (iPhone Duo
    /// opening or closing) and the shell builds the page again. Another account gets a new one.
    static func shared(api: APIClient, account: String) -> ForecastModel {
        if let cached, cached.account == account, cached.model.api === api { return cached.model }
        let model = ForecastModel(api: api)
        cached = (account, model)
        return model
    }

    // MARK: Loading

    /// Loads the inputs and the saved lists. Keeps the settings being edited when it reloads (pull to refresh).
    func load() async {
        do {
            let run = try await api.forecastRun()
            inputs = run.inputs
            baseline = run.scenario
            if open == nil { open = .baseline(run.scenario) }
            if config == nil { config = run.scenario } else { scheduleRun() }
            loadError = nil
        } catch is CancellationError {
        } catch {
            loadError = error.localizedDescription
        }
        await refreshLists()
        await loadCompare()
    }

    func refreshLists() async {
        if let list = try? await api.forecastScenarios() {
            scenarios = list.scenarios
            locked = list.locked
        }
        if let list = try? await api.forecastSnapshots() { snapshots = list.snapshots }
    }

    // MARK: Running

    /// True when the settings differ from what the open scenario was opened or saved with.
    var isDirty: Bool {
        guard let open, let config else { return false }
        return open.saved != config
    }

    /// The settings the engine runs: the length rounded up to whole years, so the table's last year has 12 months.
    func aligned(_ config: ForecastScenarioConfig) -> ForecastScenarioConfig {
        guard let inputs else { return config }
        var out = config
        out.horizonMonths = ForecastEngine.alignHorizonToYears(inputs.startMonth, config.horizonMonths, yearMode)
        return out
    }

    /// Runs the engine for the settings and the compared scenario on a background thread. A newer change cancels it.
    func scheduleRun() {
        guard let inputs, let config else { return }
        let main = aligned(config)
        let other = compareConfig.map(aligned)
        runTask?.cancel()
        runTask = Task {
            let start = Date()
            let (result, otherResult) = await Task.detached(priority: .userInitiated) {
                (ForecastEngine.runForecast(inputs, main), other.map { ForecastEngine.runForecast(inputs, $0) })
            }.value
            guard !Task.isCancelled else { return }
            lastRunSeconds = Date().timeIntervalSince(start)
            self.result = result
            compareResult = otherResult ?? compareFrozen
        }
    }

    /// Waits for the run in flight, for tests and for actions that read the result next.
    func settle() async { await runTask?.value }

    /// Runs `config` alone on a background thread, for the live impact bar on event sheets.
    func preview(_ config: ForecastScenarioConfig) async -> ForecastResult? {
        guard let inputs else { return nil }
        let settings = aligned(config)
        return await Task.detached(priority: .userInitiated) { ForecastEngine.runForecast(inputs, settings) }.value
    }

    // MARK: Comparing

    func compareName(_ target: CompareTarget) -> String {
        switch target {
        case .scenario(nil): "Baseline"
        case .scenario(let id?): scenarios.first { $0.id == id }?.name ?? "Scenario"
        case .snapshot(let id): snapshots.first { $0.id == id }?.name ?? "Snapshot"
        case .before: beforePreset.map { "This scenario \($0.label)" } ?? "Before"
        }
    }

    func loadCompare() async {
        compareConfig = nil
        compareFrozen = nil
        planActual = nil
        compareLabel = compare.map(compareName)
        switch compare {
        case nil: break
        case .scenario(nil): compareConfig = ForecastScenarioConfig.baseline(horizonMonths: config?.horizonMonths ?? 60)
        case .scenario(let id?): compareConfig = try? await api.forecastScenario(id: id).config
        case .before: compareConfig = beforePreset?.config
        case .snapshot(let id):
            compareFrozen = try? await api.forecastSnapshot(id: id).result
            if let frozen = compareFrozen, let inputs { planActual = ForecastCompare.planVsActual(frozen, inputs) }
        }
        compareResult = compareFrozen
        scheduleRun()
    }

    var comparison: ForecastCompare.Comparison? {
        guard let result, let compareResult else { return nil }
        return ForecastCompare.compareResults(result, compareResult)
    }
}

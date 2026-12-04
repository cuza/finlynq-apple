import Foundation

// MARK: Forecast (GET /api/forecast/run, /api/forecast/scenarios, /api/forecast/snapshots)
// The engine's own types (inputs, config, result) are in Features/Forecast/Engine.

/// `GET /api/forecast/run`: the real data the engine needs, the Baseline settings, and the Baseline result.
nonisolated struct ForecastRun: Codable, Hashable {
    let inputs: ForecastInputs
    let scenario: ForecastScenarioConfig
    let result: ForecastResult
}

/// A saved scenario in the list. `unreadable` is true when the session's key can't read its name or settings.
nonisolated struct ForecastScenarioSummary: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    /// "base" or "variant".
    let kind: String
    let parent: ForecastScenarioParent?
    /// Bumped by every save; a save names the version it started from.
    let version: Int
    /// "user" or "assistant".
    let updatedBy: String
    let updatedAt: String
    let unreadable: Bool
}

/// One saved scenario with what is stored (`doc`) and the full settings (`config`, a variant applied to its parents).
nonisolated struct ForecastScenarioDetail: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let kind: String
    let parent: ForecastScenarioParent?
    let version: Int
    let updatedBy: String
    let updatedAt: String
    let unreadable: Bool
    let doc: ForecastScenarioDoc?
    let config: ForecastScenarioConfig?
}

nonisolated struct ForecastScenarioList: Codable, Hashable {
    let scenarios: [ForecastScenarioSummary]
    /// True when the session has no key, so names and settings can't be read.
    let locked: Bool
}

/// One kept version of a scenario, newest first.
nonisolated struct ForecastRevision: Codable, Hashable, Identifiable {
    let version: Int
    let summary: String?
    let updatedBy: String
    let createdAt: String
    var id: Int { version }
}

/// A frozen forecast in the list (no result).
nonisolated struct ForecastSnapshotSummary: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let scenarioId: Int?
    let currency: String?
    let startMonth: String?
    /// How many months the frozen result covers.
    let months: Int?
    let inputsAsOf: String
    let resultSchemaVersion: Int
    let engineVersion: Int
    let createdBy: String
    let createdAt: String
    let unreadable: Bool
}

/// A frozen forecast with its result and the settings that made it.
nonisolated struct ForecastSnapshotDetail: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let scenarioId: Int?
    let currency: String?
    let startMonth: String?
    let months: Int?
    let inputsAsOf: String
    let resultSchemaVersion: Int
    let engineVersion: Int
    let createdBy: String
    let createdAt: String
    let unreadable: Bool
    let result: ForecastResult?
    let config: ForecastScenarioConfig?
}

nonisolated struct ForecastSnapshotList: Codable, Hashable {
    let snapshots: [ForecastSnapshotSummary]
    let locked: Bool
}

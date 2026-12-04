import Foundation

// Forecast calls. Every route wraps its reply in `{ success, data }`. A refused save answers 409 with a `code`:
// "version_conflict" (someone saved in between; reload), "duplicate_name", "too_many" or "has_variants".

private nonisolated struct Wrapped<T: Decodable>: Decodable { let data: T }
private nonisolated struct ScenarioReply: Codable { let scenario: ForecastScenarioDetail }
private nonisolated struct SnapshotReply: Codable { let snapshot: ForecastSnapshotDetail }
private nonisolated struct CreatedSnapshot: Codable { let snapshot: ForecastSnapshotSummary }
private nonisolated struct RevisionList: Codable { let revisions: [ForecastRevision] }
private nonisolated struct BirthYear: Codable { let birthYear: Int? }

extension APIClient {
    private func sendEnveloped<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B) async throws -> T {
        let reply: Wrapped<T> = try decode(await send(method, path, body: body))
        return reply.data
    }

    /// The forecast's data and the Baseline result. `years` (1 to 50) limits how far the inputs reach; the default is 50.
    func forecastRun(years: Int? = nil) async throws -> ForecastRun {
        try await getEnveloped("/api/forecast/run", query: ["years": years.map(String.init)])
    }

    // MARK: Scenarios

    func forecastScenarios() async throws -> ForecastScenarioList { try await getEnveloped("/api/forecast/scenarios") }

    func forecastScenario(id: Int) async throws -> ForecastScenarioDetail {
        let reply: ScenarioReply = try await getEnveloped("/api/forecast/scenarios/\(id)")
        return reply.scenario
    }

    /// Saves a full scenario (`.base`) or a variant's differences from its parent (`.variant`).
    func createForecastScenario(name: String, doc: ForecastScenarioDoc, summary: String? = nil) async throws -> ForecastScenarioDetail {
        struct Body: Encodable { let name: String; let doc: ForecastScenarioDoc; let summary: String? }
        let body = Body(name: name, doc: doc, summary: summary)
        let reply: ScenarioReply = try await sendEnveloped("POST", "/api/forecast/scenarios", body: body)
        return reply.scenario
    }

    /// Renames a scenario or replaces its settings. `expectedVersion` is the version it was opened at; a stale one fails
    /// with 409 and the code "version_conflict".
    func updateForecastScenario(id: Int, name: String? = nil, doc: ForecastScenarioDoc? = nil, expectedVersion: Int,
                                summary: String? = nil) async throws -> ForecastScenarioDetail {
        struct Body: Encodable { let name: String?; let doc: ForecastScenarioDoc?; let expectedVersion: Int; let summary: String? }
        let body = Body(name: name, doc: doc, expectedVersion: expectedVersion, summary: summary)
        let reply: ScenarioReply = try await sendEnveloped("PUT", "/api/forecast/scenarios/\(id)", body: body)
        return reply.scenario
    }

    /// Fails with 409 ("has_variants") while variants are based on it.
    func deleteForecastScenario(id: Int) async throws {
        try await send("DELETE", "/api/forecast/scenarios/\(id)")
    }

    /// The kept versions, newest first.
    func forecastRevisions(scenarioId: Int) async throws -> [ForecastRevision] {
        let list: RevisionList = try await getEnveloped("/api/forecast/scenarios/\(scenarioId)/revisions")
        return list.revisions
    }

    /// Puts version `toVersion` back, saved as a new version.
    func revertForecastScenario(id: Int, toVersion: Int, expectedVersion: Int) async throws -> ForecastScenarioDetail {
        struct Body: Encodable { let toVersion: Int; let expectedVersion: Int }
        let path = "/api/forecast/scenarios/\(id)/revisions"
        let reply: ScenarioReply = try await sendEnveloped("POST", path, body: Body(toVersion: toVersion, expectedVersion: expectedVersion))
        return reply.scenario
    }

    // MARK: Snapshots

    func forecastSnapshots() async throws -> ForecastSnapshotList { try await getEnveloped("/api/forecast/snapshots") }

    func forecastSnapshot(id: Int) async throws -> ForecastSnapshotDetail {
        let reply: SnapshotReply = try await getEnveloped("/api/forecast/snapshots/\(id)")
        return reply.snapshot
    }

    /// Freezes a result with the settings that made it, to compare with later.
    func createForecastSnapshot(name: String, scenarioId: Int?, result: ForecastResult,
                                config: ForecastScenarioConfig) async throws -> ForecastSnapshotSummary {
        struct Body: Encodable { let name: String; let scenarioId: Int?; let result: ForecastResult; let config: ForecastScenarioConfig }
        let body = Body(name: name, scenarioId: scenarioId, result: result, config: config)
        let reply: CreatedSnapshot = try await sendEnveloped("POST", "/api/forecast/snapshots", body: body)
        return reply.snapshot
    }

    func deleteForecastSnapshot(id: Int) async throws {
        try await send("DELETE", "/api/forecast/snapshots/\(id)")
    }

    // MARK: Birth year (retirement ages)

    func birthYear() async throws -> Int? {
        let reply: BirthYear = try await getEnveloped("/api/settings/birth-year")
        return reply.birthYear
    }

    /// Nil forgets it. The server takes a year from 1900 to this year.
    @discardableResult
    func setBirthYear(_ year: Int?) async throws -> Int? {
        let reply: BirthYear = try await sendEnveloped("PUT", "/api/settings/birth-year", body: ["birthYear": year])
        return reply.birthYear
    }
}

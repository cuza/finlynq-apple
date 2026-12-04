import Foundation

/// Fixture replies for forecast saves, which answer with the saved record rather than `{}`. Nothing is kept: a reply
/// is built from the request and the fixture files, the way the server would answer it.
nonisolated extension Fixtures {
    private struct Reply<T: Encodable>: Encodable {
        let success = true
        let data: T
    }

    private struct Envelope<T: Decodable>: Decodable { let data: T }

    private static func reply<T: Encodable>(_ data: T) throws -> Data { try JSONEncoder().encode(Reply(data: data)) }

    private static func file<T: Decodable>(_ path: String, _ set: String?) throws -> T {
        guard let data = data(for: path, set: set) else {
            throw APIError.server(status: 404, message: "No such record.", code: "not_found")
        }
        return try JSONDecoder().decode(Envelope<T>.self, from: data).data
    }

    /// A field of the request body decoded with a model, or nil when it is missing.
    private static func field<T: Decodable>(_ value: Any?) throws -> T? {
        guard let value else { return nil }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }

    private static func stamp() -> String { ISO8601DateFormatter.forecast.string(from: today) }

    /// The reply to a forecast write, or nil when `path` is not one.
    static func forecastWrite(method: String, path: String, body: Data?, set: String?) throws -> Data? {
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        if path == "/api/settings/birth-year" { return try reply(["birthYear": json["birthYear"] as? Int]) }
        let parts = path.split(separator: "/").map(String.init) // api, forecast, scenarios, 1, revisions
        guard parts.count >= 3, parts[0] == "api", parts[1] == "forecast" else { return nil }
        let id = parts.count > 3 ? Int(parts[3]) : nil
        let sub = parts.count > 4 ? parts[4] : nil
        switch parts[2] {
        case "scenarios": return try scenarioWrite(method, id, sub, json: json, set: set)
        case "snapshots": return try snapshotWrite(method, id, sub, json: json, set: set)
        default: return nil
        }
    }

    private static func scenarioWrite(_ method: String, _ id: Int?, _ sub: String?, json: [String: Any], set: String?) throws -> Data? {
        switch (method, id, sub) {
        case ("POST", nil, nil):
            let list: ForecastScenarioList = try file("/api/forecast/scenarios", set)
            guard let doc: ForecastScenarioDoc = try field(json["doc"]) else { return nil }
            let newId = (list.scenarios.map(\.id).max() ?? 0) + 1
            return try reply(["scenario": detail(id: newId, name: json["name"] as? String ?? "", doc: doc, version: 1, set: set)])
        case ("PUT", let id?, nil), ("POST", let id?, "revisions"):
            let saved: [String: ForecastScenarioDetail] = try file("/api/forecast/scenarios/\(id)", set)
            guard let current = saved["scenario"], let doc = current.doc else { return nil }
            if let expected = json["expectedVersion"] as? Int, expected != current.version {
                throw APIError.server(status: 409, message: "This scenario changed since you opened it. Reload it and try again.",
                                      code: "version_conflict")
            }
            let newDoc: ForecastScenarioDoc? = try field(json["doc"])
            let name = json["name"] as? String ?? current.name
            return try reply(["scenario": detail(id: id, name: name, doc: newDoc ?? doc, version: current.version + 1, set: set)])
        case ("DELETE", let id?, nil):
            let list: ForecastScenarioList = try file("/api/forecast/scenarios", set)
            let children = list.scenarios.filter { $0.parent == .scenario(id: id) }.map(\.name)
            if !children.isEmpty {
                throw APIError.server(status: 409, message: "Delete or detach its variants first: \(children.joined(separator: ", ")).",
                                      code: "has_variants")
            }
            return try reply(["deleted": true])
        default:
            return nil
        }
    }

    private static func snapshotWrite(_ method: String, _ id: Int?, _ sub: String?, json: [String: Any], set: String?) throws -> Data? {
        switch (method, id, sub) {
        case ("POST", nil, nil):
            let list: ForecastSnapshotList = try file("/api/forecast/snapshots", set)
            let newId = (list.snapshots.map(\.id).max() ?? 0) + 1
            return try reply(["snapshot": snapshot(id: newId, json: json, result: field(json["result"]))])
        case ("DELETE", _?, nil):
            return try reply(["deleted": true])
        default:
            return nil
        }
    }

    /// A scenario as the server returns it after a save: its settings resolved through the fixture scenarios.
    private static func detail(id: Int, name: String, doc: ForecastScenarioDoc, version: Int, set: String?) -> ForecastScenarioDetail {
        let lookup: (Int) -> ForecastScenarioDoc? = { parentId in
            let saved: [String: ForecastScenarioDetail]? = try? file("/api/forecast/scenarios/\(parentId)", set)
            return saved?["scenario"]?.doc
        }
        var parent: ForecastScenarioParent?
        if case .variant(let parentRef, _) = doc { parent = parentRef }
        return ForecastScenarioDetail(id: id, name: name, kind: doc.kind, parent: parent, version: version, updatedBy: "user",
                                      updatedAt: stamp(), unreadable: false, doc: doc,
                                      config: ForecastVariants.resolveDoc(doc, lookup: lookup))
    }

    private static func snapshot(id: Int, json: [String: Any], result: ForecastResult?) -> ForecastSnapshotSummary {
        ForecastSnapshotSummary(
            id: id, name: json["name"] as? String ?? "", scenarioId: json["scenarioId"] as? Int,
            currency: result?.currency, startMonth: result?.startMonth, months: result?.months.count,
            inputsAsOf: result?.inputsAsOf ?? stamp(),
            resultSchemaVersion: result?.resultSchemaVersion ?? ForecastConfig.resultSchemaVersion,
            engineVersion: result?.engineVersion ?? ForecastConfig.engineVersion,
            createdBy: "user", createdAt: stamp(), unreadable: false)
    }
}

import Foundation

// Saving, opening and freezing. Every call keeps the settings being edited when it fails, and a save that meets a
// newer version than the one opened sets `conflict` instead of overwriting it.
extension ForecastModel {
    /// What a save stores: a variant's differences from its parent, or the whole settings.
    static func doc(for open: Open, _ working: ForecastScenarioConfig) -> ForecastScenarioDoc {
        if open.kind == "variant", let parent = open.parent {
            return .variant(parent: parent, patch: ForecastVariants.diffFromParent(open.parentConfig ?? .baseline(), working))
        }
        return .base(working)
    }

    /// The new scenario Save As stores: a variant of what is open (its differences from the saved settings) or a full copy.
    static func newDoc(from open: Open, _ working: ForecastScenarioConfig, asVariant: Bool) -> ForecastScenarioDoc {
        guard asVariant else { return .base(working) }
        let parent: ForecastScenarioParent = open.id.map { .scenario(id: $0) } ?? .builtin
        return .variant(parent: parent, patch: ForecastVariants.diffFromParent(open.saved, working))
    }

    /// True when a 409 means someone saved a newer version (the other 409s, such as a taken name, are plain errors).
    static func isConflict(_ error: Error) -> Bool {
        guard case APIError.server(409, _, let code) = error else { return false }
        return code == nil || code == "version_conflict"
    }

    private func fail(_ error: Error) {
        if Self.isConflict(error) { conflict = true } else if !(error is CancellationError) { self.error = error.localizedDescription }
    }

    /// Saves the open scenario. The Baseline has nothing to save into; the caller offers Save As.
    @discardableResult
    func save(summary: String? = nil) async -> Bool {
        guard let open, let id = open.id, let config else { return false }
        busy = true
        defer { busy = false }
        do {
            let saved = try await api.updateForecastScenario(id: id, doc: Self.doc(for: open, config), expectedVersion: open.version,
                                                             summary: summary)
            self.open?.version = saved.version
            self.open?.saved = config
            self.open?.updatedBy = "user"
            replaceSummary(saved)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// Saves the edited settings as a new scenario and opens it.
    @discardableResult
    func saveAs(name: String, asVariant: Bool) async -> Bool {
        guard let open, let config else { return false }
        busy = true
        defer { busy = false }
        do {
            let doc = Self.newDoc(from: open, config, asVariant: asVariant)
            let saved = try await api.createForecastScenario(name: name, doc: doc, summary: "Created")
            self.open = Open(id: saved.id, name: saved.name, kind: saved.kind, version: saved.version, parent: saved.parent,
                             parentConfig: asVariant ? open.saved : nil, saved: config, updatedBy: saved.updatedBy)
            replaceSummary(saved)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    @discardableResult
    func rename(_ name: String) async -> Bool {
        guard let open, let id = open.id else { return false }
        do {
            let saved = try await api.updateForecastScenario(id: id, name: name, expectedVersion: open.version, summary: "Renamed")
            self.open?.name = saved.name
            self.open?.version = saved.version
            replaceSummary(saved)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// Turns the open variant into a full copy that no longer follows its parent.
    @discardableResult
    func detach() async -> Bool {
        guard let open, let id = open.id, open.kind == "variant", let config else { return false }
        do {
            let saved = try await api.updateForecastScenario(id: id, doc: .base(config), expectedVersion: open.version,
                                                             summary: "Detached from its parent")
            self.open = Open(id: id, name: saved.name, kind: "base", version: saved.version, saved: config)
            replaceSummary(saved)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// Deletes the open scenario and opens the Baseline. The server refuses while variants are based on it.
    @discardableResult
    func deleteOpen() async -> Bool {
        guard let id = open?.id else { return false }
        do {
            try await api.deleteForecastScenario(id: id)
            scenarios.removeAll { $0.id == id }
            await openScenario(nil)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// The variants based on a scenario, which must go before it can be deleted.
    func variants(of id: Int?) -> [ForecastScenarioSummary] {
        guard let id else { return [] }
        return scenarios.filter { $0.parent == .scenario(id: id) }
    }

    /// Opens a saved scenario, or the Baseline for nil, dropping unsaved changes.
    func openScenario(_ id: Int?) async {
        guard let id else {
            let config = baseline ?? .baseline()
            open = .baseline(config)
            self.config = config
            return
        }
        do {
            let detail = try await api.forecastScenario(id: id)
            show(detail)
        } catch {
            fail(error)
        }
    }

    func show(_ detail: ForecastScenarioDetail) {
        guard let config = detail.config else {
            error = "This scenario can't be read with your current key."
            return
        }
        open = Open(id: detail.id, name: detail.name, kind: detail.kind, version: detail.version, parent: detail.parent,
                    parentConfig: nil, saved: config, updatedBy: detail.updatedBy)
        self.config = config
        conflict = false
        guard detail.kind == "variant", let parent = detail.parent else { return }
        Task {
            let parentConfig: ForecastScenarioConfig? = switch parent {
            case .builtin: .baseline()
            case .scenario(let parentId): try? await api.forecastScenario(id: parentId).config
            }
            if self.open?.id == detail.id { self.open?.parentConfig = parentConfig }
        }
    }

    /// After a conflict: the newest saved version replaces the edits.
    func loadLatest() async {
        conflict = false
        await openScenario(open?.id)
    }

    func revisions() async -> [ForecastRevision] {
        guard let id = open?.id else { return [] }
        return (try? await api.forecastRevisions(scenarioId: id)) ?? []
    }

    /// Puts an old version back as a new version and opens it.
    @discardableResult
    func revert(to version: Int) async -> Bool {
        guard let open, let id = open.id else { return false }
        do {
            let detail = try await api.revertForecastScenario(id: id, toVersion: version, expectedVersion: open.version)
            show(detail)
            replaceSummary(detail)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    // MARK: Snapshots

    @discardableResult
    func freeze(name: String) async -> Bool {
        guard let result, let config else { return false }
        do {
            let snapshot = try await api.createForecastSnapshot(name: name, scenarioId: open?.id, result: result, config: config)
            snapshots.removeAll { $0.id == snapshot.id }
            snapshots.insert(snapshot, at: 0)
            return true
        } catch {
            fail(error)
            return false
        }
    }

    @discardableResult
    func deleteSnapshot(_ id: Int) async -> Bool {
        do {
            try await api.deleteForecastSnapshot(id: id)
            snapshots.removeAll { $0.id == id }
            if compare == .snapshot(id) { compare = nil }
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// A default name for a snapshot: the scenario and the first forecast month's year.
    var snapshotName: String {
        let name = open?.name ?? "Baseline"
        guard let today = inputs?.today else { return name }
        return "\(name), \(ForecastText.monthLong(String(today.prefix(7))))"
    }

    /// Keeps the list in step with a save the fixture server or a slow list reload would not show yet.
    private func replaceSummary(_ detail: ForecastScenarioDetail) {
        let summary = ForecastScenarioSummary(id: detail.id, name: detail.name, kind: detail.kind, parent: detail.parent,
                                              version: detail.version, updatedBy: detail.updatedBy, updatedAt: detail.updatedAt,
                                              unreadable: detail.unreadable)
        if let index = scenarios.firstIndex(where: { $0.id == detail.id }) { scenarios[index] = summary } else { scenarios.append(summary) }
    }
}

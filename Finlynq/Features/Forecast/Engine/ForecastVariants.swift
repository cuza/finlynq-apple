// Mirrors src/lib/forecast/variants.ts.
import Foundation

/// A variant stores only its differences from its parent, so a later change to the parent flows into it. A screen
/// edits a full config; saving a variant stores `diffFromParent(parent, edited)`, loading it applies `applyPatch`.
nonisolated enum ForecastVariants {
    static func applyPatch(_ parent: ForecastScenarioConfig, _ patch: ForecastVariantPatch) -> ForecastScenarioConfig {
        let removed = Set(patch.removedLayerIds)
        var layers = parent.layers.filter { !removed.contains($0.id) }.map { patch.layerOverrides[$0.id] ?? $0 } + patch.addedLayers
        if let order = patch.order, !order.isEmpty {
            let pos = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
            layers = stableSorted(layers) { Double(pos[$0.id] ?? 1_000_000) - Double(pos[$1.id] ?? 1_000_000) }
        }
        let removedEvents = Set(patch.removedEventIds)
        let events = parent.events.filter { !removedEvents.contains($0.id) }.map { patch.eventOverrides[$0.id] ?? $0 } + patch.addedEvents
        var out = parent
        out.events = events
        out.horizonMonths = patch.horizonMonths ?? parent.horizonMonths
        out.shortfall = patch.shortfall ?? parent.shortfall
        if let changed = patch.assumptions {
            out.assumptions.inflationPct = changed.inflationPct ?? parent.assumptions.inflationPct
            out.assumptions.investmentReturnPct = changed.investmentReturnPct ?? parent.assumptions.investmentReturnPct
            out.assumptions.otherAssetGrowthPct = changed.otherAssetGrowthPct ?? parent.assumptions.otherAssetGrowthPct
        }
        out.layers = layers
        return out
    }

    // swiftlint:disable:next cyclomatic_complexity
    static func diffFromParent(_ parent: ForecastScenarioConfig, _ edited: ForecastScenarioConfig) -> ForecastVariantPatch {
        let parentLayers = Dictionary(parent.layers.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let editedIds = Set(edited.layers.map(\.id))
        var patch = ForecastVariantPatch()
        for layer in edited.layers {
            if let parentItem = parentLayers[layer.id] {
                if parentItem != layer { patch.layerOverrides[layer.id] = layer }
            } else {
                patch.addedLayers.append(layer)
            }
        }
        patch.removedLayerIds = parent.layers.filter { !editedIds.contains($0.id) }.map(\.id)
        var changed = ForecastVariantPatch.Assumptions()
        let (old, new) = (parent.assumptions, edited.assumptions)
        if new.inflationPct != old.inflationPct { changed.inflationPct = new.inflationPct }
        if new.investmentReturnPct != old.investmentReturnPct { changed.investmentReturnPct = new.investmentReturnPct }
        if new.otherAssetGrowthPct != old.otherAssetGrowthPct { changed.otherAssetGrowthPct = new.otherAssetGrowthPct }
        let parentEvents = Dictionary(parent.events.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let editedEventIds = Set(edited.events.map(\.id))
        for event in edited.events {
            if let parentItem = parentEvents[event.id] {
                if parentItem != event { patch.eventOverrides[event.id] = event }
            } else {
                patch.addedEvents.append(event)
            }
        }
        patch.removedEventIds = parent.events.filter { !editedEventIds.contains($0.id) }.map(\.id)
        if edited.horizonMonths != parent.horizonMonths { patch.horizonMonths = edited.horizonMonths }
        if edited.shortfall != parent.shortfall { patch.shortfall = edited.shortfall }
        if !changed.isEmpty { patch.assumptions = changed }
        // Keep the order only when applying the patch would not reproduce it.
        let wanted = edited.layers.map(\.id)
        if applyPatch(parent, patch).layers.map(\.id) != wanted { patch.order = wanted }
        return patch
    }

    /// True when a variant's patch changes nothing.
    static func isEmptyPatch(_ patch: ForecastVariantPatch) -> Bool {
        patch.layerOverrides.isEmpty && patch.removedLayerIds.isEmpty && patch.addedLayers.isEmpty && patch.eventOverrides.isEmpty
            && patch.removedEventIds.isEmpty && patch.addedEvents.isEmpty && patch.horizonMonths == nil && patch.shortfall == nil
            && (patch.assumptions?.isEmpty ?? true) && (patch.order?.isEmpty ?? true)
    }

    /// Resolve a stored scenario to a full config. `lookup` returns another stored scenario's doc by id; cycles and
    /// missing parents fall back to the built-in Baseline.
    static func resolveDoc(_ doc: ForecastScenarioDoc, lookup: (Int) -> ForecastScenarioDoc?,
                           seen: Set<Int> = []) -> ForecastScenarioConfig {
        switch doc {
        case .base(let config): return config
        case .variant(let parentRef, let patch):
            let parent: ForecastScenarioConfig
            switch parentRef {
            case .builtin: parent = .baseline()
            case .scenario(let id) where seen.contains(id): parent = .baseline()
            case .scenario(let id): parent = lookup(id).map { resolveDoc($0, lookup: lookup, seen: seen.union([id])) } ?? .baseline()
            }
            return applyPatch(parent, patch)
        }
    }
}

// Mirrors src/lib/forecast/config.ts (layers, assumptions, scenarios, variants). Events are in ForecastConfigEvents.swift.
import Foundation

/// Scenario settings: a horizon, assumptions and an ordered list of layers the plan stage folds top to bottom.
/// Decoding is strict: the server sends every field with its default filled in.
nonisolated enum ForecastConfig {
    /// Bumped whenever the engine's arithmetic changes in a way that moves numbers.
    static let engineVersion = 1
    /// Bumped whenever ForecastResult's shape changes.
    static let resultSchemaVersion = 1
    static let configSchemaVersion = 1
    /// Longest horizon the engine accepts (50 years, monthly).
    static let maxHorizonMonths = 600
    static let horizonChoices = [12, 24, 36, 60, 120, 240, 360, 480, 600]
}

nonisolated enum ForecastLineType: String, Codable, Hashable { case income, expense, debt }

nonisolated enum ForecastCombineOp: String, Codable, Hashable { case fill, set, add, scale, floor, cap, grow }

nonisolated enum ForecastShortfall: String, Codable, Hashable {
    case negative
    case drawInvestments = "draw_investments"
}

/// Which lines a layer touches. Empty or nil means every line it can touch.
nonisolated struct ForecastLayerScope: Codable, Hashable {
    var lineTypes: [ForecastLineType]?
    var lineKeys: [String]?
    var groups: [String]?
}

nonisolated struct ForecastLayer: Hashable {
    var id: String
    var label = ""
    var enabled = true
    var scope = ForecastLayerScope()
    /// First and last month (`YYYY-MM`) the layer applies; nil is open.
    var from: String?
    var toMonth: String?
    var note: String?
    /// "user" or "assistant".
    var updatedBy = "user"
    var operation: ForecastCombineOp
    var params: Params

    enum Params: Hashable {
        /// The user's budget; `carryForwardBeyondHorizon` carries the last budget past the stored horizon.
        case budget(Budget)
        /// Grows the value so far by a yearly rate.
        case growth(Growth)
        /// An explicit amount (set, add, floor, cap, fill) or factor (scale).
        case manual(Manual)
        /// Past amounts per line.
        case history(History)
        /// Scales by actual against budget in recent months.
        case budgetRealism(Realism)
        /// Subscriptions and recurring payments on their real dates.
        case scheduled
    }

    struct Budget: Codable, Hashable { var carryForwardBeyondHorizon = true }
    struct Growth: Codable, Hashable {
        /// Nil is the scenario's inflation.
        var ratePct: Double?
        /// "carried" grows carried budgets and history amounts; "all" grows every month from the layer start.
        var appliesTo = "carried"
    }
    struct Manual: Codable, Hashable { var amount: Double }
    struct History: Codable, Hashable {
        var lookbackMonths = 6
        /// "average" or "median".
        var method = "average"
        var seasonal = false
    }
    struct Realism: Codable, Hashable {
        var lookbackMonths = 6
        var minMonths = 2
    }

    var kind: String {
        switch params {
        case .budget: "budget"
        case .growth: "growth"
        case .manual: "manual"
        case .history: "history"
        case .budgetRealism: "budget_realism"
        case .scheduled: "scheduled"
        }
    }
}

extension ForecastLayer: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, label, enabled, scope, from, toMonth = "to", note, updatedBy, kind, operation = "op", params
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        scope = try container.decode(ForecastLayerScope.self, forKey: .scope)
        from = try container.decodeIfPresent(String.self, forKey: .from)
        toMonth = try container.decodeIfPresent(String.self, forKey: .toMonth)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        updatedBy = try container.decode(String.self, forKey: .updatedBy)
        operation = try container.decode(ForecastCombineOp.self, forKey: .operation)
        switch try container.decode(String.self, forKey: .kind) {
        case "budget": params = .budget(try container.decode(Budget.self, forKey: .params))
        case "growth": params = .growth(try container.decode(Growth.self, forKey: .params))
        case "manual": params = .manual(try container.decode(Manual.self, forKey: .params))
        case "history": params = .history(try container.decode(History.self, forKey: .params))
        case "budget_realism": params = .budgetRealism(try container.decode(Realism.self, forKey: .params))
        case "scheduled": params = .scheduled
        case let kind: throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown layer kind \(kind)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(label, forKey: .label)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(scope, forKey: .scope)
        try container.encodeIfPresent(from, forKey: .from)
        try container.encodeIfPresent(toMonth, forKey: .toMonth)
        try container.encodeIfPresent(note, forKey: .note)
        try container.encode(updatedBy, forKey: .updatedBy)
        try container.encode(kind, forKey: .kind)
        try container.encode(operation, forKey: .operation)
        switch params {
        case .budget(let value): try container.encode(value, forKey: .params)
        case .growth(let value): try container.encode(value, forKey: .params)
        case .manual(let value): try container.encode(value, forKey: .params)
        case .history(let value): try container.encode(value, forKey: .params)
        case .budgetRealism(let value): try container.encode(value, forKey: .params)
        case .scheduled: try container.encode([String: String](), forKey: .params)
        }
    }
}

nonisolated struct ForecastAssumptions: Codable, Hashable {
    var inflationPct = 2.5
    var investmentReturnPct = 5.0
    var otherAssetGrowthPct = 0.0
}

nonisolated struct ForecastScenarioConfig: Codable, Hashable {
    var schemaVersion = ForecastConfig.configSchemaVersion
    var horizonMonths = 60
    var assumptions = ForecastAssumptions()
    /// When cash would go below zero: let it (and warn), or sell investments to cover it.
    var shortfall = ForecastShortfall.negative
    var layers: [ForecastLayer] = []
    var events: [ForecastEvent] = []

    /// The built-in Baseline: your budget, plus inflation on budgets carried past the budget horizon.
    static func baseline(horizonMonths: Int = 60) -> ForecastScenarioConfig {
        ForecastScenarioConfig(horizonMonths: horizonMonths, layers: [
            ForecastLayer(id: "budget", label: "Budget", operation: .fill, params: .budget(.init(carryForwardBeyondHorizon: true))),
            ForecastLayer(id: "inflation", label: "Inflation", scope: ForecastLayerScope(lineTypes: [.expense]), operation: .grow,
                          params: .growth(.init(ratePct: nil, appliesTo: "carried")))
        ])
    }
}

// MARK: Stored scenarios

/// A variant's differences from its parent. A parent's later changes flow into its variants.
nonisolated struct ForecastVariantPatch: Codable, Hashable {
    struct Assumptions: Codable, Hashable {
        var inflationPct: Double?
        var investmentReturnPct: Double?
        var otherAssetGrowthPct: Double?
        var isEmpty: Bool { inflationPct == nil && investmentReturnPct == nil && otherAssetGrowthPct == nil }
    }

    var horizonMonths: Int?
    var assumptions: Assumptions?
    var shortfall: ForecastShortfall?
    /// Parent layers replaced in this variant (whole layer, by id).
    var layerOverrides: [String: ForecastLayer] = [:]
    var removedLayerIds: [String] = []
    var addedLayers: [ForecastLayer] = []
    /// Final layer order by id, when it differs from parent order plus added.
    var order: [String]?
    var eventOverrides: [String: ForecastEvent] = [:]
    var removedEventIds: [String] = []
    var addedEvents: [ForecastEvent] = []
}

nonisolated enum ForecastScenarioParent: Hashable {
    case builtin
    case scenario(id: Int)
}

extension ForecastScenarioParent: Codable {
    private enum CodingKeys: String, CodingKey { case type, id }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        self = type == "builtin" ? .builtin : .scenario(id: try container.decode(Int.self, forKey: .id))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .builtin: try container.encode("builtin", forKey: .type)
        case .scenario(let id):
            try container.encode("scenario", forKey: .type)
            try container.encode(id, forKey: .id)
        }
    }
}

/// A stored scenario: a full config ("base") or a variant that stores only its differences from a parent.
nonisolated enum ForecastScenarioDoc: Hashable {
    case base(ForecastScenarioConfig)
    case variant(parent: ForecastScenarioParent, patch: ForecastVariantPatch)

    var kind: String {
        if case .base = self { return "base" }
        return "variant"
    }
}

extension ForecastScenarioDoc: Codable {
    private enum CodingKeys: String, CodingKey { case kind, config, parent, patch }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decode(String.self, forKey: .kind) == "base" {
            self = .base(try container.decode(ForecastScenarioConfig.self, forKey: .config))
        } else {
            self = .variant(parent: try container.decode(ForecastScenarioParent.self, forKey: .parent),
                            patch: try container.decode(ForecastVariantPatch.self, forKey: .patch))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch self {
        case .base(let config): try container.encode(config, forKey: .config)
        case .variant(let parent, let patch):
            try container.encode(parent, forKey: .parent)
            try container.encode(patch, forKey: .patch)
        }
    }
}

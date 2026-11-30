import Foundation

// Settings > Payees & tags: GET/POST /api/payees/manage and /api/transactions/tags/manage (server v3.7.0). Both reply
// in the `{ success, data }` envelope. Changes touch transactions and their split rows only, never bank rows, and a
// bad request is a 400 whose `error` the app shows as-is.

nonisolated enum NameKind: String, CaseIterable, Hashable {
    case payees, tags

    var one: String { self == .payees ? "payee" : "tag" }
    var many: String { rawValue }
    var title: String { self == .payees ? "Payees" : "Tags" }
    var path: String { self == .payees ? "/api/payees/manage" : "/api/transactions/tags/manage" }
}

/// One payee or tag and how many transactions carry it.
nonisolated struct NameUsage: Decodable, Identifiable, Hashable {
    /// Payees: the server's lookup key, the same for every case and spacing. Tags: the tag itself.
    let key: String
    /// The spelling used most often.
    let name: String
    let count: Int
    let lastDate: String?
    /// Payees only: other spellings of the same key ("STARBUCKS" beside "Starbucks").
    var variants: [String]?
    /// Payees only: the row in the Payee field's suggestions, or nil when it isn't suggested.
    var suggestionId: Int?

    var id: String { key }
}

/// The GET reply: every name, most used first, and groups of keys that look like the same name.
nonisolated struct NameList: Decodable, Equatable {
    var items: [NameUsage]
    var groups: [[String]]
    /// The session can't decrypt names, so the lists are empty.
    var locked: Bool

    init(items: [NameUsage], groups: [[String]] = [], locked: Bool = false) {
        self.items = items
        self.groups = groups
        self.locked = locked
    }

    private enum CodingKeys: String, CodingKey { case payees, tags, groups, locked }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([NameUsage].self, forKey: .payees)
            ?? container.decodeIfPresent([NameUsage].self, forKey: .tags) ?? []
        groups = try container.decodeIfPresent([[String]].self, forKey: .groups) ?? []
        locked = try container.decodeIfPresent(Bool.self, forKey: .locked) ?? false
    }
}

/// A change to send. A rename is a merge of one source.
nonisolated enum NameChange: Encodable, Equatable {
    /// Every transaction whose payee is one of `sources` (keys) gets `target`. With `addImportRules` the server adds a
    /// "rename on import" rule per old spelling.
    case mergePayees(sources: [String], target: String, addImportRules: Bool)
    /// Moves the payee text into the note and leaves the payee empty.
    case payeesToNote(sources: [String])
    /// Replaces the tags `sources` with `target`, or removes them when `target` is nil.
    case replaceTags(sources: [String], target: String?)

    /// The server takes at most this many sources per call (MAX_MERGE_SOURCES).
    static let maxSources = 50

    var kind: NameKind {
        if case .replaceTags = self { return .tags }
        return .payees
    }

    private enum CodingKeys: String, CodingKey { case action, sources, target, addImportRules }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .mergePayees(sources, target, addImportRules):
            try container.encode("merge", forKey: .action)
            try container.encode(sources, forKey: .sources)
            try container.encode(target, forKey: .target)
            try container.encode(addImportRules, forKey: .addImportRules)
        case let .payeesToNote(sources):
            try container.encode("to_note", forKey: .action)
            try container.encode(sources, forKey: .sources)
        case let .replaceTags(sources, target):
            try container.encode(sources, forKey: .sources)
            // The server requires the key: null removes the tags, so it can't be left out.
            try container.encode(target, forKey: .target)
        }
    }
}

/// What a change did. `rulesAdded` comes only from a payee merge.
nonisolated struct NameChangeResult: Decodable, Equatable {
    let updated: Int
    var rulesAdded: Int?
}

extension APIClient {
    func nameUsage(_ kind: NameKind) async throws -> NameList { try await getEnveloped(kind.path) }

    /// Sends the change. Nil when the reply carries no result (fixture mode answers writes with `{}`).
    func changeNames(_ change: NameChange) async throws -> NameChangeResult? {
        struct Reply: Decodable { let data: NameChangeResult? }
        let reply: Reply = try decode(await send("POST", change.kind.path, body: change))
        return reply.data
    }
}

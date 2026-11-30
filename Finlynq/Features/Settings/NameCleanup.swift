import Foundation

/// Grouping, search and wording for Settings > Payees & tags, shared by the iPhone, iPad and Mac pages. Wording follows
/// the web's Settings > Payees & tags.
nonisolated enum NameCleanup {
    static let intro = "Merge names that mean the same thing, rename them, or move text that is not a payee into the note. "
        + "Changes apply to your transactions. What your bank sent is never changed."
    static let duplicatesHint = "other case or spacing, one name starting the other, or one typo. Nothing changes until you merge."
    static let bankNote = "Bank statement rows are not changed."

    static func locked(_ kind: NameKind) -> String {
        "Your \(kind.many) are encrypted and your session is locked. Sign in again to manage them."
    }

    static func plural(_ count: Int, _ one: String, _ many: String) -> String {
        "\(count.formatted()) \(count == 1 ? one : many)"
    }

    static func transactions(_ count: Int) -> String { plural(count, "transaction", "transactions") }

    /// The id a hidden ("Not duplicates") group is remembered by, as the web stores it.
    static func groupID(_ kind: NameKind, _ keys: [String]) -> String { "\(kind.rawValue):\(keys.sorted().joined(separator: "|"))" }

    /// The likely-duplicate groups as entries, most used first. Drops keys the list no longer has, groups left with
    /// one entry, and groups the user marked as not duplicates.
    static func groups(_ list: NameList, kind: NameKind, hidden: Set<String> = []) -> [[NameUsage]] {
        let byKey = Dictionary(list.items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return list.groups
            .filter { !hidden.contains(groupID(kind, $0)) }
            .map { $0.compactMap { byKey[$0] }.sorted { $0.count > $1.count } }
            .filter { $0.count > 1 }
    }

    /// Names containing the search text, ignoring case.
    static func filter(_ items: [NameUsage], _ query: String) -> [NameUsage] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    /// Transactions carrying any of these names.
    static func affected(_ items: [NameUsage]) -> Int { items.reduce(0) { $0 + $1.count } }

    /// Transactions whose text changes when these names become `target`: the name already spelled `target` stays.
    /// ponytail: counts a kept name's other spellings as unchanged, since the list has no count per spelling.
    static func changing(_ items: [NameUsage], to target: String) -> Int {
        affected(items.filter { $0.name != target.trimmed })
    }

    /// The old spellings a payee merge adds "rename on import" rules for, as the server picks them.
    static func ruleSpellings(_ items: [NameUsage], to target: String) -> [String] {
        let goal = target.trimmed.lowercased()
        var seen = Set<String>()
        return items.flatMap { [$0.name] + ($0.variants ?? []) }.filter { $0.lowercased() != goal && seen.insert($0).inserted }
    }

    /// Another entry already named `name` (ignoring case), which a rename to it would merge with.
    static func clash(_ items: [NameUsage], renaming item: NameUsage, to name: String) -> NameUsage? {
        let text = name.trimmed.lowercased()
        return items.first { $0.key != item.key && $0.name.lowercased() == text }
    }

    static func clashMessage(_ clash: NameUsage, kind: NameKind) -> String {
        "\(clash.name) is already a \(kind.one) with \(transactions(clash.count)). Renaming merges the two."
    }

    /// Why the server would refuse this name, or nil when it is fine. Payees allow 200 characters, tags 100 and no comma.
    static func nameError(_ name: String, kind: NameKind) -> String? {
        let text = name.trimmed
        if text.isEmpty { return "Give the \(kind.one) a name." }
        if kind == .tags, text.contains(",") { return "A tag cannot contain a comma." }
        let limit = kind == .payees ? 200 : 100
        return text.count > limit ? "A \(kind.one) can be at most \(limit) characters." : nil
    }

    /// The change a merge or rename sends: the chosen keys into `target`.
    static func merge(_ items: [NameUsage], into target: String, kind: NameKind, addImportRules: Bool) -> NameChange {
        let sources = items.map(\.key)
        return kind == .payees
            ? .mergePayees(sources: sources, target: target.trimmed, addImportRules: addImportRules)
            : .replaceTags(sources: sources, target: target.trimmed)
    }

    /// Sends a merge or rename and returns the confirmation, with the count `changing` gives when the reply has none.
    static func merge(
        _ items: [NameUsage], into target: String, kind: NameKind, addImportRules: Bool, api: APIClient
    ) async throws -> String {
        let result = try await api.changeNames(merge(items, into: target, kind: kind, addImportRules: addImportRules))
        return mergedMessage(result, expected: changing(items, to: target), target: target)
    }

    /// The confirmation after a merge or rename. `result` is nil when the reply had no counts.
    static func mergedMessage(_ result: NameChangeResult?, expected: Int, target: String) -> String {
        let rules = result?.rulesAdded ?? 0
        let added = rules > 0 ? " Added \(plural(rules, "rule", "rules")) for future imports." : ""
        return "Updated \(transactions(result?.updated ?? expected)) to \"\(target.trimmed)\".\(added)"
    }

    static func movedMessage(_ result: NameChangeResult?, expected: Int) -> String {
        "Moved the payee into the note on \(transactions(result?.updated ?? expected))."
    }

    /// "Mar 14" for a `YYYY-MM-DD` date.
    static func shortDate(_ date: String?) -> String? {
        date.flatMap(APIDate.parse).map { $0.formatted(.dateTime.month(.abbreviated).day()) }
    }

    /// "31 transactions · last Nov 7"
    static func usage(_ item: NameUsage) -> String {
        [transactions(item.count), shortDate(item.lastDate).map { "last \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Hidden groups

    private static let hiddenKey = "hiddenNameGroups"

    /// Groups marked "Not duplicates" on this device.
    static var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: hiddenKey) }
    }
}

/// A change that needs only a yes: Move to note, Remove tags, Stop suggesting payees. One name on iPhone and iPad,
/// one or more selected rows on the Mac.
nonisolated struct NameConfirm {
    enum Action { case toNote, removeTags, stopSuggesting }

    let action: Action
    let items: [NameUsage]

    init(_ action: Action, _ items: [NameUsage]) {
        self.action = action
        self.items = items
    }

    /// "\"old-trip\"" for one name, "3 tags" for more.
    var subject: String {
        let kind = action == .removeTags ? NameKind.tags : .payees
        return items.count == 1 ? "\"\(items[0].name)\"" : NameCleanup.plural(items.count, kind.one, kind.many)
    }

    var title: String {
        switch action {
        case .toNote: "Move to note?"
        case .removeTags: "Remove \(subject)?"
        case .stopSuggesting: "Stop suggesting \(subject)?"
        }
    }

    var message: String {
        let count = NameCleanup.transactions(NameCleanup.affected(items))
        let tag = items.count == 1 ? "the tag \(subject)" : subject
        return switch action {
        case .toNote:
            "Move \(subject) into the note of \(count) and leave the payee empty? A note they already have is kept after it. "
                + NameCleanup.bankNote
        case .removeTags: "Remove \(tag) from \(count)? The transactions stay. Only the tag goes."
        case .stopSuggesting: "Transactions keep their payee. Using it again adds it back to the suggestions."
        }
    }

    var button: String {
        switch action {
        case .toNote: "Move"
        case .removeTags: "Remove"
        case .stopSuggesting: "Stop suggesting"
        }
    }

    var isDestructive: Bool { action != .toNote }

    /// The request Move to note and Remove send. Stop suggesting calls `DELETE /api/payees` per payee instead.
    var change: NameChange? {
        let sources = items.map(\.key)
        return switch action {
        case .toNote: .payeesToNote(sources: sources)
        case .removeTags: .replaceTags(sources: sources, target: nil)
        case .stopSuggesting: nil
        }
    }

    /// Sends the change and returns the confirmation to show.
    func perform(_ api: APIClient) async throws -> String {
        let expected = NameCleanup.affected(items)
        if let change {
            let result = try await api.changeNames(change)
            if action == .toNote { return NameCleanup.movedMessage(result, expected: expected) }
            let tags = items.count == 1 ? "the tag \(subject)" : subject
            return "Removed \(tags) from \(NameCleanup.transactions(result?.updated ?? expected))."
        }
        for id in items.compactMap(\.suggestionId) { try await api.forgetPayee(id: id) }
        return items.count == 1 ? "\(subject) is no longer suggested." : "\(subject) are no longer suggested."
    }
}

extension String {
    nonisolated fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

import Foundation

/// Ranking for the Payee and Tags fields' suggestions. Mirrors the Expo app's mobile/src/lib/payee-suggest.ts and
/// tag-suggest.ts (and the web's copies), so all clients offer the same names in the same order.
nonisolated enum NameSuggest {
    // MARK: Payees

    /// Payees matching the typed text: names starting with it first, then names containing it, each group most used
    /// first. Nothing for an empty box, or when the text already is exactly the one match.
    static func payees(_ all: [PayeeOption], matching text: String, limit: Int = 6) -> [PayeeOption] {
        let typed = foldName(text)
        guard !typed.isEmpty else { return [] }
        var starts: [PayeeOption] = []
        var contains: [PayeeOption] = []
        for option in all {
            let name = foldName(option.name)
            if name.isEmpty { continue }
            if name.hasPrefix(typed) { starts.append(option) } else if name.contains(typed) { contains.append(option) }
        }
        let byUse = { (lhs: PayeeOption, rhs: PayeeOption) in mostUsed(lhs.count, lhs.name, rhs.count, rhs.name) }
        let out = Array((starts.sorted(by: byUse) + contains.sorted(by: byUse)).prefix(limit))
        return out.count == 1 && out[0].name == text ? [] : out
    }

    /// Trimmed, inner runs of spaces made one, lowercased.
    private static func foldName(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    // MARK: Tags

    /// The tags in a comma separated value, trimmed, without blanks.
    static func tags(in value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Existing tags for the piece being typed: tags starting with it first, then tags containing it, each group most
    /// used first. Tags already finished in the field (ignoring case) are left out. An empty piece suggests the most
    /// used tags.
    static func tags(_ all: [TagOption], typing token: String, after done: [String], limit: Int = 6) -> [TagOption] {
        let typed = foldTag(token)
        let taken = Set(done.map(foldTag))
        var starts: [TagOption] = []
        var contains: [TagOption] = []
        for option in all {
            let tag = foldTag(option.tag)
            if tag.isEmpty || taken.contains(tag) { continue }
            if typed.isEmpty || tag.hasPrefix(typed) { starts.append(option) } else if tag.contains(typed) { contains.append(option) }
        }
        let byUse = { (lhs: TagOption, rhs: TagOption) in mostUsed(lhs.count, lhs.tag, rhs.count, rhs.tag) }
        return Array((starts.sorted(by: byUse) + contains.sorted(by: byUse)).prefix(limit))
    }

    /// The existing tag a new tag is probably a slip for: the same letters in another case, singular against plural,
    /// or one typo apart (tags of 5 letters or more, so "tax" and "taxi" stay apart). Nil when the tag exists exactly
    /// or nothing is close. The most used close tag wins.
    static func nearDuplicate(of tag: String, in all: [TagOption]) -> TagOption? {
        let typed = tag.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty, !all.contains(where: { $0.tag == typed }) else { return nil }
        let folded = foldTag(typed)
        var best: TagOption?
        for option in all {
            let other = foldTag(option.tag)
            let close = other == folded || stem(other) == stem(folded)
                || (folded.count >= 5 && other.count >= 5 && oneEditApart(Array(other), Array(folded)))
            if close, option.count > best?.count ?? Int.min { best = option }
        }
        return best
    }

    private static func foldTag(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces).lowercased() }

    /// "vacations" and "vacation" are the same word for the near-duplicate check.
    private static func stem(_ text: String) -> String {
        if text.count > 3, text.hasSuffix("es") { return String(text.dropLast(2)) }
        if text.count > 2, text.hasSuffix("s") { return String(text.dropLast()) }
        return text
    }

    /// True when one insert, delete or replace of a character turns one into the other.
    private static func oneEditApart(_ lhs: [Character], _ rhs: [Character]) -> Bool {
        guard abs(lhs.count - rhs.count) <= 1 else { return false }
        var index = 0
        while index < lhs.count, index < rhs.count, lhs[index] == rhs[index] { index += 1 }
        if lhs.count == rhs.count { return lhs.dropFirst(index + 1) == rhs.dropFirst(index + 1) }
        let (long, short) = lhs.count > rhs.count ? (lhs, rhs) : (rhs, lhs)
        return long.dropFirst(index + 1) == short.dropFirst(index)
    }

    /// Most used first, then by name.
    private static func mostUsed(_ lhsCount: Int, _ lhsName: String, _ rhsCount: Int, _ rhsName: String) -> Bool {
        lhsCount != rhsCount ? lhsCount > rhsCount : lhsName.localizedCompare(rhsName) == .orderedAscending
    }
}

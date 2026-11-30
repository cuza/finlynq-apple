import Foundation
import Testing
@testable import Finlynq

struct NameCleanupTests {
    private func item(_ key: String, _ name: String? = nil, count: Int = 1, variants: [String]? = nil, suggested: Int? = nil) -> NameUsage {
        NameUsage(key: key, name: name ?? key, count: count, lastDate: "2026-11-07", variants: variants, suggestionId: suggested)
    }

    private func json(_ change: NameChange) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(change)) as? NSDictionary)
    }

    // MARK: Grouping

    @Test func groupsResolveKeysMostUsedFirst() {
        let list = NameList(items: [item("a", count: 2), item("b", count: 9), item("c", count: 5)], groups: [["a", "b", "c"]])
        #expect(NameCleanup.groups(list, kind: .payees).map { $0.map(\.key) } == [["b", "c", "a"]])
    }

    @Test func groupsDropMissingKeysAndSingles() {
        let list = NameList(items: [item("a"), item("b"), item("c")], groups: [["a", "gone"], ["b", "c", "gone"]])
        #expect(NameCleanup.groups(list, kind: .tags).map { $0.map(\.key) } == [["b", "c"]])
    }

    @Test func hiddenGroupsStayHiddenWhateverTheKeyOrder() {
        let list = NameList(items: [item("a"), item("b"), item("c"), item("d")], groups: [["b", "a"], ["c", "d"]])
        let hidden: Set = [NameCleanup.groupID(.payees, ["a", "b"])]
        #expect(NameCleanup.groupID(.payees, ["b", "a"]) == "payees:a|b")
        #expect(NameCleanup.groups(list, kind: .payees, hidden: hidden).map { $0.map(\.key) } == [["c", "d"]])
        // The id carries the kind, so hiding a payee group leaves a tag group of the same keys.
        #expect(NameCleanup.groups(list, kind: .tags, hidden: hidden).count == 2)
    }

    @Test func filterIgnoresCaseAndSpaces() {
        let items = [item("k1", "Tim Hortons"), item("k2", "Shell")]
        #expect(NameCleanup.filter(items, " tim ").map(\.key) == ["k1"])
        #expect(NameCleanup.filter(items, "").count == 2)
    }

    // MARK: Counts and wording

    @Test func changingLeavesTheKeptNameOut() {
        let group = [item("k1", "Loblaws", count: 31), item("k2", "LOBLAWS #1032", count: 4), item("k3", "Loblaws Inc.", count: 2)]
        #expect(NameCleanup.affected(group) == 37)
        #expect(NameCleanup.changing(group, to: "Loblaws ") == 6)
        #expect(NameCleanup.changing(group, to: "Loblaws Market") == 37)
    }

    @Test func ruleSpellingsSkipTheTargetIgnoringCase() {
        let group = [item("k1", "Loblaws", variants: ["LOBLAWS"]), item("k2", "LOBLAWS #1032"), item("k3", "Loblaws Inc.")]
        #expect(NameCleanup.ruleSpellings(group, to: "Loblaws") == ["LOBLAWS #1032", "Loblaws Inc."])
    }

    @Test func clashFindsAnotherEntryWithTheName() {
        let amazon = item("k1", "Amazon", count: 31)
        let amzn = item("k2", "AMZN Mktp CA")
        #expect(NameCleanup.clash([amazon, amzn], renaming: amzn, to: " amazon") == amazon)
        #expect(NameCleanup.clash([amazon, amzn], renaming: amazon, to: "Amazon") == nil)
    }

    @Test func nameErrorsMatchTheServer() {
        #expect(NameCleanup.nameError("  ", kind: .payees) == "Give the payee a name.")
        #expect(NameCleanup.nameError("a, b", kind: .tags) == "A tag cannot contain a comma.")
        #expect(NameCleanup.nameError("a, b", kind: .payees) == nil)
        #expect(NameCleanup.nameError(String(repeating: "x", count: 101), kind: .tags) != nil)
        #expect(NameCleanup.nameError(String(repeating: "x", count: 101), kind: .payees) == nil)
    }

    @Test func messagesPreferTheServerCount() {
        #expect(NameCleanup.mergedMessage(NameChangeResult(updated: 6, rulesAdded: 2), expected: 9, target: "Loblaws")
            == "Updated 6 transactions to \"Loblaws\". Added 2 rules for future imports.")
        #expect(NameCleanup.mergedMessage(nil, expected: 1, target: "Amazon") == "Updated 1 transaction to \"Amazon\".")
        #expect(NameConfirm(.removeTags, [item("old-trip", count: 6)]).title == "Remove \"old-trip\"?")
        #expect(NameConfirm(.removeTags, [item("a"), item("b")]).subject == "2 tags")
    }

    // MARK: Requests

    @Test func mergeAndRenameSendKeysAndTrimmedTarget() throws {
        let group = [item("k1", "Loblaws"), item("k2", "LOBLAWS #1032")]
        let merge = NameCleanup.merge(group, into: " Loblaws ", kind: .payees, addImportRules: true)
        #expect(try json(merge) == ["action": "merge", "sources": ["k1", "k2"], "target": "Loblaws", "addImportRules": true])
        let rename = NameCleanup.merge([item("work")], into: "Work", kind: .tags, addImportRules: true)
        #expect(try json(rename) == ["sources": ["work"], "target": "Work"])
    }

    @Test func removingTagsSendsAnExplicitNull() throws {
        let change = try #require(NameConfirm(.removeTags, [item("old-trip")]).change)
        let body = try json(change)
        #expect(body["target"] is NSNull)
        #expect(body["sources"] as? [String] == ["old-trip"])
    }

    @Test func moveToNoteAndStopSuggesting() throws {
        let change = try #require(NameConfirm(.toNote, [item("k1"), item("k2")]).change)
        #expect(try json(change) == ["action": "to_note", "sources": ["k1", "k2"]])
        #expect(NameConfirm(.stopSuggesting, [item("k1", suggested: 4)]).change == nil)
    }

    // MARK: Decoding

    @Test func decodesBothListsFromTheFixtures() throws {
        struct Envelope: Decodable { let data: NameList }
        let payees = try JSONDecoder().decode(Envelope.self, from: #require(Fixtures.data(for: "/api/payees/manage"))).data
        let tags = try JSONDecoder().decode(Envelope.self, from: #require(Fixtures.data(for: "/api/transactions/tags/manage"))).data
        #expect(NameCleanup.groups(payees, kind: .payees).map(\.count) == [3, 2])
        #expect(payees.items.first { $0.name == "Loblaws" }?.variants == ["LOBLAWS"])
        #expect(tags.items.contains { $0.key == "old-trip" } && !tags.locked)
        let locked = try JSONDecoder().decode(NameList.self, from: Data(#"{"tags":[],"groups":[],"locked":true}"#.utf8))
        #expect(locked.locked && locked.items.isEmpty)
    }
}

import Foundation
import Testing
@testable import Finlynq

struct NameSuggestTests {
    private func payee(_ id: Int, _ name: String, _ count: Int, category: Int? = nil) -> PayeeOption {
        PayeeOption(id: id, name: name, count: count, categoryId: category)
    }

    private let payees = [
        PayeeOption(id: 1, name: "The Lobby Bar", count: 3, categoryId: 2),
        PayeeOption(id: 2, name: "Loblaws City Market", count: 6, categoryId: 1),
        PayeeOption(id: 3, name: "Globe and Mail", count: 12, categoryId: nil),
        PayeeOption(id: 4, name: "Loblaws", count: 42, categoryId: 1),
        PayeeOption(id: 5, name: "Lobster Shack", count: 2, categoryId: 2),
        PayeeOption(id: 6, name: "Metro", count: 24, categoryId: 1)
    ]

    @Test func payeesStartingWithTheTextComeFirstThenMostUsed() {
        let names = NameSuggest.payees(payees, matching: "lob").map(\.name)
        #expect(names == ["Loblaws", "Loblaws City Market", "Lobster Shack", "Globe and Mail", "The Lobby Bar"])
    }

    @Test func payeeMatchingFoldsCaseAndSpaces() {
        #expect(NameSuggest.payees(payees, matching: "  CITY   market ").map(\.id) == [2])
        #expect(NameSuggest.payees(payees, matching: "   ").isEmpty)
        #expect(NameSuggest.payees(payees, matching: "zzz").isEmpty)
    }

    @Test func payeesStopAtSixAndBreakTiesByName() {
        let many = (1...9).map { payee($0, "Shop \(10 - $0)", 5) }
        let names = NameSuggest.payees(many, matching: "shop").map(\.name)
        #expect(names == ["Shop 1", "Shop 2", "Shop 3", "Shop 4", "Shop 5", "Shop 6"])
    }

    @Test func anExactOnlyMatchOffersNothing() {
        #expect(NameSuggest.payees(payees, matching: "Metro").isEmpty)
        // Typed in another case it is still worth offering the stored spelling.
        #expect(NameSuggest.payees(payees, matching: "metro").map(\.name) == ["Metro"])
        // Two matches stay, though one is exact.
        #expect(NameSuggest.payees(payees, matching: "Loblaws").count == 2)
    }

    private let tags = [
        TagOption(tag: "weekend", count: 9), TagOption(tag: "weekly", count: 48), TagOption(tag: "wedding", count: 3),
        TagOption(tag: "vacation", count: 12), TagOption(tag: "Family", count: 21), TagOption(tag: "tax", count: 4),
        TagOption(tag: "between", count: 1)
    ]

    @Test func tagsForThePieceBeingTyped() {
        #expect(NameSuggest.tags(tags, typing: "we", after: []).map(\.tag) == ["weekly", "weekend", "wedding", "between"])
        #expect(NameSuggest.tags(tags, typing: "We ", after: ["weekly"]).map(\.tag) == ["weekend", "wedding", "between"])
    }

    @Test func anEmptyPieceSuggestsTheMostUsedTagsNotInTheField() {
        let shown = NameSuggest.tags(tags, typing: "", after: ["family"], limit: 3).map(\.tag)
        #expect(shown == ["weekly", "vacation", "weekend"])
    }

    @Test func tagsInAValue() {
        #expect(NameSuggest.tags(in: " a, ,b ,, c d ") == ["a", "b", "c d"])
        #expect(NameSuggest.tags(in: "").isEmpty)
    }

    @Test func nearDuplicateTags() {
        // Plural, case and one typo away all point at the existing tag.
        #expect(NameSuggest.nearDuplicate(of: "Vacations", in: tags)?.tag == "vacation")
        #expect(NameSuggest.nearDuplicate(of: "family", in: tags)?.tag == "Family")
        #expect(NameSuggest.nearDuplicate(of: "vacatoin", in: tags) == nil)
        #expect(NameSuggest.nearDuplicate(of: "vacaton", in: tags)?.tag == "vacation")
        #expect(NameSuggest.nearDuplicate(of: "weekenx", in: tags)?.tag == "weekend")
        // Short tags need more than one typo: "taxi" is not "tax".
        #expect(NameSuggest.nearDuplicate(of: "taxi", in: tags) == nil)
        #expect(NameSuggest.nearDuplicate(of: "taxes", in: tags)?.tag == "tax")
        // An existing tag, an empty one and an unrelated one have no near duplicate.
        #expect(NameSuggest.nearDuplicate(of: "vacation", in: tags) == nil)
        #expect(NameSuggest.nearDuplicate(of: " ", in: tags) == nil)
        #expect(NameSuggest.nearDuplicate(of: "groceries", in: tags) == nil)
    }

    @Test func theMostUsedCloseTagWins() {
        let options = [TagOption(tag: "Trip", count: 2), TagOption(tag: "trips", count: 7)]
        #expect(NameSuggest.nearDuplicate(of: "TRIP", in: options)?.tag == "trips")
    }

    @Test func boldsTheTypedText() {
        let title = SuggestionItem.bold("The Lobby Bar", typed: " lob")
        let bold = title.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(title[$0.range].characters) }
        #expect(bold == ["Lob"])
    }

    // MARK: Add's category from a payee

    private func category(_ id: Int, type: String = "E") -> Finlynq.Category {
        let json: [String: Any] = ["id": id, "type": type, "group": "G", "name": "C\(id)"]
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Finlynq.Category.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func aPickedPayeeFillsItsCategoryUnlessTheUserPickedOne() {
        let categories = [category(1), category(2), category(9, type: "I")]
        let model = AddModel()
        model.pickPayee(payee(4, "Loblaws", 42, category: 1), categories: categories)
        #expect(model.payee == "Loblaws" && model.categoryId == 1 && model.categoryFilledBy == "Loblaws")
        // Another payee replaces a category a payee brought.
        model.pickPayee(payee(5, "Lobster Shack", 2, category: 2), categories: categories)
        #expect(model.categoryId == 2 && model.categoryFilledBy == "Lobster Shack")
        // Once the user picks a category, payees leave it alone.
        model.categoryId = 1
        #expect(model.categoryFilledBy == nil)
        model.pickPayee(payee(5, "Lobster Shack", 2, category: 2), categories: categories)
        #expect(model.categoryId == 1 && model.payee == "Lobster Shack")
    }

    @Test func aPayeeCategoryOfAnotherKindIsIgnored() {
        let model = AddModel()
        model.pickPayee(payee(7, "Acme Corp", 24, category: 9), categories: [category(9, type: "I")])
        #expect(model.categoryId == nil && model.payee == "Acme Corp")
    }
}

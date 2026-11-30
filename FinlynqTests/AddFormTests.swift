import Foundation
import Testing
@testable import Finlynq

/// The Add sheet's choices that used to live in its views: the default account, what a kind change clears, the
/// category chips, and the Mac payee menu's Return key. Nested in `APIClientTests` so it shares that suite's
/// serialized run (the URLProtocol stub is global).
extension APIClientTests {
    struct AddFormTests {
        private static func account(_ id: Int, archived: Bool = false, investment: Bool = false, currency: String = "USD") -> Account {
            let json: [String: Any] = [
                "id": id, "type": "A", "group": "Banks", "currency": currency, "archived": archived,
                "isInvestment": investment, "name": "Account \(id)"
            ]
            // swiftlint:disable:next force_try
            return try! JSONDecoder().decode(Account.self, from: JSONSerialization.data(withJSONObject: json))
        }

        private static func category(_ id: Int, _ name: String, type: String = "E") -> Finlynq.Category {
            let json: [String: Any] = ["id": id, "type": type, "group": "G", "name": name]
            // swiftlint:disable:next force_try
            return try! JSONDecoder().decode(Finlynq.Category.self, from: JSONSerialization.data(withJSONObject: json))
        }

        private func client() -> APIClient {
            StubProtocol.statuses = []
            StubProtocol.requests = 0
            StubProtocol.routes = [:]
            StubProtocol.sent = []
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        /// The first open account that isn't a brokerage; archived ones never, whatever their currency.
        @Test func theDefaultAccountSkipsArchivedAndInvestmentAccounts() async throws {
            let accounts = [
                Self.account(1, archived: true), Self.account(2, investment: true), Self.account(3, currency: "EUR"), Self.account(4)
            ]
            let model = AddModel()
            model.applyDefaultAccount(accounts)
            #expect(model.accountId == 3)

            model.amountText = "12"
            model.categoryId = 8487
            #expect(try await model.save(api: client()))
            let body = try JSONSerialization.jsonObject(with: StubProtocol.sent.first?.body ?? Data()) as? [String: Any]
            #expect(body?["accountId"] as? Int == 3, "the save books it to the default account")

            let brokerageOnly = AddModel()
            brokerageOnly.applyDefaultAccount([Self.account(1, archived: true), Self.account(2, investment: true)])
            #expect(brokerageOnly.accountId == 2, "with only a brokerage open, that one")

            let picked = AddModel()
            picked.accountId = 4
            picked.applyDefaultAccount(accounts)
            #expect(picked.accountId == 4, "a picked account stays")

            let invest = AddModel(kind: .invest)
            invest.applyDefaultAccount(accounts)
            #expect(invest.accountId == nil, "the Invest form picks its own")
        }

        @Test func aKindChangeClearsTheCategoryAndAccounts() {
            let accounts = [Self.account(3), Self.account(4)]
            let model = AddModel()
            model.categoryId = 8487
            model.accountId = 4
            model.toAccountId = 3
            model.kind = .income
            model.kindChanged(accounts: accounts)
            #expect(model.categoryId == nil)
            #expect(model.toAccountId == nil)
            #expect(model.accountId == 3, "back to the default account")
        }

        /// A category picked from All shows in place of the last chip.
        @Test func aPickedCategoryJoinsTheChips() {
            let quick = (1...7).map { Self.category($0, "C\($0)") }
            let other = Self.category(20, "Other")
            let model = AddModel()
            #expect(model.displayedCategories(quick: quick, all: quick + [other]).map(\.id) == Array(1...7))
            model.categoryId = 20
            #expect(model.displayedCategories(quick: quick, all: quick + [other]).map(\.id) == [1, 2, 3, 4, 5, 6, 20])
            model.categoryId = 3
            #expect(model.displayedCategories(quick: quick, all: quick + [other]).map(\.id) == Array(1...7))
            let income = Self.category(30, "Salary", type: "I")
            model.categoryId = 30
            #expect(!model.displayedCategories(quick: quick, all: quick + [income]).contains { $0.id == 30 },
                    "a category of the other kind never shows")
        }

        /// On the Mac, Return picks the highlighted payee while the menu is open, then goes to the Add button.
        @Test func returnPicksAPayeeThenSubmits() {
            let options = [
                PayeeOption(id: 1, name: "Loblaws", count: 9, categoryId: 8486),
                PayeeOption(id: 2, name: "The Lobby Bar", count: 2, categoryId: 8487)
            ]
            #expect(PayeeMenu.matches(options, text: "Lob", picked: nil, focused: false).isEmpty, "closed until focused")
            let open = PayeeMenu.matches(options, text: "Lob", picked: nil, focused: true)
            #expect(open.map(\.name) == ["Loblaws", "The Lobby Bar"])
            var highlighted = PayeeMenu.step(0, upward: false, count: open.count)
            #expect(highlighted == 1)
            highlighted = PayeeMenu.step(highlighted, upward: false, count: open.count)
            #expect(highlighted == 0, "Down wraps to the top")
            #expect(PayeeMenu.step(0, upward: true, count: open.count) == 1, "Up wraps to the bottom")
            #expect(PayeeMenu.returnPick(open, highlighted: 1)?.name == "The Lobby Bar")
            // The picked name closes the menu, so the next Return reaches the form's default button.
            let after = PayeeMenu.matches(options, text: "The Lobby Bar", picked: "The Lobby Bar", focused: true)
            #expect(after.isEmpty)
            #expect(PayeeMenu.returnPick(after, highlighted: 0) == nil)
            #expect(!PayeeMenu.matches(options, text: "Lobl", picked: "The Lobby Bar", focused: true).isEmpty,
                    "typing again reopens it")
        }

        /// The picked payee's category fills an empty category of the right kind, and gives way to the user's own pick.
        @Test func aPickedPayeeFillsTheCategoryOfItsKind() {
            let categories = [Self.category(8486, "Groceries"), Self.category(8481, "Salary", type: "I")]
            let model = AddModel()
            model.pickPayee(PayeeOption(id: 1, name: "Loblaws", count: 9, categoryId: 8486), categories: categories)
            #expect(model.payee == "Loblaws")
            #expect(model.categoryId == 8486)
            #expect(model.categoryFilledBy == "Loblaws")
            model.pickPayee(PayeeOption(id: 3, name: "Acme", count: 1, categoryId: 8481), categories: categories)
            #expect(model.categoryId == 8486, "an income category doesn't fill an expense")
        }
    }
}

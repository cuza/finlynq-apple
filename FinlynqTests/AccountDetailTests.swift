import Foundation
import Testing
@testable import Finlynq

/// What the Accounts list and an account's page show, and what their forms send.
struct AccountDetailTests {
    private let today = APIDate.parse("2026-11-09")!
    private static let cipher = "v1:Kp6CMcX1:Gq:8iA=="

    /// A dashboard row. Nil fields are left out of the JSON, as the server leaves them out when locked.
    private func balance(
        _ id: Int, name: String? = "Chequing", alias: String? = nil, group: String = "Banks", type: String = "A",
        currency: String = "USD", archived: Bool = false, investment: Bool = false, native: Double = 100, converted: Double? = nil
    ) throws -> Dashboard.Balance {
        let fields = ["accountName": name, "alias": alias].compactMapValues { $0 }.map { "\"\($0.key)\":\"\($0.value)\"," }.joined()
        let json = """
        {\(fields)"accountId":\(id),"accountType":"\(type)","accountGroup":"\(group)","currency":"\(currency)",\
        "archived":\(archived),"isInvestment":\(investment),"balance":\(native),"convertedBalance":\(converted ?? native)}
        """
        return try JSONDecoder().decode(Dashboard.Balance.self, from: Data(json.utf8))
    }

    private func account(name: String? = "Chequing", alias: String? = nil, note: String? = nil, archived: Bool = false,
                         type: String = "A") -> Account {
        Account(id: 7, type: type, group: "Banks", currency: "CAD", archived: archived, isInvestment: false,
                name: name, alias: alias, mode: nil, csvMappingMode: nil, note: note)
    }

    private func row(_ id: Int, _ date: String, _ amount: Double, category: String? = nil, transfer: Bool = false) throws -> Transaction {
        let link = transfer ? #","linkId":"t\#(id)","kind":"transfer""# : ""
        let name = category.map { #","categoryName":"\#($0)""# } ?? ""
        let json = #"{"id":\#(id),"date":"\#(date)","accountId":7,"currency":"USD","amount":\#(amount)\#(name)\#(link)}"#
        return try JSONDecoder().decode(Transaction.self, from: Data(json.utf8))
    }

    // MARK: Names

    @Test func theNameComesFirstWithTheAliasAfterIt() throws {
        let chequing = try balance(7, name: "Chequing", alias: " 4821 ")
        #expect(chequing.name == "Chequing")
        #expect(chequing.shownAlias == "4821")
        // No name: the alias stands in for it, so it isn't repeated after it.
        let unnamed = try balance(7, name: "", alias: "4821")
        #expect(unnamed.name == "4821")
        #expect(unnamed.shownAlias == nil)
        #expect(try balance(7, alias: "  ").shownAlias == nil)
        #expect(try balance(7, name: "Visa", alias: "Visa").shownAlias == nil)
    }

    @Test func encryptedAccountValuesAreNeverShown() throws {
        let cipher = Self.cipher
        #expect(try balance(7, name: cipher, alias: "4821").name == "4821")
        #expect(try balance(7, name: cipher, alias: cipher).name == "Account 7")
        #expect(try balance(7, name: "Chequing", alias: cipher).shownAlias == nil)
        #expect(account(name: cipher, alias: "4821").displayName == "4821")
        #expect(account(name: nil, alias: cipher).displayName == "Account 7")

        let locked = try balance(7, name: "Chequing", alias: cipher, group: cipher, currency: "CAD")
        #expect(locked.shownGroup == "")
        #expect(WealthModel.subtitle(locked) == "CAD")
        #expect(WealthModel.cashTitle([locked]) == "Cash")
        let transaction = try JSONDecoder().decode(Transaction.self, from: Data(#"""
        {"id":1,"date":"2026-11-01","accountId":7,"accountName":"\#(cipher)","accountAlias":"4821","currency":"CAD","amount":-5}
        """#.utf8))
        #expect(transaction.account == "4821")
        let details = WealthModel.details(locked, account: account(name: "Chequing", alias: cipher, note: cipher))
        #expect(details.map(\.label) == ["Type", "Currency"])
        #expect(!details.contains { $0.value.hasPrefix("v1:") })
    }

    @Test func theEditorStartsEncryptedFieldsEmpty() throws {
        let fields = WealthModel.accountFields(try balance(7, name: Self.cipher, alias: Self.cipher, group: Self.cipher), account: nil)
        #expect(fields == WealthModel.AccountFields(name: "", alias: "", group: "", archived: false, isInvestment: false))
        // The saved account's values win over the dashboard's.
        let saved = WealthModel.accountFields(try balance(7, name: "Old", alias: "1"), account: account(name: "New", alias: "2"))
        #expect(saved.name == "New" && saved.alias == "2" && saved.group == "Banks")
    }

    @Test func theDetailsListTheAccountsReadableValues() throws {
        let card = try balance(7, alias: "1042", group: "Credit Cards", type: "L", currency: "CAD")
        let details = WealthModel.details(card, account: account(alias: "1042", note: "Opened 2019"))
        #expect(details.map(\.label) == ["Type", "Group", "Currency", "Alias", "Note"])
        #expect(details.map(\.value) == ["Liability", "Credit Cards", "CAD", "1042", "Opened 2019"])
        #expect(WealthModel.subtitle(card) == "Credit Cards \u{00B7} CAD")
    }

    @Test @MainActor func theBalancedCashNoteHasAShortForm() throws {
        let check = try JSONDecoder().decode(BalanceSummary.self, from: Data(#"""
        {"accountId":7,"currency":"USD","latestAnchor":{"statementDate":"2026-11-08"},"bankSideLatest":100,
        "systemSideLatest":100,"delta":0,"status":"balanced"}
        """#.utf8))
        #expect(WealthModel.cashNote(check: check, latestIn: nil) == "Balanced with the bank on Nov 8")
        #expect(WealthModel.cashNote(check: check, latestIn: nil, short: true) == "Matches bank, Nov 8")
    }

    // MARK: Lists and totals

    @Test func archivedAccountsStayOutOfListsAndPickers() throws {
        let rows = [
            try balance(1, native: 900), try balance(2, archived: true, native: 500),
            try balance(3, type: "L", native: -300), try balance(4, type: "L", archived: true, native: -700),
            try balance(5, investment: true, native: 2000), try balance(6, archived: true, investment: true, native: 50)
        ]
        #expect(WealthModel.cash(rows).map(\.accountId) == [1])
        #expect(WealthModel.debts(rows).map(\.accountId) == [3])
        #expect(WealthModel.investmentAccounts(rows).map(\.accountId) == [5])
        #expect(WealthModel.cards(rows, loans: []).map(\.accountId) == [3])
        let split = WealthModel.split(rows)
        #expect(split.assets == 2900 && split.debts == -300)
        // Add loan links only an open liability.
        let accounts = [account(type: "L"), account(archived: true, type: "L"), account()]
        #expect(WealthModel.loanAccounts(accounts).count == 1)
    }

    @Test func totalsAddTheConvertedBalancesAcrossCurrencies() throws {
        let rows = [
            try balance(1, currency: "USD", native: 100, converted: 8300),
            try balance(2, currency: "EUR", native: 50, converted: 4500),
            try balance(3, currency: "INR", native: 1000, converted: 1000),
            try balance(4, currency: "JPY", archived: true, native: 9000, converted: 5000)
        ]
        #expect(WealthModel.total(Array(rows.prefix(3))) == 13800)
        // The iPad footnote names the active accounts' other currencies.
        #expect(WealthModel.otherCurrencies(rows, display: "INR") == ["EUR", "USD"])
        #expect(WealthModel.otherCurrencies(Array(rows.suffix(2)), display: "INR").isEmpty)
    }

    @Test func anOverpaidCardIsACreditThatLowersWhatIsOwed() throws {
        let visa = try balance(1, type: "L", currency: "USD", native: -300, converted: -25000)
        let amex = try balance(2, type: "L", currency: "CAD", native: 40, converted: 2400)
        #expect(!WealthModel.isCredit(visa))
        #expect(WealthModel.isCredit(amex))
        #expect(WealthModel.owed([visa, amex]) == 22600)
        // Only credits: nothing is owed, not a negative amount.
        #expect(WealthModel.owed([amex]) == 0)
    }

    // MARK: This month

    @Test func theMacTotalsCountThisMonthsMoneyInAndOut() throws {
        let rows = [
            try row(1, "2026-11-04", -40), try row(2, "2026-11-02", -10, transfer: true), try row(3, "2026-11-01", 500),
            try row(4, "2026-10-30", -999), try row(5, "2026-11-03", 0)
        ]
        let totals = WealthModel.monthTotals(rows, today: today)
        #expect(totals == WealthModel.MonthTotals(moneyOut: 50, charges: 2, moneyIn: 500, payments: 1))
    }

    @Test func topSpendingLeavesOutTransfersAndOtherMonths() throws {
        let rows = [
            try row(1, "2026-11-04", -40, category: "Food"), try row(2, "2026-11-03", -25, category: "Food"),
            try row(3, "2026-11-02", -500, transfer: true), try row(4, "2026-10-30", -999, category: "Rent"),
            try row(5, "2026-11-01", -12), try row(6, "2026-11-01", 300, category: "Salary")
        ]
        let top = WealthModel.topSpending(rows, today: today)
        #expect(top.map(\.name) == ["Food", "Uncategorized"])
        #expect(top.map(\.total) == [65, 12])
    }

    // MARK: Saves

    @Test func addAccountTrimsAndOnlyFlagsAnAssetAsAnInvestment() {
        let input = WealthModel.accountInput(name: " TFSA ", type: "A", group: " Investments ", currency: " cad ", isInvestment: true)
        #expect(input.name == "TFSA" && input.group == "Investments" && input.currency == "CAD" && input.isInvestment)
        #expect(!WealthModel.accountInput(name: "Visa", type: "L", group: "", currency: "USD", isInvestment: true).isInvestment)
    }

    @Test func editAccountSendsEveryFieldAndClearsABlankAlias() {
        let fields = WealthModel.AccountFields(name: " Everyday ", alias: "  ", group: " Banks ", archived: true, isInvestment: false)
        let update = WealthModel.accountUpdate(id: 4100, fields)
        #expect(update.id == 4100 && update.name == "Everyday" && update.group == "Banks")
        #expect(update.alias == nil && update.archived == true && update.isInvestment == false)
        #expect(WealthModel.accountUpdate(id: 1, .init(name: "A", alias: " 4821 ")).alias == "4821")
    }
}

import Foundation
import Testing
@testable import Finlynq

struct AccountNameTests {
    private func balance(_ name: String?, alias: String?) throws -> Dashboard.Balance {
        let fields = ["accountName": name, "alias": alias].compactMapValues { $0 }.map { "\"\($0.key)\":\"\($0.value)\"," }.joined()
        let json = """
        {\(fields)"accountId":7,"accountType":"A","accountGroup":"Banks","currency":"CAD","archived":false,\
        "isInvestment":false,"balance":1,"convertedBalance":1}
        """
        return try JSONDecoder().decode(Dashboard.Balance.self, from: Data(json.utf8))
    }

    @Test func nameWinsOverAlias() throws {
        #expect(try balance("RBC Chequing", alias: "7056").name == "RBC Chequing")
        #expect(try balance("", alias: "7056").name == "7056")
        #expect(try balance(nil, alias: nil).name == "Account 7")
        let account = Account(id: 7, type: "A", group: "Banks", currency: "CAD", archived: false, isInvestment: false,
                              name: "RBC Chequing", alias: "7056", mode: nil, csvMappingMode: nil, note: nil)
        #expect(account.displayName == "RBC Chequing")
    }

    @Test func transactionRowsShowTheAccountName() throws {
        let json = """
        {"id":1,"date":"2026-11-01","accountId":7,"accountName":"Wealthsimple Chequing","accountAlias":"WS-CHEQUING",\
        "currency":"CAD","amount":-5}
        """
        let row = try JSONDecoder().decode(Transaction.self, from: Data(json.utf8))
        #expect(row.account == "Wealthsimple Chequing")
    }

    @Test func anEncryptedNoteIsNotShown() {
        let account = { (note: String?) in
            Account(id: 7, type: "A", group: "Banks", currency: "CAD", archived: false, isInvestment: false,
                    name: "Chequing", alias: nil, mode: nil, csvMappingMode: nil, note: note)
        }
        #expect(account("v1:Kp6CMcX1:Gq:8iA==").readableNote == nil)
        #expect(account("Opened 2019").readableNote == "Opened 2019")
    }

    @Test func aRowTitleSkipsEncryptedText() throws {
        let json = """
        {"id":1,"date":"2026-11-01","currency":"CAD","amount":-5,"payee":"v1:a:b:c","note":"v1:d:e:f",\
        "categoryName":"Dining"}
        """
        #expect(try JSONDecoder().decode(Transaction.self, from: Data(json.utf8)).title == "Dining")
    }
}

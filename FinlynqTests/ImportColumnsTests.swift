import Foundation
import Testing
@testable import Finlynq

struct ImportColumnsTests {
    private let bank = """
    Transaction Date,Posted Date,Description,Debit,Credit,Balance
    11/08/2026,11/09/2026,AMZN Mktp CA,27.99,,"-9,057.95"
    11/01/2026,11/02/2026,"Acme Corp, payroll",,"4,897.70","-9,030.00"
    11/xx/2026,,Bad row,1.00,,
    """

    @Test func readsQuotedCellsAndDelimiters() {
        let records = ImportColumns.records(Data("\u{FEFF}a,\"b, c\",\"say \"\"hi\"\"\"\r\n\r\n1,\"two\nlines\",3\n".utf8))
        #expect(records == [["a", "b, c", "say \"hi\""], ["1", "two\nlines", "3"]])
        #expect(ImportColumns.records(Data("Date;Amount\n08.11.2026;27,99".utf8)) == [["Date", "Amount"], ["08.11.2026", "27,99"]])
    }

    @Test func detectsLikeTheServerAndSkipsTheRest() {
        let columns = ImportColumns.detect(ImportColumns.records(Data(bank.utf8)))
        #expect(columns.fields == [.date, .skip, .payee, .amount, .skip, .skip], "Debit is read as the amount, Credit is skipped")
        #expect(columns.dateOrder == .monthDayYear)
        #expect(ImportColumns.dateOrder(["25/10/2026"]) == .dayMonthYear)
        #expect(ImportColumns.dateOrder(["2026-10-25"]) == .yearMonthDay)
    }

    @Test func moneyOutAndInMakeSignedAmounts() {
        let records = ImportColumns.records(Data(bank.utf8))
        var columns = ImportColumns.detect(records)
        columns.fields[3] = .moneyOut
        columns.fields[4] = .moneyIn
        let read = columns.read(records)
        #expect(read.rows.map(\.amount) == [-27.99, 4897.70])
        #expect(read.rows.map(\.payee) == ["AMZN Mktp CA", "Acme Corp, payroll"])
        #expect(read.rows.first?.date == "2026-11-08")
        #expect(read.unread == 1)
        let sample = columns.sample(column: 4, in: records)
        #expect(sample?.value == "4,897.70")
        #expect(sample?.date == "2026-11-01", "the first row has no credit, so the sample names its row's date")
    }

    @Test func previewKeepsTheNewestIncome() {
        func row(_ date: String, _ amount: Double) -> ImportColumns.Row { .init(date: date, payee: "", amount: amount, note: "") }
        let rows = [row("2026-11-08", -1), row("2026-11-07", -2), row("2026-11-03", -3), row("2026-11-01", 5)]
        #expect(ImportColumns.preview(rows, count: 2).map(\.amount) == [-1, 5])
        #expect(ImportColumns.preview(rows, count: 3).map(\.amount) == [-1, -2, 5])
        #expect(ImportColumns.preview(Array(rows.prefix(3)), count: 2).map(\.amount) == [-1, -2])
    }

    @Test func withoutDateOrMoneyNothingIsRead() {
        let records = ImportColumns.records(Data(bank.utf8))
        let columns = ImportColumns(fields: [.date, .skip, .payee, .skip, .skip, .skip])
        #expect(!columns.isReady)
        #expect(columns.read(records).rows.isEmpty)
        #expect(columns.read(records).unread == 3)
    }

    @Test func spendingAsPositiveFlipsTheAmountColumn() {
        let records = [["Date", "Amount"], ["2026-11-08", "27.99"]]
        var columns = ImportColumns(fields: [.date, .amount], dateOrder: .yearMonthDay)
        columns.spendingIsPositive = true
        #expect(columns.read(records).rows.first?.amount == -27.99)
    }

    @Test func noHeaderRowReadsTheFirstRow() {
        let records = [["2026-11-08", "-5"]]
        let columns = ImportColumns(fields: [.date, .amount], dateOrder: .yearMonthDay, hasHeader: false)
        #expect(columns.headers(records) == ["Column 1", "Column 2"])
        #expect(columns.read(records).rows.count == 1)
    }

    @Test func readsDatesAndNumbers() {
        #expect(ImportColumns.date("11/08/2026", order: .monthDayYear) == "2026-11-08")
        #expect(ImportColumns.date("11/08/2026", order: .dayMonthYear) == "2026-08-11")
        #expect(ImportColumns.date("8-Nov-26", order: .monthDayYear) == "2026-11-08")
        #expect(ImportColumns.date("Nov 8, 2026", order: .dayMonthYear) == "2026-11-08")
        #expect(ImportColumns.date("13/13/2026", order: .monthDayYear) == nil)
        #expect(ImportColumns.number("1,234.56") == 1234.56)
        #expect(ImportColumns.number("1.234,56") == 1234.56)
        #expect(ImportColumns.number("27,99") == 27.99)
        #expect(ImportColumns.number("1,234") == 1234)
        #expect(ImportColumns.number("(27.99)") == -27.99)
        #expect(ImportColumns.number("\u{2212}$5") == -5)
        #expect(ImportColumns.number("") == nil)
    }

    @Test func canonicalCSVRoundTrips() {
        let row = ImportColumns.Row(date: "2026-11-01", payee: "Acme \"Corp\", payroll", amount: 4897.7, note: "")
        let records = ImportColumns.records(ImportColumns.csv([row], account: "Chequing"))
        #expect(records == [
            ["Date", "Account", "Amount", "Payee", "Note"], ["2026-11-01", "Chequing", "4897.7", "Acme \"Corp\", payroll", ""]
        ])
    }

    @Test func savedMappingNeedsTheSameHeaders() throws {
        let defaults = try #require(UserDefaults(suiteName: "ImportColumnsTests"))
        defaults.removePersistentDomain(forName: "ImportColumnsTests")
        let columns = ImportColumns(fields: [.date, .moneyOut, .moneyIn])
        ImportColumns.save(columns, headers: ["D", "Out", "In"], accountId: 7, defaults: defaults)
        #expect(ImportColumns.saved(accountId: 7, headers: ["D", "Out", "In"], defaults: defaults) == columns)
        #expect(ImportColumns.saved(accountId: 7, headers: ["D", "Amount"], defaults: defaults) == nil)
        #expect(ImportColumns.saved(accountId: 8, headers: ["D", "Out", "In"], defaults: defaults) == nil)
        ImportColumns.save(nil, headers: [], accountId: 7, defaults: defaults)
        #expect(ImportColumns.saved(accountId: 7, headers: ["D", "Out", "In"], defaults: defaults) == nil)
    }
}

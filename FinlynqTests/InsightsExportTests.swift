import Foundation
import Testing
@testable import Finlynq

/// Tax time's figures and CSV, and the income statement and category spending export names.
struct InsightsExportTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func dividends(_ rows: String) throws -> DividendIncome {
        let json = #"{"rows":[\#(rows)],"totals":{"amount":0,"rowCount":0,"byCurrency":{}}}"#
        return try JSONDecoder().decode(DividendIncome.self, from: Data(json.utf8))
    }

    private func gains(_ rows: String) throws -> RealizedGains {
        let json = #"{"rows":[\#(rows)],"totals":{"realizedGain":0,"qtyClosed":0,"rowCount":0,"byCurrency":{}}}"#
        return try JSONDecoder().decode(RealizedGains.self, from: Data(json.utf8))
    }

    private func sale(_ id: Int, gain: Double, currency: String = "USD", term: String? = nil, days: Int? = nil,
                      name: String = "VTI", account: String = "Brokerage") -> String {
        let term = term.map { #""\#($0)""# } ?? "null"
        return #"{"closureId":\#(id),"closeDate":"2026-03-04T00:00:00Z","holdingName":"\#(name)","accountName":"\#(account)","#
            + #""qtyClosed":2.5,"proceedsPerShare":10,"costPerShare":8,"realizedGain":\#(gain),"currency":"\#(currency)","#
            + #""daysHeld":\#(days.map(String.init) ?? "null"),"term":\#(term)}"#
    }

    private func dividend(_ id: Int, amount: Double, currency: String = "USD", holding: String? = "VTI", extra: String = "") -> String {
        let name = holding.map { #""\#($0)""# } ?? "null"
        return #"{"txId":\#(id),"date":"2026-06-30","amount":\#(amount),"currency":"\#(currency)","holdingName":\#(name),"#
            + #""accountName":"TFSA"\#(extra)}"#
    }

    // MARK: Tax

    @Test func taxExportListsDividendsThenSales() throws {
        let data = TaxView.Data(
            dividends: try dividends([
                dividend(1, amount: 12.5),
                dividend(2, amount: -1.88, extra: #","isWithholding":true"#),
                dividend(3, amount: 4, holding: nil, extra: #","isReinvested":true,"payee":"=HYPERLINK(1)""#)
            ].joined(separator: ",")),
            gains: try gains(sale(9, gain: 5, term: "long", name: "Fund, Class A"))
        )
        let export = TaxModel.export(data, year: 2026)
        #expect(export.name == "Finlynq tax 2026.csv")
        let lines = export.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines == [
            "Kind,Date,Holding,Account,Quantity,Amount,Currency,Term",
            "Dividend,2026-06-30,VTI,TFSA,,12.50,USD,",
            "Withholding,2026-06-30,VTI,TFSA,,-1.88,USD,",
            "Dividend reinvested,2026-06-30,'=HYPERLINK(1),TFSA,,4.00,USD,",
            "Realized gain,2026-03-04,\"Fund, Class A\",Brokerage,2.50,5.00,USD,long",
            ""
        ])
    }

    @Test func taxExportWithNothingLoadedIsJustTheHeader() {
        let export = TaxModel.export(TaxView.Data(dividends: nil, gains: nil), year: 2025)
        #expect(export.text == "Kind,Date,Holding,Account,Quantity,Amount,Currency,Term\n")
        #expect(export.name == "Finlynq tax 2025.csv")
    }

    @Test func gainsSplitByTermOrDaysHeld() throws {
        let rows = try gains([
            sale(1, gain: 100, term: "long"),
            sale(2, gain: 40, days: 400),
            sale(3, gain: -30, term: "short", days: 20),
            sale(4, gain: 7)
        ].joined(separator: ",")).rows
        let split = TaxModel.split(rows)
        #expect(split.long == 140, "a server term, or over 365 days without one")
        #expect(split.short == -23)
    }

    @Test func taxCurrenciesPutTheMostUsedFirstAndBreakTiesTheSameWay() throws {
        let data = TaxView.Data(
            dividends: try dividends(
                [dividend(1, amount: 1, currency: "CAD"), dividend(2, amount: 1, currency: "USD")].joined(separator: ",")
            ),
            gains: try gains([sale(1, gain: 1, currency: "USD", account: "RRSP"), sale(2, gain: 1, currency: "JPY")].joined(separator: ","))
        )
        #expect(TaxModel.currencies(data) == ["USD", "CAD", "JPY"])
        let tie = TaxView.Data(dividends: try dividends(dividend(1, amount: 1, currency: "USD")),
                               gains: try gains(sale(1, gain: 1, currency: "CAD")))
        #expect(TaxModel.currencies(tie) == ["CAD", "USD"])
        #expect(TaxModel.accounts(data) == ["Brokerage", "RRSP", "TFSA"])
    }

    // MARK: Statement and category spending

    @Test func statementRangesAndTheirExportName() {
        let today = day(2026, 11, 9)
        let custom = (day(2026, 2, 1), day(2026, 4, 30))
        let thisYear = StatementModel.bounds(.thisYear, today: today, custom: custom)
        #expect(thisYear == (day(2026, 1, 1), today), "this year ends today")
        #expect(StatementModel.bounds(.lastYear, today: today, custom: custom) == (day(2025, 1, 1), day(2025, 12, 31)))
        #expect(StatementModel.bounds(.custom, today: today, custom: custom) == custom)
        #expect(StatementModel.exportName(thisYear) == "Finlynq income statement 2026-01-01 to 2026-11-09.csv")
    }

    @Test func categoryExportNamesTheCategoryAndRange() {
        #expect(CategorySpendingModel.exportName(category: "Dining", start: "2026-11-01", end: "2026-11-30")
                == "Finlynq Dining 2026-11-01 to 2026-11-30.csv")
        #expect(CategorySpendingModel.exportName(category: nil, start: "2026-11-01", end: "2026-11-30")
                == "Finlynq category 2026-11-01 to 2026-11-30.csv")
        #expect(CategorySpendingModel.exportName(category: "Food/Dining: out", start: "2026-11-01", end: "2026-11-30")
                == "Finlynq Food-Dining- out 2026-11-01 to 2026-11-30.csv", "no slash or colon in a file name")
    }
}

import Foundation
import Testing
@testable import Finlynq

/// How Investments and a holding's page name holdings, what Edit holding starts from and sends, and Buy and Sell.
struct HoldingDisplayTests {
    private static let cipher = "v1:p2qNPC2iEYB5:sZPM1EvSTA==:aV8Sl7DFR"
    private let today = APIDate.parse("2026-11-09")!

    private func holding(
        symbol: String?, name: String, description: String? = nil, value: Double = 1000
    ) throws -> PortfolioOverview.Holding {
        let optional = ["symbol": symbol, "description": description].compactMapValues { $0 }.map { "\"\($0.key)\":\"\($0.value)\"," }
            .joined()
        let json = """
        {\(optional)"key":"eq:\(symbol ?? name)","name":"\(name)","assetType":"etf","totalQty":10,"costBasisDisplay":800,\
        "marketValueDisplay":\(value),"unrealizedGainDisplay":200,"realizedGainDisplay":0,"dividendsDisplay":0,\
        "totalReturnDisplay":200,"accountCount":1}
        """
        return try JSONDecoder().decode(PortfolioOverview.Holding.self, from: Data(json.utf8))
    }

    private func position(_ id: Int, account: Int?, accountName: String?, name: String? = "VTI", symbol: String? = "VTI",
                          type: String = "etf") throws -> PortfolioOverview.Position {
        let optional = ["accountName": accountName, "name": name, "symbol": symbol].compactMapValues { $0 }
            .map { "\"\($0.key)\":\"\($0.value)\"," }.joined()
        let json = #"{\#(optional)"id":\#(id),\#(account.map { #""accountId":\#($0),"# } ?? "")"currency":"USD","assetType":"\#(type)"}"#
        return try JSONDecoder().decode(PortfolioOverview.Position.self, from: Data(json.utf8))
    }

    // MARK: Names

    @Test func aHoldingIsTitledByItsTickerElseItsName() throws {
        let fund = try holding(symbol: "VTI", name: "VTI", description: "Vanguard Total Stock Market ETF")
        #expect(fund.title == "VTI")
        #expect(fund.longName == "Vanguard Total Stock Market ETF")
        let gold = try holding(symbol: nil, name: "Gold bar")
        #expect(gold.title == "Gold bar" && gold.longName == "Gold bar")
        // The name only repeats the ticker, so there is no long name to show.
        #expect(try holding(symbol: "AAPL", name: "AAPL").longName == nil)
    }

    @Test func encryptedHoldingValuesAreNeverShown() throws {
        let cipher = Self.cipher
        let named = try holding(symbol: cipher, name: "Bitcoin", description: cipher)
        #expect(named.title == "Bitcoin")
        #expect(named.longName == "Bitcoin")
        let hidden = try holding(symbol: cipher, name: cipher)
        #expect(hidden.title == "Holding" && hidden.longName == nil)
        #expect(hidden.listSubtitle == "")
        #expect(WealthModel.topHoldings([hidden], limit: 4).map(\.name) == ["Holding"])
        #expect(!WealthModel.holdingsCSV([hidden]).contains("v1:"))
        let row = try position(1, account: 4102, accountName: cipher, name: cipher, symbol: cipher)
        #expect(row.label == "Holding")
        #expect(WealthModel.heldIn([row, try position(2, account: 4105, accountName: "TFSA")]) == ["TFSA"])
    }

    // MARK: Edit holding

    @Test func editHoldingStartsFromTheSavedRowWithEncryptedValuesEmpty() throws {
        let positions = [try position(3543, account: 4102, accountName: "Brokerage", type: "crypto")]
        let fromPosition = WealthModel.holdingFields(3543, positions: positions, rows: [])
        #expect(fromPosition == .init(name: "VTI", symbol: "VTI", currency: "USD", isCrypto: true, note: ""))
        let rows = try JSONDecoder().decode([PortfolioHolding].self, from: Data("""
        [{"id":3543,"accountId":4102,"name":"\(Self.cipher)","symbol":"VTI","currency":"CAD","isCrypto":0,"note":"\(Self.cipher)"}]
        """.utf8))
        let fromRow = WealthModel.holdingFields(3543, positions: positions, rows: rows)
        #expect(fromRow == .init(name: "", symbol: "VTI", currency: "CAD", isCrypto: false, note: ""))
    }

    @Test func editHoldingSendsTheTrimmedChangedFields() {
        let original = WealthModel.HoldingFields(name: "VTI", symbol: "VTI", currency: "USD", isCrypto: false, note: "")
        let typed = WealthModel.HoldingFields(name: " VTI ", symbol: " VT ", currency: " cad ", isCrypto: false, note: "")
        let update = WealthModel.holdingUpdate(id: 3543, original: original, edited: WealthModel.trimmed(typed))
        #expect(update == HoldingUpdate(id: 3543, symbol: "VT", currency: "CAD"))
        #expect(WealthModel.holdingUpdate(id: 3543, original: original, edited: WealthModel.trimmed(original)) == nil)
    }

    // MARK: Buy and Sell

    @MainActor
    @Test func buyAndSellOpenTheAddSheetOnTheHoldingInItsFirstAccount() throws {
        let fund = try holding(symbol: "VTI", name: "VTI")
        let positions = [
            try position(3543, account: 4102, accountName: "Brokerage"), try position(3544, account: 4105, accountName: "TFSA")
        ]
        let buy = WealthModel.tradePrefill(.buy, holding: fund, positions: positions)
        #expect(buy.operation == .buy && buy.symbol == "VTI" && buy.accountId == 4102)
        let sell = WealthModel.tradePrefill(.sell, holding: fund, positions: [])
        #expect(sell.operation == .sell && sell.accountId == nil)
    }

    // MARK: Currencies

    @Test func aHoldingInOneCurrencyShowsItsOwnFiguresElseTheDisplayCurrency() throws {
        let json = """
        {"key":"eq:VTI","symbol":"VTI","name":"VTI","assetType":"etf","totalQty":25,"avgCostDisplay":26958,"currentPriceDisplay":34834,\
        "costBasisDisplay":673969,"marketValueDisplay":870873,"unrealizedGainDisplay":196904,"realizedGainDisplay":0,\
        "dividendsDisplay":10,"totalReturnDisplay":196914,"dayChangeDisplay":21061.5,"accountCount":1%@}
        """
        let usd = #","nativeCurrency":"USD","avgCostNative":280,"currentPriceNative":370.9,"marketValueNative":9272.5,"#
            + #""unrealizedGainNative":2272.5,"dividendsNative":0.1,"totalReturnNative":2272.6,"dayChangeNative":224.25"#
        let decode = { (extra: String) in
            try JSONDecoder().decode(PortfolioOverview.Holding.self, from: Data(json.replacingOccurrences(of: "%@", with: extra).utf8))
        }
        let native = try decode(usd)
        let own = WealthModel.figures(native, display: "INR")
        #expect(own == .init(currency: "USD", price: 370.9, dayChange: 8.97, positionChange: 224.25, value: 9272.5, avgCost: 280,
                             unrealized: 2272.5, totalReturn: 2272.6, dividends: 0.1))
        // Held in two currencies: the server sends no native fields, so every figure is in the display currency.
        let mixed = try decode("")
        let display = WealthModel.figures(mixed, display: "INR")
        #expect(display.currency == "INR" && display.price == 34834 && display.value == 870873 && display.dayChange == 842.46)
    }

    @Test func nativeFiguresHaveNativePercents() throws {
        // The base VTI holding: the server's 29.22% is in rupees, cost converted at the purchase rates.
        let data = try #require(Fixtures.data(for: "/api/portfolio/overview", set: "1"))
        let overview = try JSONDecoder().decode(PortfolioOverview.self, from: data)
        let vti = try #require(overview.byHolding.first { $0.symbol == "VTI" })
        let figures = WealthModel.figures(vti, display: "INR")
        #expect(figures.currency == "USD")
        #expect(abs((figures.unrealizedPct ?? 0) - 32.46) < 0.01, "US$2,272.50 on US$7,000")
        #expect(abs((figures.totalReturnPct ?? 0) - 32.46) < 0.01)
        #expect(vti.unrealizedGainPct == 29.22)
    }

    @Test func aLossInParenthesesKeepsItsMinus() {
        #expect((-37.6).gainPercent == "\u{2212}" + 37.6.formatted(.number.precision(.fractionLength(1))) + "%")
        #expect(29.2.gainPercent == 29.2.formatted(.number.precision(.fractionLength(1))) + "%")
    }

    @Test func heavyHoldingsEachHaveTheirOwnFigures() throws {
        let data = try #require(Fixtures.data(for: "/api/portfolio/overview", set: "heavy"))
        let rows = try JSONDecoder().decode(PortfolioOverview.self, from: data).byHolding
        #expect(Set(rows.compactMap(\.currentPriceDisplay)).count == rows.count)
        #expect(Set(rows.compactMap(\.unrealizedGainPct)).count > rows.count / 2)
    }

    @Test func aGroupedPositionNamesItselfOnceAndGainsInTheDisplayCurrency() throws {
        let json = #"{"id":1,"name":"VTI","symbol":"VTI","assetType":"stock","costBasisDisplay":800,"unrealizedGainDisplay":-200,"#
            + #""unrealizedGainPct":5}"#
        let position = try JSONDecoder().decode(PortfolioOverview.Position.self, from: Data(json.utf8))
        #expect(position.label == "VTI" && position.subtitle == "Stock")
        #expect(position.displayGainPct == -25)
    }

    @Test func aLotsGainNeedsACostInTheSameCurrency() throws {
        let lots = try JSONDecoder().decode([HoldingLots.Lot].self, from: Data("""
        [{"id":1,"openDate":"2026-05-19","status":"open","qtyOriginal":10,"qtyRemaining":10,"costPerShare":280,"currency":"USD"},
         {"id":2,"openDate":"2024-01-02","status":"open","qtyOriginal":5,"qtyRemaining":5,"costPerShare":200,"currency":"CAD"}]
        """.utf8))
        #expect(WealthModel.lotGain(lots[0], price: 350, currency: "USD") == 25)
        #expect(WealthModel.lotGain(lots[1], price: 350, currency: "USD") == nil)
        #expect(WealthModel.lotGain(lots[0], price: nil, currency: "USD") == nil)
        #expect(WealthModel.isShortTerm(lots[0], today: today))
        #expect(!WealthModel.isShortTerm(lots[1], today: today))
    }

    // MARK: Charts

    @Test func theHoldingChartAddsItsRowsInsideThePeriod() throws {
        let performance = try JSONDecoder().decode(HoldingPerformance.self, from: Data("""
        {"currency":"USD","points":[
         {"date":"2025-10-01","members":[{"id":1,"name":"VTI","value":5}]},
         {"date":"2026-06-01","members":[{"id":1,"name":"VTI","value":100},{"id":2,"name":"VTI","value":50},
          {"id":9,"name":"VOO","value":7}]},
         {"date":"2026-07-01","members":[{"name":"VTI","value":120},{"id":9,"name":"VOO","value":8}]},
         {"date":"2026-08-01","members":[{"id":9,"name":"VOO","value":9}]}]}
        """.utf8))
        let fund = try holding(symbol: "VTI", name: "VTI")
        let series = WealthModel.holdingSeries(performance, holding: fund, positionIds: [1, 2], period: "1y", today: today)
        #expect(series.map(\.value) == [150, 120])
        #expect(series.first?.day == APIDate.parse("2026-06-01"))
    }

    @Test func thePerformanceChartEndsAtTodaysDisplayValue() throws {
        let performance = try JSONDecoder().decode(PortfolioPerformance.self, from: Data("""
        {"currency":"USD","series":[{"date":"2026-01-05","marketValue":100,"costBasis":90},
         {"date":"2026-11-01","marketValue":200,"costBasis":150}]}
        """.utf8))
        let points = WealthModel.performancePoints(performance, display: 16600, period: "ytd", today: today)
        #expect(points.map(\.value) == [8300, 16600])
        #expect(points.map(\.cost) == [7470, 12450])
    }
}

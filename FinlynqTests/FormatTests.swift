import SwiftUI
import Testing
@testable import Finlynq

/// Money text. The symbol depends on the test machine's locale ("$" or "US$"), so these check the digits and signs.
@MainActor struct FormatTests {
    @Test func moneyUsesEachCurrencysOwnDecimals() {
        #expect(1234.5678.money("USD").hasSuffix("1,234.57"))
        #expect(1234.5678.money("JPY").hasSuffix("1,235"), "yen have no minor unit")
        #expect(1234.5678.money("KWD").hasSuffix("1,234.568"), "dinars have three decimals")
        #expect(12.0.money("JPY").hasSuffix("12"))
        #expect(12.0.money("KWD").hasSuffix("12.000"))
        #expect(12.0.money(nil).hasSuffix("12.00"), "no currency means USD")
    }

    @Test func wholeUnitsDropDecimalsInEveryCurrency() {
        #expect(1234.5678.money("USD", cents: false).hasSuffix("1,235"))
        #expect(1234.5678.money("KWD", cents: false).hasSuffix("1,235"))
        #expect(1234.5678.money("JPY", cents: false).hasSuffix("1,235"))
        #expect((-1282.4).wholeMoney("JPY").hasPrefix("\u{2212}"))
        #expect((-1282.4).wholeMoney("JPY").hasSuffix("1,282"))
    }

    @Test func signsUseTheMinusCharacterAndAPlusWhenSigned() {
        #expect(MoneyText.format(-5, currency: "KWD").hasPrefix("\u{2212}"))
        #expect(MoneyText.format(-5, currency: "KWD").hasSuffix("5.000"))
        #expect(MoneyText.format(5, currency: "JPY", signed: true).hasPrefix("+"))
        #expect(!MoneyText.format(0, currency: "JPY", signed: true).hasPrefix("+"))
        #expect(!MoneyText.format(5, currency: "JPY").hasPrefix("+"))
    }

    @Test func aConvertedRowKeepsItsSignOnBothLines() {
        let lines = RowAmount.lines(-9057.95, currency: "USD", display: "INR", rate: 93.92, signed: false)
        #expect(lines.main.hasPrefix("\u{2212}"))
        #expect(lines.native == "\u{2212}" + 9057.95.money("USD"))
        let income = RowAmount.lines(38.26, currency: "USD", display: "INR", rate: 93.92, signed: true)
        #expect(income.main.hasPrefix("+") && income.native?.hasPrefix("+") == true)
        let local = RowAmount.lines(-5, currency: "INR", display: "INR", rate: 1, signed: false)
        #expect(local.native == nil && local.main.hasPrefix("\u{2212}"))
        #expect(RowAmount.lines(-5, currency: "USD", display: "INR", rate: nil, signed: false).native == nil, "no rate")
    }

    @Test func aTotalOverOtherCurrenciesIsApproximate() {
        let mixed = 1500.0.total("JPY", over: ["JPY", "USD"])
        #expect(mixed.hasPrefix("\u{2248}"))
        #expect(mixed.hasSuffix("1,500"))
        #expect(!1500.0.total("JPY", over: ["JPY", "JPY"]).hasPrefix("\u{2248}"), "every row is in the total's currency")
        #expect(!0.0.total("KWD", over: ["USD"]).hasPrefix("\u{2248}"), "zero is exact whatever it was converted from")
        #expect(!1500.0.total("JPY", over: []).hasPrefix("\u{2248}"))
        let negative = (-2.5).total("KWD", over: ["USD"], signed: true, cents: true)
        #expect(negative == "\u{2248}\u{2212}" + 2.5.money("KWD"))
        #expect(2.5.total("KWD", over: ["KWD"], signed: true, cents: true) == "+" + 2.5.money("KWD"))
    }

    @Test func compactMoneyShortensLargeAmounts() {
        #expect(12_345.0.compactMoney("USD").hasSuffix("12.3K"))
        #expect(1_250_000.0.compactMoney("JPY").hasSuffix("1.25M"))
        #expect(950.0.compactMoney("KWD").hasSuffix("950"))
        #expect((-1_000_000.0).compactMoney("INR") == "\u{2212}" + 1_000_000.0.compactMoney("INR"), "a true minus, as amounts use")
    }

    @Test func percentAndGainColor() {
        #expect(12.34.percent == 0.1234.formatted(.percent.precision(.fractionLength(1))))
        #expect(Color.gain(3) == .green)
        #expect(Color.gain(-3) == .red)
        #expect(Color.gain(0) == .secondary)
    }
}

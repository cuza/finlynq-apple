import Foundation
import Testing
@testable import Finlynq

struct CategorySpendingModelTests {
    private func row(
        _ id: Int, _ date: String, _ amount: Double, payee: String, currency: String = "CAD", link: String? = nil
    ) -> Transaction {
        let json: [String: Any?] = [
            "id": id, "date": date, "currency": currency, "amount": amount, "categoryName": "Dining", "categoryType": "E",
            "linkId": link, "payee": payee
        ]
        // swiftlint:disable:next force_try
        let data = try! JSONSerialization.data(withJSONObject: json.compactMapValues { $0 })
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Transaction.self, from: data)
    }

    @Test func payeesRankByConvertedSpending() {
        let rows = [
            row(1, "2026-11-01", -40, payee: "Sushi"), row(2, "2026-11-02", -30, payee: "Pai"),
            row(3, "2026-11-03", -25, payee: "Pai"), row(4, "2026-11-04", -50, payee: "Diner", currency: "USD"),
            row(5, "2026-11-05", -10, payee: "Cafe", currency: "EUR"), row(6, "2026-11-06", -99, payee: "Pai", link: "t")
        ]
        let payees = CategorySpendingModel.payees(rows, rates: ["CAD": 1, "USD": 1.4], sign: -1)
        // USD converts, EUR has no rate and drops out, and the transfer doesn't count.
        #expect(payees.map(\.name) == ["Diner", "Pai", "Sushi"])
        #expect(payees.map(\.total) == [70, 55, 40])
        #expect(payees[1].count == 2)
    }

    @Test func groupsByMonthNewestFirst() {
        let rows = [row(1, "2026-10-30", -1, payee: "A"), row(2, "2026-11-02", -1, payee: "B"), row(3, "2026-10-01", -1, payee: "C")]
        let groups = CategorySpendingModel.groupByMonth(rows)
        #expect(groups.map(\.month) == ["2026-11", "2026-10"])
        #expect(groups.last?.rows.map(\.id) == [1, 3])
    }

    @Test func columnBoundsClipToTheRange() {
        let range = (start: "2026-01-15", end: "2026-11-13")
        #expect(CategorySpendingModel.bounds(of: ["2026-02"], within: range) == ("2026-02-01", "2026-02-28"))
        #expect(CategorySpendingModel.bounds(of: ["2026-01", "2026-02", "2026-03"], within: range) == ("2026-01-15", "2026-03-31"))
        #expect(CategorySpendingModel.bounds(of: ["2026-11"], within: range) == ("2026-11-01", "2026-11-13"))
    }
}

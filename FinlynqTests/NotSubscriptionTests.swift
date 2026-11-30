import Foundation
import Testing
@testable import Finlynq

struct NotSubscriptionTests {
    private func suggestion(_ payee: String) -> RecurringSuggestion {
        RecurringSuggestion(payee: payee, avgAmount: -10, currency: "USD", avgAmountDisplay: nil, frequency: "monthly", count: 6,
                            lastDate: nil, nextDate: nil, accountId: 1, categoryId: nil)
    }

    private let saved = [SubscriptionDismissal(id: 31, payee: "Amazon Marketplace", createdAt: nil),
                         SubscriptionDismissal(id: 32, payee: nil, createdAt: nil)]

    @Test func markedRowsStayWithUndoAndSavedOnesLeave() {
        let found = ["Spotify", "GoodLife Fitness", "amazon marketplace "].map(suggestion)
        let rows = NotSubscription.rows(found, dismissed: saved, marked: ["Goodlife fitness"])
        #expect(rows.map(\.suggestion.payee) == ["Spotify", "GoodLife Fitness"])
        #expect(rows.map(\.marked) == [false, true])
        // Undo empties the marked set and the row is a suggestion again.
        #expect(NotSubscription.rows(found, dismissed: saved, marked: []).map(\.marked) == [false, false])
    }

    @Test func itemsListTheSavedThenTheNewlyMarked() {
        let items = NotSubscription.items(dismissed: saved, marked: ["AMAZON MARKETPLACE", "GoodLife Fitness"])
        #expect(items.map(\.payee) == ["Amazon Marketplace", nil, "GoodLife Fitness"])
        #expect(items.map(\.dismissalId) == [31, 32, nil])
        #expect(Set(items.map(\.id)).count == 3)
        #expect(NotSubscription.items(dismissed: [], marked: []).isEmpty)
    }
}

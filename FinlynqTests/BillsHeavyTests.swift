import Foundation
import Testing
@testable import Finlynq

/// Bills on the heavy fixtures: 35 bills in four currencies (3 paused, 6 due the same day), encrypted notes, 60 found
/// payees and 10 marked not a subscription. Today is November 9, 2026.
@MainActor
struct BillsHeavyTests {
    private let server = FixtureServer(set: "heavy")
    private var api: APIClient { APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: server) }
    private var today: Date { Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 11, day: 9))! }

    @Test func figuresCountActiveBillsInTheDisplayCurrency() async throws {
        let bills = try await api.subscriptions()
        #expect(bills.count == 35 && BillsModel.active(bills).count == 32)
        let expected = bills.filter { $0.status == "active" }
            .reduce(0.0) { $0 + BudgetModel.perMonth($1.displayAmount ?? $1.amount, frequency: $1.frequency) }
        #expect(abs(BillsModel.perMonth(bills) - expected) < 0.01)
        // Bills charged in another currency show their own amount beside the display one.
        let foreign = bills.filter { $0.currency != "INR" }
        #expect(!foreign.isEmpty && foreign.allSatisfy { BillsModel.native($0, currency: "INR") != nil })
        // The Upcoming table lists every active bill's dates in the next 30 days, never a paused one.
        let upcoming = BillsModel.upcoming(bills, budget: nil, today: today)
        let paused = Set(bills.filter { $0.status == "paused" }.map(\.displayName))
        #expect(upcoming.allSatisfy { !paused.contains($0.name) })
        let dueSoon = BillsModel.active(bills).filter { ("2026-11-09"..."2026-12-09").contains($0.nextDate ?? "") }.map(\.displayName)
        #expect(!dueSoon.isEmpty && Set(dueSoon).isSubset(of: Set(upcoming.map(\.name))))
        #expect(upcoming.map(\.date) == upcoming.map(\.date).sorted())
    }

    @Test func pausingABillWithAnEncryptedNoteLeavesTheNoteAlone() async throws {
        let bills = try await api.subscriptions()
        let locked = try #require(bills.first { $0.notes?.hasPrefix("v1:") == true })
        try await api.updateSubscription(id: locked.id, BillsModel.pauseInput(locked, paused: true))
        let write = try #require(server.writes.last)
        #expect(write.method == "PUT" && write.path == "/api/subscriptions")
        // The server re-encrypts any note it is sent, so sending the ciphertext back would replace the note with it.
        #expect(!write.body.contains("v1:") && !write.body.contains("\"notes\""))
        #expect(write.body.contains("\"status\":\"paused\"") && write.body.contains("\"id\":\(locked.id)"))
        // Editing keeps the note out the same way.
        let draft = BillDraft(editing: locked, today: today)
        let edit = try #require(draft.input(accounts: [], editing: locked, currency: "INR"))
        #expect(edit.notes == nil)
    }

    @Test func foundPayeesLeaveOutTrackedAndMarkedOnes() async throws {
        let bills = try await api.subscriptions()
        let found = try await api.recurringSuggestions()
        let dismissed = try await api.subscriptionDismissals()
        let categories = try await api.categories()
        let rows = NotSubscription.rows(BillsModel.untracked(found, subscriptions: bills, categories: categories),
                                        dismissed: dismissed, marked: [])
        let marked = Set(dismissed.compactMap(\.payee).map(NotSubscription.key))
        #expect(!rows.isEmpty && rows.allSatisfy { !marked.contains(NotSubscription.key($0.suggestion.payee)) })
        #expect(rows.allSatisfy { $0.suggestion.avgAmount < 0 })
        #expect(NotSubscription.items(dismissed: dismissed, marked: []).count == dismissed.count)
    }
}

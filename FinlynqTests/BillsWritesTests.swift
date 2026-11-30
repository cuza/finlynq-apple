import Foundation
import Testing
@testable import Finlynq

extension APIClientTests {
    /// What Bills sends: Pause, Delete, Track, Not a subscription, Undo and Suggest again. Nested to share
    /// `APIClientTests`' serialized run (the URLProtocol stub is global).
    @MainActor struct BillsWritesTests {
        private func client(statuses: [Int] = []) -> APIClient {
            StubProtocol.statuses = statuses
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = [:]
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private func json(_ index: Int) -> [String: Any] {
            (StubProtocol.sent[index].body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }

        private func sent(_ index: Int) -> String { "\(StubProtocol.sent[index].method) \(StubProtocol.sent[index].url)" }

        private let spotify = RecurringSuggestion(payee: "Spotify", avgAmount: -11.99, currency: "USD", avgAmountDisplay: nil,
                                                  frequency: "monthly", count: 6, lastDate: nil, nextDate: "2026-11-12",
                                                  accountId: 4102, categoryId: nil)

        @Test func pauseSendsTheIdBesideTheFieldsAndDeleteSendsItInTheQuery() async throws {
            let api = client()
            let netflix = BillsModelTests.bill(12, "Netflix", amount: 16.49)
            try await api.updateSubscription(id: 12, BillsModel.pauseInput(netflix, paused: true))
            try await api.deleteSubscription(id: 12)
            #expect(sent(0) == "PUT https://example.test/api/subscriptions")
            #expect(json(0)["id"] as? Int == 12 && json(0)["status"] as? String == "paused" && json(0)["name"] as? String == "Netflix")
            #expect(sent(1) == "DELETE https://example.test/api/subscriptions?id=12")
        }

        @Test func trackCreatesTheBillThenReloadsBeforeTheSpinnerStops() async {
            let api = client()
            let store = BillsStore()
            var spinning: Bool?
            await store.track(spotify, api: api) { spinning = store.tracking.contains(spotify.id) }
            #expect(sent(0) == "POST https://example.test/api/subscriptions" && json(0)["amount"] as? Double == 11.99)
            #expect(spinning == true && store.tracking.isEmpty && store.trackError == nil)
        }

        @Test func aFailedTrackShowsTheErrorAndDoesNotReload() async {
            let api = client(statuses: [500])
            let store = BillsStore()
            var reloaded = false
            await store.track(spotify, api: api) { reloaded = true }
            #expect(!reloaded && store.trackError != nil && store.tracking.isEmpty)
        }

        @Test func notASubscriptionThenUndo() async {
            let api = client()
            let store = BillsStore()
            await store.dismiss(["Spotify"], api: api)
            #expect(sent(0) == "POST https://example.test/api/subscriptions/dismissals")
            #expect(json(0)["payees"] as? [String] == ["Spotify"])
            // The row stays with Undo until the page reloads.
            #expect(NotSubscription.rows([spotify], dismissed: [], marked: store.marked).map(\.marked) == [true])
            // Undo matches the payee as the server does, trimmed and ignoring case.
            await store.undoDismiss("spotify ", api: api)
            #expect(sent(1) == "DELETE https://example.test/api/subscriptions/dismissals")
            #expect(json(1)["payees"] as? [String] == ["spotify "] && json(1)["ids"] == nil)
            #expect(store.marked.isEmpty && store.dismissError == nil)
        }

        @Test func aFailedMarkLeavesTheRowASuggestion() async {
            let api = client(statuses: [500])
            let store = BillsStore()
            await store.dismiss(["Spotify"], api: api)
            #expect(store.marked.isEmpty && store.dismissError != nil)
        }

        @Test func suggestAgainUndoesBySavedIdOrByName() async {
            let api = client()
            let store = BillsStore()
            store.marked = ["GoodLife Fitness"]
            var reloads = 0
            let saved = NotSubscription.Item(payee: "Amazon", dismissalId: 31)
            let first = await store.restore(saved, api: api) { reloads += 1 }
            #expect(first && json(0)["ids"] as? [Int] == [31] && json(0)["payees"] == nil)
            let new = NotSubscription.Item(payee: "goodlife fitness", dismissalId: nil)
            let second = await store.restore(new, api: api) { reloads += 1 }
            #expect(second && json(1)["payees"] as? [String] == ["goodlife fitness"] && json(1)["ids"] == nil)
            #expect(store.marked.isEmpty && reloads == 2)
            // A failed undo reports it and doesn't reload.
            StubProtocol.statuses = [500]
            let failed = await store.restore(saved, api: api) { reloads += 1 }
            #expect(!failed && reloads == 2 && store.dismissError != nil)
        }
    }
}

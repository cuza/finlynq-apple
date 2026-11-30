import Foundation
import Testing
@testable import Finlynq

/// The fix sheet for a waiting Apple Pay purchase: what Add sends with the user's edits, what stays waiting, and the
/// card mapping it saves. Nested in `APIClientTests` so it shares that suite's serialized run (the stub is global).
extension APIClientTests {
    struct ApplePayFixTests {
        private static func restore() {
            ApplePayCapture.store = .shared
            ApplePayCapture.session = ApplePayCapture.signIn
        }

        private func setUp(statuses: [Int] = []) -> PendingCaptures {
            StubProtocol.statuses = statuses
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = ["POST /api/transactions": Data(#"{"id":901}"#.utf8)]
            StubProtocol.routes["GET /api/accounts"] = Fixtures.data(for: "/api/accounts")
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            let api = APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
            let store = PendingCaptures(url: nil, mappings: [:])
            ApplePayCapture.store = store
            ApplePayCapture.session = {
                let session = Session(api: api)
                await session.refreshLookups()
                return session
            }
            return store
        }

        private var created: [String: Any]? {
            StubProtocol.sent.first { $0.method == "POST" && $0.path == "/api/transactions" }?.body
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }

        private static let waiting = CapturedPurchase(
            merchant: "PAI*NORTH", amount: 0, currency: "USD", card: "Amex ••9001", date: "2026-11-09", capturedAt: .now,
            problem: .amount
        )

        @Test func addSendsTheEditsAndSavesTheCard() async throws {
            defer { Self.restore() }
            let store = setUp()
            store.put(Self.waiting)
            var edited = Self.waiting
            edited.merchant = "Pai Northern"
            edited.amount = 38.26
            edited.accountId = 4103
            edited.categoryId = 8487
            #expect(await ApplePayCapture.fix(edited) == nil, "sent, so the sheet closes")
            let body = try #require(created)
            #expect(body["payee"] as? String == "Pai Northern")
            #expect(body["enteredAmount"] as? Double == -38.26)
            #expect(body["accountId"] as? Int == 4103)
            #expect(body["categoryId"] as? Int == 8487)
            #expect(store.items.isEmpty)
            #expect(store.mappings["Amex ••9001"] == 4103, "the card logs to this account from now on")
        }

        @Test func aZeroAmountStaysWaitingWithTheEdits() async {
            defer { Self.restore() }
            let store = setUp()
            store.put(Self.waiting)
            var edited = Self.waiting
            edited.merchant = "Pai Northern"
            let problem = await ApplePayCapture.fix(edited)
            #expect(problem == .amount)
            #expect(ApplePayCapture.fixMessage(problem ?? .notSent) == "Enter the amount")
            #expect(created == nil)
            #expect(store.items.first?.merchant == "Pai Northern", "the edits are kept")
        }

        @Test func offlineSaysItIsSentLater() async {
            defer { Self.restore() }
            let store = setUp()
            ApplePayCapture.session = { nil }
            store.put(Self.waiting)
            var edited = Self.waiting
            edited.amount = 5
            #expect(await ApplePayCapture.fix(edited) == .notSent)
            #expect(ApplePayCapture.fixMessage(.notSent) == "Couldn't reach Finlynq. The purchase is saved and sent later.")
            #expect(store.items.first?.amount == 5)
        }

        @Test func aPurchaseDeletedMeanwhileIsNotSent() async {
            defer { Self.restore() }
            _ = setUp()
            var edited = Self.waiting
            edited.amount = 5
            #expect(await ApplePayCapture.fix(edited) == nil)
            #expect(StubProtocol.sent.isEmpty)
        }
    }
}

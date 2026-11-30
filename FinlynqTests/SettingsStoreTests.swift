import Foundation
import Testing
@testable import Finlynq

/// What the Settings pages send: currencies and the rate view, payee and tag changes, and the full export. Nested in
/// `APIClientTests` so it shares that suite's serialized run of `StubProtocol`.
extension APIClientTests {
    struct SettingsStoreTests {
        private static let currencyRoutes = [
            "GET /api/settings/active-currencies": #"{"active":["USD","CAD"]}"#,
            "PUT /api/settings/active-currencies": #"{"active":["USD","CAD","JPY"]}"#,
            "GET /api/fx": #"{"displayCurrency":"USD","rates":{"CADUSD":0.72}}"#,
            "GET /api/settings/fx-rate-view": #"{"success":true,"data":{"inverted":false}}"#
        ]

        private func client(statuses: [Int] = [], routes: [String: String] = [:]) -> APIClient {
            StubProtocol.statuses = statuses
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = routes.mapValues { Data($0.utf8) }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private func body(_ sent: StubProtocol.Sent?) -> NSDictionary? {
            sent?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? NSDictionary
        }

        private var writes: [StubProtocol.Sent] { StubProtocol.sent.filter { $0.method != "GET" } }

        private func item(_ key: String, _ name: String? = nil, count: Int = 1, suggested: Int? = nil) -> NameUsage {
            NameUsage(key: key, name: name ?? key, count: count, lastDate: "2026-11-07", variants: nil, suggestionId: suggested)
        }

        // MARK: Currencies

        @Test func currenciesLoadWithRatesAndTheRateView() async {
            let api = client(routes: Self.currencyRoutes)
            let store = CurrencyStore()
            await store.load(api, display: "USD")
            #expect(store.codes == ["USD", "CAD"])
            #expect(store.rates["CAD"] == 0.72)
            #expect(store.inverted == false)
            #expect(!store.failed)
            #expect(!store.addable.contains("CAD"))
            #expect(store.addable.contains("JPY"))
            #expect(!store.canRemove("USD", display: "USD"), "the display currency stays")
            #expect(store.canRemove("CAD", display: "USD"))
            #expect(!store.canRemove(nil, display: "USD"))
        }

        @Test func aFailedLoadShowsTheRetry() async {
            let api = client(statuses: [500, 500, 500])
            let store = CurrencyStore()
            await store.load(api, display: "USD")
            #expect(store.codes == nil)
            #expect(store.failed)
            #expect(store.inverted == nil, "the picker stays off")
        }

        @Test func addingAndRemovingSaveTheWholeList() async {
            let api = client(routes: Self.currencyRoutes)
            let store = CurrencyStore()
            await store.load(api, display: "USD")
            StubProtocol.sent = []
            #expect(await store.add("JPY", api: api, display: "USD", isDemo: false))
            #expect(writes.first?.method == "PUT")
            #expect(writes.first?.url == "https://example.test/api/settings/active-currencies")
            #expect(body(writes.first) == ["active": ["USD", "CAD", "JPY"]])
            #expect(store.codes == ["USD", "CAD", "JPY"], "the list the server saved")
            #expect(StubProtocol.sent.last?.url == "https://example.test/api/fx?target=USD", "rates reload for the new one")

            StubProtocol.sent = []
            #expect(await store.remove("CAD", api: api, display: "USD", isDemo: false))
            #expect(body(writes.first) == ["active": ["USD", "JPY"]])
        }

        @Test func theDemoSendsNoCurrencyWrites() async {
            let api = client(routes: Self.currencyRoutes)
            let store = CurrencyStore()
            await store.load(api, display: "USD")
            StubProtocol.sent = []
            #expect(await store.add("JPY", api: api, display: "USD", isDemo: true) == false)
            #expect(await store.remove("CAD", api: api, display: "USD", isDemo: true) == false)
            await store.setInverted(true, api: api, isDemo: true)
            #expect(StubProtocol.sent.isEmpty)
            #expect(store.inverted == false)
        }

        @Test func invertingSavesAndAFailurePutsItBack() async {
            let api = client(routes: Self.currencyRoutes)
            let store = CurrencyStore()
            await store.load(api, display: "USD")
            StubProtocol.sent = []
            await store.setInverted(true, api: api, isDemo: false)
            #expect(writes.first?.url == "https://example.test/api/settings/fx-rate-view")
            #expect(body(writes.first) == ["inverted": true])
            #expect(store.inverted == true)
            #expect(store.error == nil)

            StubProtocol.statuses = [500]
            await store.setInverted(false, api: api, isDemo: false)
            #expect(store.inverted == true, "back to what the server has")
            #expect(store.error?.hasPrefix("Couldn't change how rates show.") == true)
        }

        @Test func aFailedCurrencySaveKeepsTheList() async {
            let api = client(routes: Self.currencyRoutes)
            let store = CurrencyStore()
            await store.load(api, display: "USD")
            StubProtocol.statuses = [500]
            #expect(await store.add("JPY", api: api, display: "USD", isDemo: false) == false)
            #expect(store.codes == ["USD", "CAD"])
            #expect(store.error?.hasPrefix("Couldn't save your currencies.") == true)
        }

        // MARK: Payees and tags

        @Test func aPayeeMergePostsToPayeesAndReportsTheServerCounts() async throws {
            let api = client(routes: ["POST /api/payees/manage": #"{"data":{"updated":12,"rulesAdded":1}}"#])
            let group = [item("k1", "Loblaws", count: 9), item("k2", "LOBLAWS #1032", count: 3)]
            let message = try await NameCleanup.merge(group, into: " Loblaws ", kind: .payees, addImportRules: true, api: api)
            #expect(StubProtocol.sent.first?.method == "POST")
            #expect(StubProtocol.sent.first?.url == "https://example.test/api/payees/manage")
            #expect(body(StubProtocol.sent.first) == [
                "action": "merge", "sources": ["k1", "k2"], "target": "Loblaws", "addImportRules": true
            ])
            #expect(message == "Updated 12 transactions to \"Loblaws\". Added 1 rule for future imports.")
        }

        @Test func aTagRenamePostsToTagsAndFallsBackToTheExpectedCount() async throws {
            let api = client(routes: ["POST /api/transactions/tags/manage": "{}"])
            let message = try await NameCleanup.merge([item("work", count: 4)], into: "Work", kind: .tags, addImportRules: true, api: api)
            #expect(StubProtocol.sent.first?.url == "https://example.test/api/transactions/tags/manage")
            #expect(body(StubProtocol.sent.first) == ["sources": ["work"], "target": "Work"], "tags take no import rules")
            #expect(message == "Updated 4 transactions to \"Work\".")
        }

        @Test func removingTagsSendsANullTarget() async throws {
            let api = client(routes: ["POST /api/transactions/tags/manage": #"{"data":{"updated":5}}"#])
            let message = try await NameConfirm(.removeTags, [item("old-trip", count: 2), item("trip", count: 2)]).perform(api)
            let sent = try #require(StubProtocol.sent.first)
            #expect(sent.url == "https://example.test/api/transactions/tags/manage")
            #expect(body(sent)?["target"] is NSNull)
            #expect(body(sent)?["sources"] as? [String] == ["old-trip", "trip"])
            #expect(message == "Removed 2 tags from 5 transactions.")
        }

        @Test func moveToNoteAndStopSuggestingSendTheirOwnRequests() async throws {
            let api = client()
            let moved = try await NameConfirm(.toNote, [item("k1", "Ref 2231", count: 3)]).perform(api)
            #expect(body(StubProtocol.sent.first) == ["action": "to_note", "sources": ["k1"]])
            #expect(moved == "Moved the payee into the note on 3 transactions.")

            StubProtocol.sent = []
            let stopped = try await NameConfirm(.stopSuggesting, [item("a", suggested: 4), item("b"), item("c", suggested: 6)]).perform(api)
            #expect(StubProtocol.sent.map(\.method) == ["DELETE", "DELETE"], "only payees with a suggestion")
            #expect(StubProtocol.sent.map(\.path) == ["/api/payees", "/api/payees"])
            #expect(StubProtocol.sent.map { body($0) } == [["id": 4], ["id": 6]])
            #expect(stopped == "3 payees are no longer suggested.")
        }

        // MARK: Export and bank feed

        @Test func theFullExportPagesUntilItHasEveryRow() async throws {
            let page = try #require(Fixtures.data(for: "/api/transactions", set: nil))
            let fixture = try JSONDecoder().decode(TransactionPage.self, from: page)
            StubProtocol.routes = [:]
            let api = client()
            StubProtocol.routes["GET /api/transactions"] = page
            let csv = try await TransactionsExport(api: api).csv()
            let pages = (fixture.total + fixture.data.count - 1) / fixture.data.count
            #expect(StubProtocol.sent.count == pages)
            #expect(StubProtocol.sent.last?.url.contains("offset=\((pages - 1) * fixture.data.count)") == true)
            #expect(csv.split(separator: "\n").count == pages * fixture.data.count + 1)
            #expect(csv.hasPrefix("Date,Payee,Category,Account,Amount,Currency\n"))
        }

        @Test func bankFeedTextNamesTheState() throws {
            func status(_ json: String) throws -> BankFeedStatus { try JSONDecoder().decode(BankFeedStatus.self, from: Data(json.utf8)) }
            #expect(SettingsData().bankFeedText == nil)
            #expect(SettingsData(bankFeed: try status(#"{"connected":false}"#)).bankFeedText == "Not connected")
            #expect(SettingsData(bankFeed: try status(#"{"connected":true}"#)).bankFeedText == "SimpleFIN")
            let synced = SettingsData(bankFeed: try status(#"{"connected":true,"lastSyncAt":"2026-11-08T10:00:00Z"}"#)).bankFeedText
            #expect(synced?.hasPrefix("SimpleFIN · Synced ") == true)
        }
    }
}

import Foundation
import Testing
@testable import Finlynq

private nonisolated struct Envelope<T: Decodable>: Decodable { let data: T }
private nonisolated struct Items<T: Decodable>: Decodable { let items: [T] }
private nonisolated struct Recurring: Decodable { let recurring: [RecurringSuggestion] }
private nonisolated struct EmailConfig: Decodable { let email: String? }
private nonisolated struct Dismissals: Decodable { let dismissals: [SubscriptionDismissal] }
private nonisolated struct Pending: Decodable { let pending: [PendingCharge] }
private nonisolated struct Payees: Decodable { let payees: [PayeeOption] }
private nonisolated struct Tags: Decodable { let tags: [TagOption] }
private nonisolated struct LogoVersions: Decodable { let versions: [String: Int] }
private nonisolated struct ScenarioReply: Decodable { let scenario: ForecastScenarioDetail }
private nonisolated struct SnapshotReply: Decodable { let snapshot: ForecastSnapshotDetail }
private nonisolated struct Revisions: Decodable { let revisions: [ForecastRevision] }
private nonisolated struct BirthYear: Decodable { let birthYear: Int? }

struct FixtureTests {

    private static let expected: Set<String> = [
        "session.json", "dashboard.json", "accounts.json", "categories.json", "transactions.json",
        "budgets-month.json", "portfolio-overview.json", "net-worth-history.json",
        "spotlight.json", "subscriptions.json", "recurring.json", "goals.json", "loans.json", "loans-amortization.json",
        "rules.json", "user-me.json", "settings-display-currency.json", "import-email-config.json",
        "transactions-splits.json", "portfolio-dividends.json", "portfolio-realized-gains.json", "reports.json",
        "import-staged.json", "fx.json", "portfolio-performance.json", "portfolio-performance-holdings.json",
        "reconcile-summary.json", "reconcile-suggestions.json", "reconcile-balance-summary.json", "import-preview.json",
        "reports-trends.json", "settings-active-currencies.json", "settings-bank-feeds-simplefin-status.json",
        "settings-fx-rate-view.json", "subscriptions-dismissals.json", "settings-bank-feeds-simplefin-pending.json",
        "payees.json", "transactions-tags.json",
        "payees-manage.json", "transactions-tags-manage.json", "budgets-rules.json", "accounts-logos.json",
        "forecast-run.json", "forecast-scenarios.json", "forecast-scenarios-1.json", "forecast-scenarios-2.json",
        "forecast-scenarios-1-revisions.json", "forecast-scenarios-2-revisions.json", "forecast-snapshots.json",
        "forecast-snapshots-1.json", "settings-birth-year.json"
    ]

    /// Fixtures whose names carry an id the demo picked: a staged batch and a holding.
    private static let stagedDetail = /import-staged-[0-9a-f-]{36}\.json/
    private static let holdingLots = /portfolio-holdings-\d+-lots\.json/

    // swiftlint:disable cyclomatic_complexity function_body_length
    /// Decodes a fixture with the model the app uses for that route.
    private static func decode(_ file: String, _ data: Data) throws {
        let decoder = JSONDecoder()
        switch file {
        case "session.json": _ = try decoder.decode(SessionInfo.self, from: data)
        case "dashboard.json": _ = try decoder.decode(Dashboard.self, from: data)
        case "accounts.json": _ = try decoder.decode([Account].self, from: data)
        case "categories.json": _ = try decoder.decode([Finlynq.Category].self, from: data)
        case "transactions.json": _ = try decoder.decode(TransactionPage.self, from: data)
        case "budgets-month.json": _ = try decoder.decode(Envelope<BudgetMonth>.self, from: data)
        case "budgets-rules.json": _ = try decoder.decode(Envelope<BudgetRulesView>.self, from: data)
        case "portfolio-overview.json": _ = try decoder.decode(PortfolioOverview.self, from: data)
        case "net-worth-history.json": _ = try decoder.decode(NetWorthHistory.self, from: data)
        case "spotlight.json": _ = try decoder.decode(Items<SpotlightItem>.self, from: data)
        case "subscriptions.json": _ = try decoder.decode([Subscription].self, from: data)
        case "recurring.json": _ = try decoder.decode(Recurring.self, from: data)
        case "goals.json": _ = try decoder.decode([Goal].self, from: data)
        case "loans.json": _ = try decoder.decode([Loan].self, from: data)
        case "loans-amortization.json": _ = try decoder.decode(Amortization.self, from: data)
        case "fx.json": _ = try decoder.decode(FxRates.self, from: data)
        case "rules.json": _ = try decoder.decode([Rule].self, from: data)
        case "user-me.json": _ = try decoder.decode(UserMe.self, from: data)
        case "settings-display-currency.json": _ = try decoder.decode(DisplayCurrencySetting.self, from: data)
        case "import-email-config.json": _ = try decoder.decode(EmailConfig.self, from: data)
        case "transactions-splits.json": _ = try decoder.decode([Split].self, from: data)
        case "portfolio-dividends.json": _ = try decoder.decode(Envelope<DividendIncome>.self, from: data)
        case "portfolio-realized-gains.json": _ = try decoder.decode(Envelope<RealizedGains>.self, from: data)
        case "reports.json": _ = try decoder.decode(IncomeStatement.self, from: data)
        case "reports-trends.json": _ = try decoder.decode(Trends.self, from: data)
        case "import-staged.json": _ = try decoder.decode([StagedImport].self, from: data)
        case "import-preview.json": _ = try decoder.decode(ImportPreview.self, from: data)
        case "reconcile-summary.json": _ = try decoder.decode(ReconcileSummary.self, from: data)
        case "reconcile-suggestions.json": _ = try decoder.decode(Envelope<ReconcileSnapshot>.self, from: data)
        case "portfolio-performance.json": _ = try decoder.decode(Envelope<PortfolioPerformance>.self, from: data)
        case "portfolio-performance-holdings.json": _ = try decoder.decode(Envelope<HoldingPerformance>.self, from: data)
        case "reconcile-balance-summary.json": _ = try decoder.decode(Envelope<BalanceSummary>.self, from: data)
        case "settings-active-currencies.json": _ = try decoder.decode(ActiveCurrencies.self, from: data)
        case "settings-bank-feeds-simplefin-status.json": _ = try decoder.decode(BankFeedStatus.self, from: data)
        case "settings-fx-rate-view.json": _ = try decoder.decode(Envelope<FxRateView>.self, from: data)
        case "subscriptions-dismissals.json": _ = try decoder.decode(Envelope<Dismissals>.self, from: data)
        case "settings-bank-feeds-simplefin-pending.json": _ = try decoder.decode(Envelope<Pending>.self, from: data)
        case "payees-manage.json", "transactions-tags-manage.json": _ = try decoder.decode(Envelope<NameList>.self, from: data)
        case "payees.json": _ = try decoder.decode(Envelope<Payees>.self, from: data)
        case "transactions-tags.json": _ = try decoder.decode(Envelope<Tags>.self, from: data)
        case "accounts-logos.json": _ = try decoder.decode(Envelope<LogoVersions>.self, from: data)
        case "forecast-run.json": _ = try decoder.decode(Envelope<ForecastRun>.self, from: data)
        case "forecast-scenarios.json": _ = try decoder.decode(Envelope<ForecastScenarioList>.self, from: data)
        case "forecast-scenarios-1.json", "forecast-scenarios-2.json": _ = try decoder.decode(Envelope<ScenarioReply>.self, from: data)
        case "forecast-scenarios-1-revisions.json", "forecast-scenarios-2-revisions.json":
            _ = try decoder.decode(Envelope<Revisions>.self, from: data)
        case "forecast-snapshots.json": _ = try decoder.decode(Envelope<ForecastSnapshotList>.self, from: data)
        case "forecast-snapshots-1.json": _ = try decoder.decode(Envelope<SnapshotReply>.self, from: data)
        case "settings-birth-year.json": _ = try decoder.decode(Envelope<BirthYear>.self, from: data)
        case _ where file.wholeMatch(of: stagedDetail) != nil: _ = try decoder.decode(StagedDetail.self, from: data)
        case _ where file.wholeMatch(of: holdingLots) != nil: _ = try decoder.decode(HoldingLots.self, from: data)
        default: Issue.record("no model for \(file)")
        }
    }

    // swiftlint:enable cyclomatic_complexity function_body_length

    @Test func decodesEveryFixture() throws {
        let dir = try #require(Bundle.main.url(forResource: "Fixtures", withExtension: nil))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }
        let named = files.filter { $0.wholeMatch(of: Self.stagedDetail) != nil || $0.wholeMatch(of: Self.holdingLots) != nil }
        #expect(named.count == 2, "one staged batch and one holding fixture")
        #expect(Set(files).subtracting(named) == Self.expected)
        for file in files {
            let data = try Data(contentsOf: dir.appending(path: file))
            #expect(throws: Never.self, Comment(rawValue: file)) { try Self.decode(file, data) }
        }
    }

    /// Overlays replace a saved fixture of the same name, so each one decodes with that fixture's model.
    @Test func decodesEveryOverlay() throws {
        let dir = try #require(Bundle.main.url(forResource: "Fixtures", withExtension: nil)).appending(path: "overlays")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }
        #expect(Set(files) == [
            "budgets-month.json", "subscriptions.json", "import-email-config.json", "reports-trends.json",
            "reconcile-summary.json", "reconcile-suggestions.json", "reconcile-balance-summary.json", "goals.json",
            // The aliases the account boards draw.
            "accounts.json", "dashboard.json",
            // The spotlight items the HomeAttention boards draw.
            "spotlight.json"
        ])
        #expect(Set(files).isSubset(of: Self.expected), "an overlay replaces a saved fixture")
        for file in files {
            let data = try Data(contentsOf: dir.appending(path: file))
            #expect(throws: Never.self, Comment(rawValue: file)) { try Self.decode(file, data) }
        }
    }

    /// The generated sets replace saved fixtures of the same name, so each file decodes with that fixture's model.
    @Test(arguments: ["heavy", "empty"]) func decodesEveryGeneratedFixture(set: String) throws {
        let dir = try #require(Bundle.main.url(forResource: "Fixtures", withExtension: nil)).appending(path: set)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }
        #expect(files.count > 15)
        #expect(Set(files).isSubset(of: Self.expected), "a generated file replaces a saved fixture")
        for file in files {
            let data = try Data(contentsOf: dir.appending(path: file))
            #expect(throws: Never.self, Comment(rawValue: "\(set)/\(file)")) { try Self.decode(file, data) }
        }
    }

    /// The heavy set is the size of a real account: what the layout and paging tests lean on.
    @Test func heavySetIsLarge() throws {
        let decoder = JSONDecoder()
        let accounts = try decoder.decode([Account].self, from: #require(Fixtures.data(for: "/api/accounts", set: "heavy")))
        let page = try decoder.decode(TransactionPage.self, from: #require(Fixtures.data(for: "/api/transactions", set: "heavy")))
        let bills = try decoder.decode([Subscription].self, from: #require(Fixtures.data(for: "/api/subscriptions", set: "heavy")))
        #expect(accounts.count == 22 && accounts.filter(\.archived).count == 3)
        #expect(Set(accounts.map(\.currency)) == ["USD", "CAD", "EUR", "INR"])
        #expect(accounts.contains { $0.name == nil } && accounts.contains { ($0.name ?? "").count >= 55 })
        #expect(accounts.filter { $0.note?.hasPrefix("v1:") == true }.count >= 8)
        #expect(page.total == 2400 && page.data.count == 2400)
        #expect(bills.count == 35 && bills.filter { $0.status == "paused" }.count == 3)
        #expect(bills.contains { $0.nextDate == APIDate.string(Fixtures.today) })
    }

    /// A generated set wins over the overlays and the saved files, and falls back to them for files it leaves out.
    @Test func setsLayerOverTheBase() throws {
        func count(_ path: String, _ set: String) throws -> Int {
            try JSONDecoder().decode([Account].self, from: #require(Fixtures.data(for: path, set: set))).count
        }
        #expect(try count("/api/accounts", "1") == 5)
        #expect(try count("/api/accounts", "heavy") == 22)
        #expect(try count("/api/accounts", "empty") == 0)
        // Heavy has no session of its own, so it signs in as the base set does.
        #expect(Fixtures.data(for: "/api/auth/session", set: "heavy") == Fixtures.data(for: "/api/auth/session", set: "1"))
    }

    @Test func overlayWinsOverTheSavedFixture() throws {
        let data = try #require(Fixtures.data(for: "/api/subscriptions"))
        let subscriptions = try JSONDecoder().decode([Subscription].self, from: data)
        #expect(subscriptions.map(\.displayName).contains("Netflix"))
    }

    @Test func mapsPathsToFixtureFiles() throws {
        #expect(Fixtures.data(for: "/api/dashboard") != nil)
        #expect(Fixtures.data(for: "/api/budgets/month") != nil)
        #expect(Fixtures.data(for: "/api/auth/session") != nil)
        #expect(Fixtures.data(for: "/api/portfolio/holdings/3543/lots") != nil)
        #expect(Fixtures.data(for: "/api/reports") != nil)
        #expect(Fixtures.data(for: "/api/missing") == nil)
        #expect(try Fixtures.respond(method: "POST", path: "/api/transactions") == Data("{}".utf8))
        #expect(throws: APIError.self) { try Fixtures.respond(method: "GET", path: "/api/missing") }
        #expect(throws: APIError.self) { try Fixtures.respond(method: "DELETE", path: "/api/categories") }
    }

    @Test func budgetFixtureCarriesMoneyIn() throws {
        let data = try #require(Fixtures.data(for: "/api/budgets/month"))
        let lines = try JSONDecoder().decode(Envelope<BudgetMonth>.self, from: data).data.spending.flatMap(\.lines)
        let dining = try #require(lines.first { $0.name == "Dining" })
        #expect(dining.carriedIn == 1200 && dining.remaining == dining.available - dining.actual && dining.remaining == 1915)
        // Entertainment has no budget this month, only money carried in.
        let entertainment = try #require(lines.first { $0.name == "Entertainment" })
        #expect(entertainment.budgeted == nil && entertainment.isBudgeted && entertainment.remaining == 400)
    }
}

import Foundation
import Observation

/// Canned API responses for UI tests and offline runs. Set `FINLYNQ_FIXTURES` in the environment and `APIClient.send`
/// answers from the `Fixtures` folder in the app bundle instead of the network:
/// - `1`: the base set, the top-level files, with `Fixtures/overlays` on top.
/// - `heavy`: `Fixtures/heavy` on top of those, a large account (22 accounts, 2,400 transactions, 35 bills).
/// - `empty`: `Fixtures/empty` on top of those, a signed-in user with nothing recorded yet.
///
/// A path maps to a file name without the query: `/api/dashboard` is `dashboard.json`,
/// `/api/budgets/month` is `budgets-month.json`, `/api/auth/session` is `session.json`.
/// The top-level files are responses saved from the public demo account. A file of the same name in
/// `Fixtures/overlays` is hand-made data that replaces the saved one, for screens the demo leaves empty;
/// saving the demo responses again never writes there. The heavy and empty sets are generated.
nonisolated enum Fixtures {
    static let sets = ["1", "heavy", "empty"]

    /// The fixture set `FINLYNQ_FIXTURES` names, or nil outside fixture mode.
    static var launchSet: String? { ProcessInfo.processInfo.environment["FINLYNQ_FIXTURES"].flatMap { sets.contains($0) ? $0 : nil } }
    static var isEnabled: Bool { launchSet != nil }

    /// "Today" for date logic such as the bills week: `FINLYNQ_TODAY` (YYYY-MM-DD) in fixture mode and in unit tests,
    /// 2026-11-09 when it is unset, so screenshots and tests on fixture data don't change with the calendar. The wall
    /// clock otherwise.
    static var today: Date {
        let env = ProcessInfo.processInfo.environment
        guard isEnabled || env["XCTestConfigurationFilePath"] != nil else { return Date() }
        return APIDate.parse(env["FINLYNQ_TODAY"] ?? "2026-11-09") ?? Date()
    }

    /// The file for `path` in `set`: the set's own folder first, then the overlays, then the saved base files.
    static func data(for path: String, set: String? = Fixtures.launchSet) -> Data? {
        var name = path.hasPrefix("/api/") ? String(path.dropFirst(5)) : path
        if name.hasPrefix("auth/") { name.removeFirst(5) }
        name = name.replacingOccurrences(of: "/", with: "-")
        let folders = (set == "heavy" || set == "empty" ? ["Fixtures/\(set ?? "")"] : []) + ["Fixtures/overlays", "Fixtures"]
        let url = folders.lazy.compactMap { Bundle.main.url(forResource: name, withExtension: "json", subdirectory: $0) }.first
            // Account logos are images: `/api/accounts/4100/logo` is `overlays/accounts-4100-logo.png`.
            ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Fixtures/overlays")
        return url.flatMap { try? Data(contentsOf: $0) }
    }

    /// GET returns the fixture or a 404, with transactions and splits filtered by the query as the server does.
    /// Writes succeed with an empty object so save flows can run, except deleting a category: the fixture transactions
    /// use every category, so the server refuses it as it would.
    /// `state` holds what earlier writes changed: the New list and the rules read it.
    static func respond(
        method: String, path: String, query: [String: String] = [:], set: String? = Fixtures.launchSet, state: FixtureState = .init()
    ) throws -> Data {
        if method == "DELETE", path == "/api/categories" { throw APIError.server(status: 409, message: categoryInUse) }
        if method == "POST", path == "/api/rules/catch-all" { return Data(catchAllReply.utf8) }
        if method != "GET" { return Data("{}".utf8) }
        if path == "/api/transactions/review" { return try reviewSummary(set: set, state: state) }
        guard let data = data(for: path, set: set) else { throw APIError.server(status: 404, message: "No fixture for \(path)") }
        switch path {
        case "/api/transactions": return try transactions(data, query: query, state: state, set: set)
        case "/api/transactions/splits": return try splits(data, query: query)
        case "/api/reconcile/balance-summary": return try balanceSummary(data, query: query)
        case "/api/rules" where state.catchAll: return try rulesWithCatchAll(data)
        default: return data
        }
    }

    /// `GET /api/reconcile/balance-summary?accountId=`: the file's check for its own account, and no statement for
    /// any other, as the server answers an account without one.
    static func balanceSummary(_ data: Data, query: [String: String]) throws -> Data {
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let summary = envelope["data"] as? [String: Any], let id = query["accountId"],
              (summary["accountId"] as? NSNumber)?.stringValue != id else { return data }
        let none: [String: Any] = ["accountId": Int(id) ?? 0, "currency": NSNull(), "latestAnchor": NSNull(), "bankSideLatest": NSNull(),
                                   "systemSideLatest": NSNull(), "delta": NSNull(), "status": "no_anchor"]
        return try JSONSerialization.data(withJSONObject: ["success": true, "data": none])
    }

    static let categoryInUse = "This category is still used by 23 transactions and 1 budget, so it cannot be deleted. "
        + "Move those records to a different category first."

    // MARK: Query filters

    private static func text(_ row: [String: Any], _ key: String) -> String { row[key] as? String ?? "" }
    private static func number(_ row: [String: Any], _ key: String) -> String { (row[key] as? NSNumber)?.stringValue ?? "" }

    /// `GET /api/transactions` over the set's rows: the id, account, category, holding, date range, search, tag and
    /// `review=new` filters, then `offset` and `limit` (default 100), and `dayTotals=1`. Without a filter the file's
    /// `total` stands, since the base file is one page of a longer list.
    static func transactions(
        _ data: Data, query: [String: String], state: FixtureState = .init(), set: String? = Fixtures.launchSet
    ) throws -> Data {
        guard let page = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var rows = page["data"] as? [[String: Any]] else { return data }
        for (key, value) in query {
            switch key {
            case "id", "accountId", "categoryId", "portfolioHoldingId": rows = rows.filter { number($0, key) == value }
            case "startDate": rows = rows.filter { text($0, "date") >= value }
            case "endDate": rows = rows.filter { text($0, "date") <= value }
            case "search":
                rows = rows.filter { row in ["payee", "note", "tags"].contains { text(row, $0).localizedCaseInsensitiveContains(value) } }
            case "tag":
                rows = rows.filter { text($0, "tags").split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == value } }
            case "review" where value == "new": rows = newRows(rows, state: state)
            default: break
            }
        }
        let filtered = query.keys.contains { !["limit", "offset", "dayTotals", "sort", "sortDir"].contains($0) }
        // The server sends `total` as a string when no text filter is active (a Postgres count).
        let saved = (page["total"] as? NSNumber)?.intValue ?? Int(page["total"] as? String ?? "") ?? 0
        let total = filtered ? rows.count : max(rows.count, saved)
        let offset = min(max(Int(query["offset"] ?? "") ?? 0, 0), rows.count)
        let limit = max(Int(query["limit"] ?? "") ?? 100, 0)
        let slice = Array(rows[offset..<min(offset + limit, rows.count)])
        var reply: [String: Any] = ["data": slice, "total": total]
        if query["dayTotals"] == "1" { reply["dayTotals"] = dayTotals(rows, dates: Set(slice.map { text($0, "date") }), set: set) }
        return try JSONSerialization.data(withJSONObject: reply)
    }

    // MARK: New list, day totals and the catch-all rule

    /// Where the fixture user last marked everything reviewed, before the base set's newest arrivals.
    static let reviewedThrough = "2026-11-01T00:00:00.000Z"

    /// Rows still new, newest arrival first: they came from an import, a bank feed or a rule after the reviewed-through
    /// time, and weren't marked reviewed one by one.
    static func newRows(_ rows: [[String: Any]], state: FixtureState) -> [[String: Any]] {
        let since = state.reviewedThrough ?? reviewedThrough
        return rows.filter { row in
            ["import", "connector", "auto_rule"].contains(text(row, "source")) && text(row, "createdAt") > since
                && !state.reviewed.contains((row["id"] as? NSNumber)?.intValue ?? 0)
        }
        .sorted { text($0, "createdAt") > text($1, "createdAt") }
    }

    /// `GET /api/transactions/review`: how many rows are new, in the server's envelope.
    static func reviewSummary(set: String?, state: FixtureState) throws -> Data {
        let rows = data(for: "/api/transactions", set: set)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["data"] as? [[String: Any]] ?? []
        let summary: [String: Any] = [
            "count": newRows(rows, state: state).count, "reviewedThrough": state.reviewedThrough ?? reviewedThrough
        ]
        return try JSONSerialization.data(withJSONObject: ["success": true, "data": summary])
    }

    /// Income, spending and count for each of `dates`, over every row the filters kept, in the display currency at
    /// today's rates.
    static func dayTotals(_ rows: [[String: Any]], dates: Set<String>, set: String?) -> [String: Any] {
        func json(_ path: String) -> [String: Any] {
            data(for: path, set: set).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        let display = json("/api/settings/display-currency")["displayCurrency"] as? String ?? "USD"
        let rates = json("/api/fx")["rates"] as? [String: Double] ?? [:]
        var days: [String: DayTotals.Day] = [:]
        for row in rows where dates.contains(text(row, "date")) {
            let date = text(row, "date"), type = text(row, "categoryType"), currency = text(row, "currency")
            let value = ((row["amount"] as? NSNumber)?.doubleValue ?? 0) * (currency == display ? 1 : rates[currency + display] ?? 1)
            let day = days[date] ?? DayTotals.Day(date: date, income: 0, spending: 0, count: 0)
            days[date] = DayTotals.Day(
                date: date, income: day.income + (type == "I" ? value : 0), spending: day.spending - (type == "E" ? value : 0),
                count: day.count + 1
            )
        }
        let list = days.values.sorted { $0.date < $1.date }.map { day -> [String: Any] in
            ["date": day.date, "income": day.income, "spending": day.spending, "count": day.count]
        }
        return ["displayCurrency": display, "days": list]
    }

    /// The rule `POST /api/rules/catch-all` makes, filing under a new Uncategorized category.
    static let catchAllReply = #"{"success":true,"data":"#
        + #"{"ruleId":9001,"categoryId":9002,"created":true,"categoryCreated":true,"isActive":true}}"#

    /// The rules file with the catch-all rule last, once the app has added it.
    static func rulesWithCatchAll(_ data: Data) throws -> Data {
        let rules = try JSONSerialization.jsonObject(with: data) as? [Any] ?? []
        let rule: [String: Any] = [
            "id": 9001, "name": "Anything no other rule matches", "isActive": true, "priority": -1000,
            "conditions": ["all": [["field": "amount", "op": "between", "min": -1e12, "max": 1e12]]],
            "actions": [["kind": "set_category", "categoryId": 9002]]
        ]
        return try JSONSerialization.data(withJSONObject: rules + [rule])
    }

    /// `GET /api/transactions/splits?transactionId=`: the parts of that one transaction.
    static func splits(_ data: Data, query: [String: String]) throws -> Data {
        guard let id = query["transactionId"],
              let parts = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return data }
        return try JSONSerialization.data(withJSONObject: parts.filter { number($0, "transactionId") == id })
    }
}

/// A write that fixture mode answered: what a save sent.
nonisolated struct FixtureWrite: Equatable {
    let method: String
    let path: String
    let query: [String: String]
    let body: String

    /// `POST /api/goals {"name":"Trip"}`, with the query sorted after the path.
    var line: String {
        let items = query.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
        return [method, items.isEmpty ? path : "\(path)?\(items)", body].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Answers an `APIClient` from one fixture set and keeps the writes it was sent, in order. In DEBUG each write is also
/// logged to stderr as `FINLYNQ_WRITE <method> <path> <body>`, and the app shows the last one in a hidden text
/// element (`fixtureLastWrite`) so UI tests can check what a save sent.
@Observable
final class FixtureServer {
    let set: String
    private(set) var writes: [FixtureWrite] = []
    /// What the writes changed, for the reads that show it.
    private(set) var state = FixtureState()

    init(set: String) { self.set = set }

    func respond(method: String, path: String, query: [String: String?], body: Data?) throws -> Data {
        let query = query.compactMapValues { $0 }
        if method == "POST" { state.apply(path: path, body: body) }
        #if DEBUG
        if method != "GET" {
            let text = body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let write = FixtureWrite(method: method, path: path, query: query, body: text)
            writes.append(write)
            FileHandle.standardError.write(Data("FINLYNQ_WRITE \(write.line)\n".utf8))
        }
        #endif
        // Forecast saves answer with the saved record rather than `{}`.
        if method != "GET", let reply = try Fixtures.forecastWrite(method: method, path: path, body: body, set: set) { return reply }
        return try Fixtures.respond(method: method, path: path, query: query, set: set, state: state)
    }
}

/// Fixture data that writes change: rows marked reviewed, the reviewed-through time and the catch-all rule.
nonisolated struct FixtureState {
    var reviewed: Set<Int> = []
    var reviewedThrough: String?
    var catchAll = false

    /// Records a `POST /api/transactions/review` (`{ ids }` or `{ all, upTo }`) or `POST /api/rules/catch-all`.
    mutating func apply(path: String, body: Data?) {
        if path == "/api/rules/catch-all" { catchAll = true }
        guard path == "/api/transactions/review",
              let json = body.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) else { return }
        if let ids = json["ids"] as? [Int] { reviewed.formUnion(ids) }
        // Without `upTo`, everything up to now: later than any fixture row.
        if json["all"] as? Bool == true { reviewedThrough = json["upTo"] as? String ?? "9999-12-31T00:00:00.000Z" }
    }
}

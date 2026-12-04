import Foundation

// The New list's review routes and the catch-all rule. Both reply inside `{ success, data }`.

extension APIClient {
    /// `GET /api/transactions/review`: how many transactions are still new.
    func newTransactionCount() async throws -> Int {
        struct Summary: Decodable { let count: Int }
        let summary: Summary = try await getEnveloped("/api/transactions/review")
        return summary.count
    }

    /// Marks these rows reviewed, so they leave the New list.
    func markReviewed(ids: [Int]) async throws {
        try await send("POST", "/api/transactions/review", body: ["ids": ids])
    }

    /// Marks everything that arrived up to `upTo` (the newest `createdAt` shown) reviewed. Rows that arrive later stay
    /// new. Without `upTo`, everything up to now.
    func markAllReviewed(upTo: String?) async throws {
        struct Body: Encodable { let all = true; let upTo: String? }
        try await send("POST", "/api/transactions/review", body: Body(upTo: upTo))
    }

    /// `POST /api/rules/catch-all`: adds a rule, run after every other, that files any transaction no other rule
    /// matches under a category named Uncategorized. True when the server had to make that category.
    @discardableResult
    func addCatchAllRule() async throws -> Bool {
        let data = try await send("POST", "/api/rules/catch-all", body: [String: String]())
        let reply: CatchAllReply? = try? decode(data)
        return reply?.data?.categoryCreated ?? false
    }
}

/// `POST /api/rules/catch-all`'s reply, of which the app reads whether the category was made.
private struct CatchAllReply: Decodable {
    struct Result: Decodable { let categoryCreated: Bool? }
    let data: Result?
}

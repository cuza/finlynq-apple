import Foundation

// The lists behind the Payee and Tags fields' suggestions. Both routes wrap their reply in `{ success, data }` and
// answer an empty list with `locked: true` when the session has no encryption key.

/// A payee the server remembers: how often it was used and the category last used with it.
nonisolated struct PayeeOption: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let count: Int
    let categoryId: Int?
}

/// A tag on the user's transactions and how many transactions carry it.
nonisolated struct TagOption: Decodable, Hashable {
    let tag: String
    let count: Int
}

extension APIClient {
    /// `GET /api/payees`.
    func payees() async throws -> [PayeeOption] {
        struct Reply: Decodable { let payees: [PayeeOption] }
        let reply: Reply = try await getEnveloped("/api/payees")
        return reply.payees
    }

    /// `DELETE /api/payees { id }` takes the payee out of the suggestions. Its transactions keep their payee.
    func forgetPayee(id: Int) async throws {
        try await send("DELETE", "/api/payees", body: ["id": id])
    }

    /// `GET /api/transactions/tags`.
    func transactionTags() async throws -> [TagOption] {
        struct Reply: Decodable { let tags: [TagOption] }
        let reply: Reply = try await getEnveloped("/api/transactions/tags")
        return reply.tags
    }
}

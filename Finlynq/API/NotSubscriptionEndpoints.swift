import Foundation

/// A payee marked "Not a subscription". The server leaves it out of `/api/recurring` until the mark is undone.
nonisolated struct SubscriptionDismissal: Decodable, Identifiable, Hashable {
    let id: Int
    /// Nil when the session's key can't decrypt it.
    let payee: String?
    let createdAt: String?
}

// `/api/subscriptions/dismissals` answers in the `{ success, data }` envelope.
extension APIClient {
    func subscriptionDismissals() async throws -> [SubscriptionDismissal] {
        struct List: Decodable { let dismissals: [SubscriptionDismissal] }
        let list: List = try await getEnveloped("/api/subscriptions/dismissals")
        return list.dismissals
    }

    /// Marks payees as not a subscription. Marking one twice is a no-op.
    func dismissSubscriptions(payees: [String]) async throws {
        try await send("POST", "/api/subscriptions/dismissals", body: ["payees": payees])
    }

    /// Undoes marks by id, or by payee name (which needs the unlocked key).
    func undoSubscriptionDismissals(ids: [Int]? = nil, payees: [String]? = nil) async throws {
        struct Body: Encodable { let ids: [Int]?; let payees: [String]? }
        try await send("DELETE", "/api/subscriptions/dismissals", body: Body(ids: ids, payees: payees))
    }
}

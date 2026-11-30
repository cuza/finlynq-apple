import Foundation

/// A card charge the bank feed reported but the bank hasn't posted. It is not in the ledger and never counts toward a
/// balance; the next sync replaces the list, so a reversed hold just disappears.
nonisolated struct PendingCharge: Decodable, Identifiable, Hashable {
    let accountId: Int?
    let fitId: String
    /// `YYYY-MM-DD`.
    let date: String
    let amount: Double
    let currency: String
    let payee: String?
    let description: String?
    let syncedAt: String?

    var id: String { "\(accountId ?? 0)|\(fitId)" }
    var title: String {
        [payee, description].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "Pending charge"
    }
    var day: Date { APIDate.parse(date) ?? .distantPast }
}

extension APIClient {
    /// The account's pending SimpleFIN charges, newest first. Fails with `.locked` (423) without the unlocked key.
    func pendingCharges(accountId: Int) async throws -> [PendingCharge] {
        struct List: Decodable { let pending: [PendingCharge] }
        let list: List = try await getEnveloped("/api/settings/bank-feeds/simplefin/pending", query: ["accountId": String(accountId)])
        return list.pending.filter { $0.accountId == accountId }.sorted { $0.date > $1.date }
    }
}

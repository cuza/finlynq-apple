import Foundation

// Account logos (Finlynq 3.7). Every route wraps its reply in `{ success, data }`; errors are a bare `{ error }`.
// Reading a logo and saving one need the unlocked key: GET answers 404 without it and PUT answers 423.

extension APIClient {
    /// `GET /api/accounts/logos`: account id to logo version (ms since 1970) for every account with a logo.
    func logoVersions() async throws -> [Int: Int] {
        struct Reply: Decodable { let versions: [String: Int] }
        let reply: Reply = try await getEnveloped("/api/accounts/logos")
        return Dictionary(uniqueKeysWithValues: reply.versions.compactMap { key, value in Int(key).map { ($0, value) } })
    }

    /// `GET /api/accounts/{id}/logo`: the logo's PNG bytes. 404 when the account has none.
    func logo(accountId: Int) async throws -> Data {
        try await send("GET", "/api/accounts/\(accountId)/logo")
    }

    /// `PUT /api/accounts/{id}/logo`: saves a PNG data URL (at most 300,000 characters, 256 by 256 pixels). Returns the
    /// new version, or nil when the reply has none (the fixtures answer writes with `{}`).
    func saveLogo(accountId: Int, image: String, domain: String?) async throws -> Int? {
        struct Body: Encodable { let image: String; let source: String; let domain: String? }
        struct Reply: Decodable { let data: Saved? }
        struct Saved: Decodable { let version: Int }
        let body = Body(image: image, source: domain == nil ? "upload" : "domain", domain: domain)
        let reply = try await send("PUT", "/api/accounts/\(accountId)/logo", body: body)
        return (try? decoder.decode(Reply.self, from: reply))?.data?.version
    }

    /// `DELETE /api/accounts/{id}/logo`.
    func removeLogo(accountId: Int) async throws {
        try await send("DELETE", "/api/accounts/\(accountId)/logo")
    }

    /// `POST /api/accounts/{id}/logo/fetch { domain }`: the bank website's icon as image bytes and the domain the
    /// server settled on. Nothing is stored. 422 when the site has no usable icon, 429 after 10 lookups a minute.
    func fetchLogo(accountId: Int, domain: String) async throws -> (image: Data, domain: String) {
        struct Reply: Decodable { let data: Fetched? }
        struct Fetched: Decodable { let domain: String; let dataUrl: String }
        let reply = try await send("POST", "/api/accounts/\(accountId)/logo/fetch", body: ["domain": domain])
        guard let fetched = (try? decoder.decode(Reply.self, from: reply))?.data,
              let image = LogoImage.bytes(dataURL: fetched.dataUrl) else {
            throw APIError.server(status: 422, message: "Couldn't get a logo from that website.")
        }
        return (image, fetched.domain)
    }
}

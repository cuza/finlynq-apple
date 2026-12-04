import Foundation
import Security
import Testing
@testable import Finlynq

/// Sign-in, the MFA code step, resuming a saved session and the locked-key path. The Keychain is swapped for an
/// in-memory one. Nested in `APIClientTests` so it shares that suite's serialized run of `StubProtocol`.
/// The Keychain item the session saved, and how often it saved or deleted one.
private final class FakeKeychain {
    var item: Credentials?
    var saves = 0
    var deletes = 0
}

extension APIClientTests {
    struct SessionTests {
        private static let signedIn = #"{"authenticated":true,"username":"sam","displayCurrency":"CAD"}"#
        private static let saved = Credentials(server: "https://saved.test", username: "sam", password: "pw")

        private func client(statuses: [Int] = [], routes: [String: String] = [:]) -> APIClient {
            StubProtocol.statuses = statuses
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = routes.mapValues { Data($0.utf8) }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        /// Runs `body` with an in-memory Keychain holding `item`, then puts the real one back.
        private func withKeychain(_ item: Credentials? = nil, _ body: (FakeKeychain) async throws -> Void) async rethrows {
            let realCalls = Keychain.calls, realOff = Keychain.isOff
            defer {
                Keychain.calls = realCalls
                Keychain.isOff = realOff
            }
            let fake = FakeKeychain()
            fake.item = item
            Keychain.isOff = { false }
            Keychain.calls = Keychain.Calls(
                add: { query in
                    let data = (query as NSDictionary)[kSecValueData as String] as? Data
                    fake.item = data.flatMap { try? JSONDecoder().decode(Credentials.self, from: $0) }
                    fake.saves += 1
                    return errSecSuccess
                },
                copy: { _ in fake.item.flatMap { try? JSONEncoder().encode($0) } as AnyObject? },
                delete: { _ in
                    fake.item = nil
                    fake.deletes += 1
                    return errSecSuccess
                }
            )
            try await body(fake)
        }

        private func body(_ sent: StubProtocol.Sent?) -> NSDictionary? {
            sent?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? NSDictionary
        }

        private func sent(_ path: String) -> [StubProtocol.Sent] { StubProtocol.sent.filter { $0.path == path } }

        // MARK: Sign in

        @Test func signInSavesThePasswordAndLoadsTheSession() async {
            await withKeychain { keychain in
                let api = client(routes: ["POST /api/auth/login": #"{"success":true}"#, "GET /api/auth/session": Self.signedIn])
                let session = Session(api: api)
                #expect(await session.signIn(server: " https://a.test/ ", username: "sam", password: "pw") == nil)
                #expect(session.state == .signedIn)
                #expect(session.currency == "CAD")
                #expect(sent("/api/auth/login").first?.url == "https://a.test/api/auth/login")
                #expect(body(sent("/api/auth/login").first) == ["identifier": "sam", "password": "pw"])
                #expect(keychain.item == Credentials(server: "https://a.test", username: "sam", password: "pw"))
            }
        }

        @Test func aBadAddressOrReplyNeverSignsIn() async {
            await withKeychain { keychain in
                let api = client(routes: ["POST /api/auth/login": #"{"success":false}"#])
                let session = Session(api: api)
                #expect(await session.signIn(server: "ftp://a.test", username: "sam", password: "pw") == Session.badServer)
                #expect(StubProtocol.sent.isEmpty)
                #expect(await session.signIn(server: "https://a.test", username: "sam", password: "pw")
                        == "Unexpected response from the server.")
                #expect(session.state != .signedIn)
                #expect(keychain.saves == 0)
            }
        }

        @Test func theCodeStepSendsTheTokenThenSignsIn() async {
            await withKeychain { keychain in
                let api = client(routes: [
                    "POST /api/auth/login": #"{"mfaRequired":true,"mfaPendingToken":"tok-1"}"#,
                    "GET /api/auth/session": Self.signedIn
                ])
                let session = Session(api: api)
                #expect(await session.signIn(server: "https://a.test", username: "sam", password: "pw") == nil)
                #expect(session.state == .needsCode)
                #expect(keychain.saves == 0, "not saved until the code is accepted")

                #expect(await session.submitCode("123456") == nil)
                #expect(body(sent("/api/auth/mfa/verify").first) == ["mfaPendingToken": "tok-1", "code": "123456"])
                #expect(session.state == .signedIn)
                #expect(keychain.item?.username == "sam")
            }
        }

        @Test func aWrongCodeStaysOnTheCodeStep() async {
            await withKeychain { keychain in
                let api = client(statuses: [200, 401], routes: [
                    "POST /api/auth/login": #"{"mfaRequired":true,"mfaPendingToken":"tok-1"}"#
                ])
                let session = Session(api: api)
                _ = await session.signIn(server: "https://a.test", username: "sam", password: "pw")
                #expect(await session.submitCode("000000") != nil)
                #expect(session.state == .needsCode)
                #expect(sent("/api/auth/login").count == 1, "a refused code never signs in again with the password")
                #expect(keychain.saves == 0)
            }
        }

        @Test func cancellingTheCodeForgetsTheToken() async {
            await withKeychain { _ in
                let api = client(routes: ["POST /api/auth/login": #"{"mfaRequired":true,"mfaPendingToken":"tok-1"}"#])
                let session = Session(api: api)
                _ = await session.signIn(server: "https://a.test", username: "sam", password: "pw")
                session.cancelCode()
                #expect(session.state == .signedOut)
                StubProtocol.sent = []
                #expect(await session.submitCode("123456") == nil)
                #expect(StubProtocol.sent.isEmpty)
                #expect(session.state == .signedOut)
            }
        }

        // MARK: Launch

        @Test func launchWithoutASavedPasswordShowsSignIn() async {
            await withKeychain { _ in
                let session = Session(api: client())
                await session.start(requireBiometrics: false)
                #expect(session.state == .signedOut)
                #expect(StubProtocol.sent.isEmpty)
            }
        }

        @Test func resumeReusesTheSavedCookie() async {
            await withKeychain(Self.saved) { _ in
                let api = client(routes: ["GET /api/auth/session": Self.signedIn])
                let session = Session(api: api)
                await session.start(requireBiometrics: false)
                #expect(session.state == .signedIn)
                #expect(sent("/api/auth/session").first?.url == "https://saved.test/api/auth/session", "the saved server")
                #expect(sent("/api/auth/login").isEmpty)
            }
        }

        @Test func aLockedKeySignsInAgainWithTheSavedPassword() async {
            await withKeychain(Self.saved) { _ in
                let api = client(routes: [
                    "GET /api/auth/session": #"{"authenticated":true,"encryptionLocked":true,"username":"sam"}"#,
                    "POST /api/auth/login": #"{"success":true}"#
                ])
                let session = Session(api: api)
                await session.start(requireBiometrics: false)
                let logins = sent("/api/auth/login")
                #expect(logins.count == 1)
                #expect(logins.first?.url == "https://saved.test/api/auth/login")
                #expect(body(logins.first) == ["identifier": "sam", "password": "pw"])
                #expect(session.state == .signedIn)
            }
        }

        @Test func anExpiredSessionWithARefusedPasswordShowsSignIn() async {
            await withKeychain(Self.saved) { _ in
                let api = client(statuses: [200, 401], routes: ["GET /api/auth/session": #"{"authenticated":false}"#])
                let session = Session(api: api)
                await session.start(requireBiometrics: false)
                #expect(session.state == .signedOut)
                #expect(sent("/api/auth/login").count == 1, "one try, not a loop")
            }
        }

        @Test func biometricUnlockWaitsBeforeAnyRequest() async {
            await withKeychain(Self.saved) { _ in
                let session = Session(api: client(routes: ["GET /api/auth/session": Self.signedIn]))
                await session.start(requireBiometrics: true)
                if Biometrics.available {
                    #expect(session.state == .locked)
                    #expect(StubProtocol.sent.isEmpty)
                } else {
                    #expect(session.state == .signedIn, "without Face ID or Touch ID there is nothing to wait for")
                }
            }
        }

        // MARK: Setup and sign out

        @Test func aFreshAccountRunsSetupOnce() async {
            await withKeychain { _ in
                let api = client(routes: [
                    "POST /api/auth/login": #"{"success":true}"#,
                    "GET /api/auth/session": #"{"authenticated":true,"onboardingComplete":false}"#
                ])
                let session = Session(api: api)
                _ = await session.signIn(server: "https://a.test", username: "sam", password: "pw")
                #expect(session.needsSetup)
                let revision = session.revision
                await session.finishSetup()
                #expect(sent("/api/onboarding/complete").map(\.method) == ["POST"])
                #expect(!session.needsSetup)
                #expect(session.revision == revision + 1)
            }
        }

        @Test func setupSavesOnlyWhatEachStepChanged() async throws {
            let session = Session(api: client(routes: ["GET /api/auth/session": Self.signedIn]))
            var model = SetupModel()
            #expect(try await model.save(currency: "USD", session: session, month: "2026-11"))
            #expect(StubProtocol.sent.isEmpty, "USD is already the display currency")
            #expect(try await model.save(currency: "EUR", session: session, month: "2026-11"))
            #expect(body(sent("/api/settings/display-currency").first) == ["displayCurrency": "EUR"])

            model.advance()
            model.advance()
            #expect(model.step == .categories)
            model.budget["Dining out"] = 0
            StubProtocol.sent = []
            #expect(try await model.save(currency: "EUR", session: session, month: "2026-11"))
            // The starter categories first, so the budgets attach to them.
            let categories = sent("/api/categories").filter { $0.method == "POST" }.compactMap { body($0) }
            #expect(categories.count == 16 && categories.first?["name"] as? String == "Salary")
            #expect(categories.first?["type"] as? String == "I" && categories.first?["group"] as? String == "Income")
            let seeds = sent("/api/budgets/seed").compactMap { body($0) }
            #expect(seeds.map { $0["categoryName"] as? String } == ["Groceries", "Transportation", "Entertainment", "Utilities"])
            #expect(seeds.allSatisfy { $0["month"] as? String == "2026-11" })
            #expect(seeds.first?["amount"] as? Double == 600)
            let posts = StubProtocol.sent.filter { $0.method == "POST" }.map(\.path)
            #expect(posts.lastIndex(of: "/api/categories")! < posts.firstIndex(of: "/api/budgets/seed")!)
            // Switched off, only the budget goes.
            model.addsStarterCategories = false
            StubProtocol.sent = []
            #expect(try await model.save(currency: "EUR", session: session, month: "2026-11"))
            #expect(sent("/api/categories").filter { $0.method == "POST" }.isEmpty && sent("/api/budgets/seed").count == 4)

            model.advance()
            StubProtocol.sent = []
            #expect(try await model.save(currency: "EUR", session: session, month: "2026-11") == false, "a bank import opens instead")
            model.start = .scratch
            #expect(try await model.save(currency: "EUR", session: session, month: "2026-11"))
            #expect(StubProtocol.sent.isEmpty)
        }

        @Test func signOutForgetsThePasswordAndTheAccount() async {
            // Sign-out clears the waiting Apple Pay purchases, so it gets a store of its own.
            defer { ApplePayCapture.store = .shared }
            ApplePayCapture.store = PendingCaptures(url: nil, mappings: [:])
            await withKeychain(Self.saved) { keychain in
                let api = client(routes: ["GET /api/auth/session": Self.signedIn])
                let session = Session(api: api)
                await session.start(requireBiometrics: false)
                await session.signOut()
                #expect(sent("/api/auth/logout").map(\.method) == ["POST"])
                #expect(keychain.item == nil)
                #expect(keychain.deletes >= 1)
                #expect(session.state == .signedOut)
                #expect(session.info == nil)
                #expect(session.accounts.isEmpty)
            }
        }
    }
}

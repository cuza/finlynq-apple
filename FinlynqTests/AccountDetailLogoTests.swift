import Foundation
import ImageIO
import Testing
@testable import Finlynq

extension APIClientTests {
    /// Edit account's logo controls: what Get logo, Choose photo and Remove send, and the server's size limit.
    @MainActor
    struct AccountDetailLogoTests {
        private let folder = FileManager.default.temporaryDirectory.appending(path: "logo-tests-\(UUID().uuidString)")

        private func client(_ routes: [String: String] = [:]) -> APIClient {
            StubProtocol.statuses = []
            StubProtocol.sent = []
            StubProtocol.routes = routes.mapValues { Data($0.utf8) }
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private func json(_ sent: StubProtocol.Sent?) -> [String: Any] {
            (sent?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }

        /// A small opaque PNG.
        private static func png(side: Int = 8) -> Data {
            let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let out = NSMutableData()
            let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            CGImageDestinationFinalize(destination)
            return out as Data
        }

        @Test func choosePhotoPutsAPNGDataURLAsAnUpload() async throws {
            let api = client(["PUT /api/accounts/4100/logo": #"{"success":true,"data":{"version":42}}"#])
            let logos = AccountLogos(api: api, folder: folder)
            try await WealthModel.saveLogo(Self.png(), accountId: 4100, logos: logos)
            let sent = StubProtocol.sent.last
            #expect(sent?.method == "PUT" && sent?.path == "/api/accounts/4100/logo")
            let body = json(sent)
            #expect((body["image"] as? String)?.hasPrefix("data:image/png;base64,") == true)
            #expect(body["source"] as? String == "upload")
            #expect(body["domain"] == nil || body["domain"] is NSNull)
            #expect(logos.versions[4100] == 42)
        }

        @Test func getLogoFetchesTheTrimmedWebsiteThenSavesWithItsDomain() async throws {
            let icon = "data:image/png;base64," + Self.png(side: 32).base64EncodedString()
            let api = client([
                "POST /api/accounts/4100/logo/fetch": #"{"success":true,"data":{"domain":"examplebank.com","dataUrl":"\#(icon)"}}"#,
                "PUT /api/accounts/4100/logo": #"{"success":true,"data":{"version":7}}"#
            ])
            let logos = AccountLogos(api: api, folder: folder)
            try await WealthModel.fetchLogo(domain: "  www.examplebank.com ", accountId: 4100, api: api, logos: logos)
            #expect(StubProtocol.sent.map(\.method) == ["POST", "PUT"])
            #expect(json(StubProtocol.sent.first)["domain"] as? String == "www.examplebank.com")
            let saved = json(StubProtocol.sent.last)
            #expect(saved["source"] as? String == "domain")
            #expect(saved["domain"] as? String == "examplebank.com")
        }

        @Test func removeDeletesTheLogo() async throws {
            let api = client()
            let logos = AccountLogos(api: api, folder: folder)
            try await logos.remove(accountId: 4100)
            #expect(StubProtocol.sent.last?.method == "DELETE")
            #expect(StubProtocol.sent.last?.path == "/api/accounts/4100/logo")
            #expect(logos.versions[4100] == nil)
        }

        @Test func anImageOverTheServerLimitIsRefusedBeforeSending() async throws {
            let api = client()
            let logos = AccountLogos(api: api, folder: folder)
            // One byte over the server's 200 KB limit for the PNG.
            let large = Data(repeating: 7, count: LogoImage.maxBytes + 1)
            await #expect(throws: APIError.self) { try await logos.save(large, accountId: 4100) }
            // Bytes that aren't an image never reach the server either.
            await #expect(throws: WealthModel.LogoError.self) {
                try await WealthModel.saveLogo(Data("not an image".utf8), accountId: 4100, logos: logos)
            }
            #expect(StubProtocol.sent.isEmpty)
        }
    }
}

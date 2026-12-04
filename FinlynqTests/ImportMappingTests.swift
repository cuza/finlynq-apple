import Foundation
import Testing
@testable import Finlynq

/// The column editor (iOS ImportMappingView, the Mac sheet's column popups): what a column change sets, the line under
/// the preview, and what the preview sends after a change. Nested in `APIClientTests` so it shares that suite's
/// serialized run (the URLProtocol stub is global).
extension APIClientTests {
    struct ImportMappingTests {
        private static let bank = """
        Transaction Date,Description,Debit,Credit
        11/08/2026,AMZN Mktp CA,27.99,
        11/01/2026,Acme payroll,,4897.70
        11/xx/2026,Bad row,1.00,
        """

        private static let preview = #"""
        {"type":"csv","headers":["Date","Description","Amount"],
        "valid":[{"date":"2026-11-08","account":"Chequing","amount":-27.99,"payee":"AMZN Mktp CA"}],"duplicates":[],"errors":[]}
        """#

        private func client() -> APIClient {
            StubProtocol.statuses = []
            StubProtocol.requests = 0
            StubProtocol.sent = []
            StubProtocol.routes = ["POST /api/import/preview": Data(Self.preview.utf8)]
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [StubProtocol.self]
            return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: config))
        }

        private var lastUpload: String {
            let body = StubProtocol.sent.last { $0.path == "/api/import/preview" }?.body ?? Data()
            return String(bytes: body, encoding: .utf8) ?? ""
        }

        private static func defaults() throws -> UserDefaults {
            let defaults = try #require(UserDefaults(suiteName: "ImportMappingTests"))
            defaults.removePersistentDomain(forName: "ImportMappingTests")
            return defaults
        }

        private func picked(accountId: Int? = nil, defaults: UserDefaults) async -> (ImportModel, APIClient) {
            let api = client()
            let model = ImportModel()
            model.defaults = defaults
            model.accountId = accountId
            await model.pick(UploadFile(filename: "bank.csv", data: Data(Self.bank.utf8)), api: api, accountName: "Chequing")
            return (model, api)
        }

        @Test func pickingAColumnPastTheEndPadsWithSkip() {
            var columns = ImportColumns(fields: [.date])
            columns.set(.amount, at: 2)
            #expect(columns.fields == [.date, .skip, .amount])
            #expect(columns.field(at: 1) == .skip)
            #expect(columns.field(at: 9) == .skip, "a column the mapping doesn't reach is skipped")
        }

        /// The line under the preview: every row read, some unread, or nothing read and why.
        @Test func previewStatusSaysHowManyRowsWereRead() throws {
            let records = ImportColumns.records(Data(Self.bank.utf8))
            var columns = ImportColumns.detect(records)
            let some = columns.status(records)
            #expect(some.text == "1 of 3 rows read. 2 have no date or amount.")
            #expect(some.warning)
            columns.set(.moneyOut, at: 2)
            columns.set(.moneyIn, at: 3)
            let all = columns.status(Array(records.prefix(3)))
            #expect(all.text == "All 2 rows read: 1 out, 1 in")
            #expect(!all.warning)
            #expect(ImportColumns(fields: [.payee]).status(records).text == "Pick a date column and an amount column")
            #expect(ImportColumns(fields: [.date, .amount], dateOrder: .yearMonthDay).status(records).text == "No rows could be read")
        }

        /// Changed columns are read on the device and sent as a CSV with Finlynq's headers, every row in the account.
        @Test func changedColumnsPreviewAFinlynqCSV() async throws {
            let (model, api) = await picked(defaults: try Self.defaults())
            #expect(lastUpload.contains("Transaction Date,Description"), "the file as picked")
            var columns = try #require(model.mapping)
            columns.set(.moneyIn, at: 3)
            await model.remap(columns, api: api, accountName: "Chequing")
            #expect(lastUpload.contains("Date,Account,Amount,Payee,Note"))
            #expect(lastUpload.contains(#""2026-11-01","Chequing","4897.7","Acme payroll""#))
            #expect(model.summary?.importable == 1)

            await model.remap(try #require(model.detected), api: api, accountName: "Chequing")
            #expect(lastUpload.contains("Transaction Date,Description"), "Reset sends the file as picked again")
        }

        @Test func columnsThatReadNothingSendNothing() async throws {
            let (model, api) = await picked(defaults: try Self.defaults())
            let sent = StubProtocol.sent.count
            await model.remap(ImportColumns(fields: [.payee]), api: api, accountName: "Chequing")
            #expect(StubProtocol.sent.count == sent)
            #expect(model.error == "No rows could be read with these columns.")
        }

        /// The Mac popups keep columns saved for the account when they were, and don't save them when they weren't.
        @Test func remapKeepsTheSavedChoice() async throws {
            let defaults = try Self.defaults()
            let records = ImportColumns.records(Data(Self.bank.utf8))
            let detected = ImportColumns.detect(records)
            let headers = detected.headers(records)
            var saved = detected
            saved.set(.moneyIn, at: 3)
            ImportColumns.save(saved, headers: headers, accountId: 7, defaults: defaults)

            let (model, api) = await picked(accountId: 7, defaults: defaults)
            #expect(model.isSaved)
            #expect(model.mapping == saved, "a file with the same headers opens with the saved columns")
            var changed = saved
            changed.spendingIsPositive = true
            await model.remap(changed, api: api, accountName: "Chequing")
            #expect(ImportColumns.saved(accountId: 7, headers: headers, defaults: defaults) == changed)

            let (fresh, freshAPI) = await picked(accountId: 8, defaults: defaults)
            #expect(!fresh.isSaved)
            await fresh.remap(changed, api: freshAPI, accountName: "Chequing")
            #expect(ImportColumns.saved(accountId: 8, headers: headers, defaults: defaults) == nil)
            #expect(!fresh.isSaved)
        }
    }

    @Test @MainActor func theRememberLineNamesTheAccountOrSaysThisAccount() {
        #expect(ImportMappingView.rememberText(accountName: "Chequing", wide: false) == "Use for every Chequing import")
        #expect(ImportMappingView.rememberText(accountName: "", wide: false) == "Use for every import to this account")
        #expect(ImportMappingView.rememberText(accountName: "", wide: true) == "Use these columns for every import to this account")
    }
}

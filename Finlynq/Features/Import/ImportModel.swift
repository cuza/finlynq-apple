import Foundation
import OSLog

/// The import sheet's state (Import.dc.html and ImportMapping.dc.html): pick an account and a statement, preview it, then upload it.
/// The upload goes through `POST /api/import/staging/upload`, like the web Import page: the server runs the
/// account's rules and what they don't book waits in Review.
@Observable
final class ImportModel {
    static let extensions = ["csv", "ofx", "qfx"]
    static let wrongType = "Finlynq imports CSV, OFX and QFX files"

    var accountId: Int?
    private(set) var file: UploadFile?
    private(set) var summary: Summary?
    /// A CSV's cells, read on the device for the mapping editor. Empty for OFX and QFX.
    private(set) var records: [[String]] = []
    /// What each CSV column holds: as detected, as saved for the account, or as the user changed it.
    private(set) var mapping: ImportColumns?
    /// The mapping as detected from the file, which "Changed" and Reset compare with.
    private(set) var detected: ImportColumns?
    /// The mapping is the one saved for this account (`ImportColumns.saved`).
    private(set) var isSaved = false
    /// What the preview and upload send: the picked file, or a CSV with Finlynq's headers once the mapping changed.
    private var sent: UploadFile?
    var endingBalance = ""
    var error: String?
    private(set) var isWorking = false
    private(set) var result: StagingUploadResult?
    /// Where the columns saved for each account live.
    @ObservationIgnored var defaults = UserDefaults.standard

    private static let log = Logger(subsystem: "dev.cuza.finlynq", category: "import")

    /// An error message for a file Finlynq can't import, or nil.
    static func check(filename: String) -> String? {
        let ext = (filename as NSString).pathExtension.lowercased()
        return extensions.contains(ext) ? nil : wrongType
    }

    /// Reads a picked or dropped file. A security-scoped URL (from the file importer) is opened for the read.
    func pick(url: URL, api: APIClient, accountName: String?) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let message = Self.check(filename: url.lastPathComponent) {
            error = message
            return
        }
        do {
            let data = try Data(contentsOf: url)
            await pick(UploadFile(filename: url.lastPathComponent, data: data), api: api, accountName: accountName)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The header names of the columns the mapping reads, in file order ("Date", "Description", "Amount").
    var columns: [String] {
        guard let mapping else { return [] }
        return zip(mapping.headers(records), mapping.fields).filter { $0.1 != .skip }.map(\.0)
    }

    /// Reads the file: a CSV's cells on the device, then the preview on the server. A CSV whose headers match the
    /// mapping saved for the account is read with that mapping.
    func pick(_ file: UploadFile, api: APIClient, accountName: String?) async {
        if let message = Self.check(filename: file.filename) {
            error = message
            return
        }
        self.file = file
        records = (file.filename as NSString).pathExtension.lowercased() == "csv" ? ImportColumns.records(file.data) : []
        detected = records.isEmpty ? nil : ImportColumns.detect(records)
        let saved = detected.flatMap { found in
            accountId.flatMap { ImportColumns.saved(accountId: $0, headers: found.headers(records), defaults: defaults) }
        }
        mapping = saved ?? detected
        isSaved = saved != nil
        await preview(api: api, accountName: accountName)
    }

    /// Reads the file with new columns (the mapping editor). `remember` saves them for the account, or forgets the
    /// saved ones. Detected columns preview the file as picked; changed ones preview a CSV built from them.
    func apply(_ columns: ImportColumns, remember: Bool, api: APIClient, accountName: String?) async {
        mapping = columns
        if let accountId {
            ImportColumns.save(remember ? columns : nil, headers: columns.headers(records), accountId: accountId, defaults: defaults)
            isSaved = remember
        }
        await preview(api: api, accountName: accountName)
    }

    /// The Mac sheet's column popups and Reset: reads the file with new columns, keeping them saved for the account
    /// when they were.
    func remap(_ columns: ImportColumns, api: APIClient, accountName: String?) async {
        await apply(columns, remember: isSaved, api: api, accountName: accountName)
    }

    /// Parses the file on the server without saving it. A bank CSV with no Account column comes back unmapped, so
    /// it is parsed again with its date, payee and amount columns and the chosen account as the default.
    private func preview(api: APIClient, accountName: String?) async {
        guard var upload = file else { return }
        summary = nil
        result = nil
        error = nil
        if let mapping, mapping != detected {
            let rows = mapping.read(records).rows
            guard !rows.isEmpty else {
                error = "No rows could be read with these columns."
                return
            }
            upload = UploadFile(filename: upload.filename, data: ImportColumns.csv(rows, account: accountName ?? ""))
        }
        sent = upload
        isWorking = true
        defer { isWorking = false }
        do {
            var preview = try await api.importPreview(file: upload)
            // The editor may have changed the columns while this preview was on its way.
            guard sent?.data == upload.data else { return }
            if preview.type.hasPrefix("csv"), (preview.valid ?? []).isEmpty, (preview.duplicates ?? []).isEmpty {
                guard let mapping = preview.suggestedMapping ?? ImportColumns.detectMapping(headers: preview.headers ?? []) else {
                    error = "Finlynq couldn't find the date and amount columns in this file."
                    return
                }
                preview = try await api.importMapCSV(file: upload, mapping: mapping, defaultAccount: accountName)
            }
            summary = Summary(preview)
        } catch {
            Self.log.error("import preview failed: \(error.localizedDescription, privacy: .public)")
            self.error = error.localizedDescription
        }
    }

    /// Uploads the statement. Returns true when the server took it.
    func upload(api: APIClient) async -> Bool {
        guard let file = sent ?? file, let accountId else { return false }
        isWorking = true
        error = nil
        defer { isWorking = false }
        do {
            result = try await api.uploadStatement(file: file, accountId: accountId, statementBalance: Self.amount(endingBalance))
            return true
        } catch {
            Self.log.error("import upload failed: \(error.localizedDescription, privacy: .public)")
            self.error = error.localizedDescription
            return false
        }
    }

    /// "$9,058.05", "-12.5" or "9.058,05 €" as a number, read like a typed amount (`BudgetModel.amount`) after the
    /// currency sign and a minus sign come off; nil when empty or not a number.
    static func amount(_ text: String, locale: Locale = .current) -> Double? {
        let text = text.replacingOccurrences(of: "\u{2212}", with: "-")
        guard let value = BudgetModel.amount(text.filter { $0.isNumber || $0 == "." || $0 == "," }, locale: locale) else { return nil }
        return text.contains("-") ? -value : value
    }

    struct Line: Hashable {
        let date: String
        let payee: String
        let amount: Double
        let isDuplicate: Bool
    }

    /// What the preview found. OFX and QFX previews don't check for duplicates; the server skips them on upload.
    struct Summary {
        let importable: Int
        let duplicates: Int
        /// Every row, newest first.
        let lines: [Line]
        var total: Int { importable + duplicates }
        var firstDate: String? { lines.last?.date }
        var lastDate: String? { lines.first?.date }

        init(_ preview: ImportPreview) {
            let fresh = (preview.valid ?? []).map { Line(date: $0.date, payee: $0.payee, amount: $0.amount, isDuplicate: false) }
                + (preview.transactions ?? []).map { Line(date: $0.date, payee: $0.payee, amount: $0.amount, isDuplicate: false) }
            let copies = (preview.duplicates ?? []).map { Line(date: $0.date, payee: $0.payee, amount: $0.amount, isDuplicate: true) }
            importable = fresh.count
            duplicates = copies.count
            lines = (fresh + copies).enumerated()
                .sorted { ($0.element.date, $1.offset) > ($1.element.date, $0.offset) }
                .map(\.element)
        }
    }
}

import Foundation

/// What each column of a CSV statement holds (ImportMapping.dc.html). The app reads the file itself so the mapping
/// editor can re-parse the preview as the user changes a column. A changed mapping goes to the server as a CSV with
/// Finlynq's own headers (`csv(_:account:)`), the shape `stageTransaction` uploads, so the server maps nothing.
nonisolated struct ImportColumns: Codable, Hashable {
    enum Field: String, Codable, CaseIterable, Identifiable {
        case date, payee, amount, moneyOut, moneyIn, note, skip
        var id: Self { self }

        var title: String {
            switch self {
            case .date: "Date"
            case .payee: "Description"
            case .amount: "Amount"
            case .moneyOut: "Money out"
            case .moneyIn: "Money in"
            case .note: "Note"
            case .skip: "Skip"
            }
        }

        var isMoney: Bool { self == .amount || self == .moneyOut || self == .moneyIn }
    }

    enum DateOrder: String, Codable, CaseIterable, Identifiable {
        case monthDayYear, dayMonthYear, yearMonthDay
        var id: Self { self }
        var title: String {
            switch self {
            case .monthDayYear: "Month/Day/Year"
            case .dayMonthYear: "Day/Month/Year"
            case .yearMonthDay: "Year-Month-Day"
            }
        }

        /// The Mac board's popup labels.
        var pattern: String {
            switch self {
            case .monthDayYear: "MM/DD/YYYY"
            case .dayMonthYear: "DD/MM/YYYY"
            case .yearMonthDay: "YYYY-MM-DD"
            }
        }
    }

    /// A transaction read from one row: an ISO date, spending negative.
    struct Row: Hashable {
        let date: String
        let payee: String
        let amount: Double
        let note: String
    }

    /// One field per column, in file order.
    var fields: [Field]
    var dateOrder = DateOrder.monthDayYear
    var hasHeader = true
    /// The bank writes spending as positive numbers in its Amount column (the Mac board's "Spending is").
    var spendingIsPositive = false

    /// Date and some money column: enough to read a transaction.
    var isReady: Bool { fields.contains(.date) && fields.contains(where: \.isMoney) }

    /// What a column holds; columns the mapping doesn't reach are skipped.
    func field(at index: Int) -> Field { index < fields.count ? fields[index] : .skip }

    /// Sets what a column holds, skipping any columns before it that the mapping didn't reach.
    mutating func set(_ field: Field, at index: Int) {
        while fields.count <= index { fields.append(.skip) }
        fields[index] = field
    }

    /// The editor's line under the preview, and whether it warns: every row read, some unread, or none and why.
    func status(_ records: [[String]]) -> (text: String, warning: Bool) {
        let read = read(records)
        let count = read.rows.count
        let incoming = read.rows.filter { $0.amount > 0 }.count
        if read.rows.isEmpty { return (isReady ? "No rows could be read" : "Pick a date column and an amount column", true) }
        if read.unread == 0 { return ("All \(count) rows read: \(count - incoming) out, \(incoming) in", false) }
        return ("\(count) of \(count + read.unread) rows read. \(read.unread) have no date or amount.", true)
    }

    // MARK: Reading the file

    /// The header row, or "Column 1", "Column 2"... when the file has none.
    func headers(_ records: [[String]]) -> [String] {
        let width = records.map(\.count).max() ?? 0
        let first = hasHeader ? records.first ?? [] : []
        return (0..<width).map { $0 < first.count && !first[$0].isEmpty ? first[$0] : "Column \($0 + 1)" }
    }

    func dataRows(_ records: [[String]]) -> [[String]] { hasHeader ? Array(records.dropFirst()) : records }

    /// The rows read with these columns, newest first, and how many rows had no readable date or amount.
    func read(_ records: [[String]]) -> (rows: [Row], unread: Int) {
        let data = dataRows(records)
        guard isReady else { return ([], data.count) }
        let rows = data.compactMap(row)
        return (rows.enumerated().sorted { ($0.element.date, $1.offset) > ($1.element.date, $0.offset) }.map(\.element),
                data.count - rows.count)
    }

    private func row(_ record: [String]) -> Row? {
        func cells(_ field: Field) -> [String] {
            fields.indices.filter { fields[$0] == field && $0 < record.count }.map { record[$0] }.filter { !$0.isEmpty }
        }
        guard let date = cells(.date).first.flatMap({ Self.date($0, order: dateOrder) }) else { return nil }
        let amounts = cells(.amount).compactMap(Self.number).map { spendingIsPositive ? -$0 : $0 }
            + cells(.moneyIn).compactMap(Self.number).map(abs)
            + cells(.moneyOut).compactMap(Self.number).map { -abs($0) }
        guard !amounts.isEmpty else { return nil }
        return Row(date: date, payee: cells(.payee).joined(separator: " "), amount: amounts.reduce(0, +),
                   note: cells(.note).joined(separator: " "))
    }

    /// The first value in a column and, when the first row has none there, the date of the row it came from
    /// ("4,897.70 on Nov 1" in the board).
    func sample(column: Int, in records: [[String]]) -> (value: String, date: String?)? {
        let data = dataRows(records)
        guard let index = data.firstIndex(where: { column < $0.count && !$0[column].isEmpty }) else { return nil }
        let row = data[index]
        let date = fields.firstIndex(of: .date).flatMap { $0 < row.count ? Self.date(row[$0], order: dateOrder) : nil }
        return (row[column], index == 0 ? nil : date)
    }

    /// The newest rows, with the newest money in among them so both directions show (Nov 8 out, Nov 1 in).
    static func preview(_ rows: [Row], count: Int) -> [Row] {
        let newest = Array(rows.prefix(count))
        guard !newest.contains(where: { $0.amount > 0 }), let income = rows.first(where: { $0.amount > 0 }) else { return newest }
        return Array(newest.prefix(count - 1)) + [income]
    }

    // MARK: Detection

    /// Date, amount and payee columns found by header name, like the server's autoDetectColumnMapping, or nil
    /// without a date or amount column. Every other column is skipped; the user fixes the rest in the editor.
    static func detectMapping(headers: [String]) -> ColumnMapping? {
        func find(_ keys: [String]) -> String? { headers.first { header in keys.contains { header.lowercased().contains($0) } } }
        guard let date = find(["date"]), let amount = find(["amount", "debit", "credit"]) else { return nil }
        return ColumnMapping(date: date, amount: amount, payee: find(["payee", "description", "merchant", "name", "memo"]))
    }

    /// The columns as detected from the file, with the date order its dates allow.
    static func detect(_ records: [[String]]) -> ImportColumns {
        let headers = ImportColumns(fields: []).headers(records)
        let mapping = detectMapping(headers: headers)
        var fields = Array(repeating: Field.skip, count: headers.count)
        for (field, name) in [(Field.date, mapping?.date), (.amount, mapping?.amount), (.payee, mapping?.payee)] {
            if let name, let index = headers.firstIndex(of: name) { fields[index] = field }
        }
        var columns = ImportColumns(fields: fields)
        if let index = fields.firstIndex(of: .date) {
            columns.dateOrder = dateOrder(records.dropFirst().compactMap { index < $0.count ? $0[index] : nil })
        }
        return columns
    }

    /// Year first when the first part has four digits, day first when a first part is over 12, else month first.
    static func dateOrder(_ dates: [String]) -> DateOrder {
        let firsts = dates.compactMap { $0.split(whereSeparator: { !$0.isNumber }).first }
        if firsts.contains(where: { $0.count == 4 }) { return .yearMonthDay }
        return firsts.contains { (Int($0) ?? 0) > 12 } ? .dayMonthYear : .monthDayYear
    }

    // MARK: Values

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// "11/08/2026", "8-Nov-2026", "2026-11-08" or "11/08/26" as "2026-11-08", or nil. A month name wins over the order.
    static func date(_ text: String, order: DateOrder) -> String? {
        let parts = Array(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { String($0).lowercased() }.prefix(3))
        guard parts.count == 3 else { return nil }
        var year: Int?, month: Int?, day: Int?
        if let named = parts.firstIndex(where: { $0.first?.isLetter == true }) {
            month = months.firstIndex(of: String(parts[named].prefix(3))).map { $0 + 1 }
            let numbers = parts.filter { $0.first?.isNumber == true }.compactMap { Int($0) }
            guard numbers.count == 2 else { return nil }
            // "2026-Nov-08" puts the year first; "8-Nov-2026" and "Nov 8, 2026" put it last.
            (day, year) = parts[0].count == 4 && parts[0].first?.isNumber == true ? (numbers[1], numbers[0]) : (numbers[0], numbers[1])
        } else {
            let numbers = parts.compactMap { Int($0) }
            guard numbers.count == 3 else { return nil }
            switch order {
            case .monthDayYear: (month, day, year) = (numbers[0], numbers[1], numbers[2])
            case .dayMonthYear: (day, month, year) = (numbers[0], numbers[1], numbers[2])
            case .yearMonthDay: (year, month, day) = (numbers[0], numbers[1], numbers[2])
            }
        }
        guard var year, let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        if year < 100 { year += 2000 }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// "1,234.56", "1.234,56", "(27.99)", "−27.99" or "$27.99" as a number, or nil. With both separators the last
    /// one is the decimal point; a lone comma is decimal only with one or two digits after it.
    static func number(_ text: String) -> Double? {
        let negative = text.contains("-") || text.contains("\u{2212}") || text.contains("(")
        let digits = text.filter { $0.isNumber || $0 == "." || $0 == "," }
        guard digits.contains(where: \.isNumber) else { return nil }
        let lastDot = digits.lastIndex(of: ".")
        let decimalComma = digits.lastIndex(of: ",").map { comma in
            lastDot.map { $0 < comma } ?? (digits.distance(from: comma, to: digits.endIndex) <= 3)
        } ?? false
        let plain = decimalComma
            ? digits.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            : digits.replacingOccurrences(of: ",", with: "")
        guard let value = Double(plain) else { return nil }
        return negative ? -value : value
    }

    // MARK: Upload

    /// The rows as a CSV with Finlynq's headers, every row in `account`.
    static func csv(_ rows: [Row], account: String) -> Data {
        func cell(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let lines = rows.map { [$0.date, account, String($0.amount), $0.payee, $0.note].map(cell).joined(separator: ",") }
        return Data((["Date,Account,Amount,Payee,Note"] + lines).joined(separator: "\n").appending("\n").utf8)
    }

    /// CSV text as records of cells: quoted cells may hold the delimiter, quotes ("") and line breaks. The delimiter
    /// is a comma unless the first line has more semicolons or tabs. Blank lines are dropped.
    static func records(_ data: Data) -> [[String]] {
        // Not UTF-8 is most likely a bank's Latin-1 export, which always decodes.
        var text = String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1) ?? ""
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r\n" }
        let delimiter = [",", ";", "\t"].map(Character.init).max { lhs, rhs in
            firstLine.filter { $0 == lhs }.count < firstLine.filter { $0 == rhs }.count
        } ?? ","
        var records: [[String]] = [], record: [String] = [], cell = "", quoted = false
        // The last character closed a quoted section, so a quote now is an escaped quote ("").
        var closed = false
        var chars = text.makeIterator()
        func endRecord() {
            record.append(cell.trimmingCharacters(in: .whitespaces))
            if record.contains(where: { !$0.isEmpty }) { records.append(record) }
            record = []
            cell = ""
        }
        while let char = chars.next() {
            if quoted {
                if char == "\"" {
                    quoted = false
                    closed = true
                    continue
                }
                cell.append(char)
            } else if char == "\"" {
                if closed { cell.append(char) }
                quoted = true
            } else if char == delimiter {
                record.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else if char == "\n" || char == "\r\n" || char == "\r" {
                endRecord()
            } else {
                cell.append(char)
            }
            closed = false
        }
        if !cell.isEmpty || !record.isEmpty { endRecord() }
        return records
    }
}

// MARK: Saved per account

extension ImportColumns {
    private struct Saved: Codable {
        let headers: [String]
        let columns: ImportColumns
    }

    private static func key(_ accountId: Int) -> String { "importColumns.\(accountId)" }

    /// The server has no place to keep a column mapping for an account (the account only has `csvMappingMode`), so
    /// the mapping stays on this device, in UserDefaults under the account id. It applies to a later file from that
    /// account with the same headers.
    static func saved(accountId: Int, headers: [String], defaults: UserDefaults = .standard) -> ImportColumns? {
        guard let data = defaults.data(forKey: key(accountId)), let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.headers == headers else { return nil }
        return saved.columns
    }

    /// Saves the mapping for the account, or forgets it when `columns` is nil.
    static func save(_ columns: ImportColumns?, headers: [String], accountId: Int, defaults: UserDefaults = .standard) {
        guard let columns, let data = try? JSONEncoder().encode(Saved(headers: headers, columns: columns)) else {
            defaults.removeObject(forKey: key(accountId))
            return
        }
        defaults.set(data, forKey: key(accountId))
    }
}

#if os(macOS)
import SwiftUI

/// The Mac import sheet (MacImport.dc.html): a 720pt form with the column mapping inline. Each popup change reads
/// the file again at once. Cancel (Escape) and the import button (Return) sit together in the footer.
extension ImportSheet {
    var macForm: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Import Statement").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("Works with CSV, OFX and QFX files from your bank.").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                macFields
                if let mapping = model.mapping { macColumns(mapping) }
                if let summary = model.summary { macSummary(summary) }
                if let message = model.error {
                    Text(message).font(.callout).foregroundStyle(Theme.negative).accessibilityIdentifier("importError")
                }
                Text(footnote).font(.caption).foregroundStyle(Theme.secondary)
            }
            .padding(24)
            Divider()
            macFooter
        }
        .frame(width: 720)
        .background(Theme.card)
    }

    private var macFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                macLabel("Into account")
                Picker("Into account", selection: $model.accountId) {
                    ForEach(accounts) { Text("\($0.displayName) · \(symbol($0.currency))").tag(Optional($0.id)) }
                }
                .labelsHidden().fixedSize()
            }
            GridRow {
                macLabel("File")
                HStack(spacing: 10) {
                    IconTile(symbol: "doc.text", tint: Theme.positive, background: Theme.positiveTint, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.file?.filename ?? "No file yet").fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        Text(model.file == nil ? "Choose one or drop it here" : macFileDetail)
                            .font(.caption).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    if model.isWorking { ProgressView().controlSize(.small) }
                    Button(model.file == nil ? "Choose File\u{2026}" : "Change File\u{2026}") { choosing = true }
                }
            }
            GridRow(alignment: .firstTextBaseline) {
                macLabel("Ending balance")
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(symbol(account?.currency)).foregroundStyle(Theme.secondary)
                        TextField("Optional", text: $model.endingBalance).textFieldStyle(.plain)
                            .accessibilityLabel("Ending balance, optional")
                    }
                    .padding(.horizontal, 8).frame(width: 160, height: 24)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.hairline))
                    Text("From the statement. Finlynq checks its own balance against it.").font(.caption).foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    private func macLabel(_ text: String) -> some View {
        Text(text).frame(width: 100, alignment: .trailing).gridColumnAlignment(.trailing)
    }

    /// "46 rows · Oct 10 to Nov 8 · CSV".
    private var macFileDetail: String {
        let type = ((model.file?.filename ?? "") as NSString).pathExtension.uppercased()
        return fileDetail.isEmpty ? type : fileDetail + " · " + type
    }

    /// "US$" for USD: the currency format without its digits, as the Add sheet shows it.
    private func symbol(_ code: String?) -> String {
        0.0.money(code ?? session.currency, cents: false).filter { !$0.isNumber && !$0.isPunctuation }
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: Columns

    private func macColumns(_ mapping: ImportColumns) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Columns").fontWeight(.semibold)
                let isDetected = mapping == model.detected
                Text(isDetected ? "Detected from the file. Change a column's meaning if it's wrong." : "Changed for this file.")
                    .foregroundStyle(Theme.secondary).lineLimit(1)
                Spacer()
                Toggle("Save for \(account?.displayName ?? "this account")", isOn: Binding {
                    model.isSaved
                } set: { remember in
                    Task { await model.apply(mapping, remember: remember, api: session.api, accountName: accountName) }
                })
                .toggleStyle(.checkbox).fixedSize()
                if let detected = model.detected, mapping != detected {
                    Button("Reset") { remap(to: detected) }.buttonStyle(.link)
                }
            }
            .font(.subheadline)
            macTable(mapping)
            HStack(spacing: 18) {
                Picker("Dates", selection: Binding { mapping.dateOrder } set: { order in remap(mapping) { $0.dateOrder = order } }) {
                    ForEach(ImportColumns.DateOrder.allCases) { Text($0.pattern).tag($0) }
                }
                .fixedSize()
                Picker("Spending is", selection: Binding { mapping.spendingIsPositive } set: { flag in
                    remap(mapping) { $0.spendingIsPositive = flag }
                }) {
                    Text("Negative amounts").tag(false)
                    Text("Positive amounts").tag(true)
                }
                .fixedSize()
                Toggle("First row is a header", isOn: Binding { mapping.hasHeader } set: { flag in remap(mapping) { $0.hasHeader = flag } })
                    .toggleStyle(.checkbox)
            }
            .font(.subheadline)
        }
    }

    private func macTable(_ mapping: ImportColumns) -> some View {
        let headers = mapping.headers(model.records)
        let rows = Array(mapping.dataRows(model.records).prefix(3))
        let width = max(120, 670 / CGFloat(max(1, headers.count)))
        return ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(headers.indices, id: \.self) { index in
                    let field = index < mapping.fields.count ? mapping.fields[index] : .skip
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\"\(headers[index])\" reads as").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                            Picker("\"\(headers[index])\" reads as", selection: Binding { field } set: { new in
                                remap(mapping) { columns in
                                    while columns.fields.count <= index { columns.fields.append(.skip) }
                                    columns.fields[index] = new
                                }
                            }) {
                                ForEach(ImportColumns.Field.allCases) { Text($0.macTitle).tag($0) }
                            }
                            .labelsHidden()
                        }
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Theme.page)
                        ForEach(rows.indices, id: \.self) { row in
                            Divider()
                            Text(index < rows[row].count ? rows[row][index] : "").font(.callout).monospacedDigit()
                                .strikethrough(field == .skip).foregroundStyle(field == .skip ? Theme.secondary : Theme.text)
                                .lineLimit(1).padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                        }
                    }
                    .frame(width: width)
                    .overlay(alignment: .trailing) { if index < headers.count - 1 { Divider() } }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
    }

    /// Reads the file again with a change to the columns, keeping them saved for the account when they were.
    private func remap(_ mapping: ImportColumns, _ change: (inout ImportColumns) -> Void) {
        var columns = mapping
        change(&columns)
        remap(to: columns)
    }

    private func remap(to columns: ImportColumns) {
        Task { await model.apply(columns, remember: model.isSaved, api: session.api, accountName: accountName) }
    }

    // MARK: Summary and footer

    private func macSummary(_ summary: ImportModel.Summary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("\(summary.importable) new transaction\(summary.importable == 1 ? "" : "s")").fontWeight(.semibold)
                if summary.duplicates > 0 {
                    Text("\(summary.duplicates) already in Finlynq will be skipped").foregroundStyle(Theme.secondary)
                }
                Button(showAll ? "Hide" : "Show") { showAll.toggle() }.buttonStyle(.link)
                Spacer()
            }
            .padding(12)
            if showAll {
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(summary.lines.enumerated()), id: \.offset) { _, line in
                            ImportLineRow(date: line.date, payee: line.payee, amount: line.amount, currency: account?.currency,
                                          note: line.isDuplicate ? "Already in Finlynq" : nil)
                                .foregroundStyle(line.isDuplicate ? Theme.secondary : Theme.text)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(height: min(220, CGFloat(summary.lines.count) * 40))
            }
        }
        .font(.subheadline)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
    }

    private var macFooter: some View {
        HStack(spacing: 10) {
            if let email {
                (Text("Or forward statements to ") + Text(email).fontWeight(.semibold)).font(.caption).foregroundStyle(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Button(copied ? "Copied" : "Copy") { copy(email) }.buttonStyle(.link).font(.caption)
                    .accessibilityLabel("Copy import email address")
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).controlSize(.large)
            Button(action: importOrClose) { Text(primaryTitle.capitalized).fontWeight(.semibold) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canImport)
                .accessibilityIdentifier("importButton")
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }
}

private extension ImportColumns.Field {
    /// The Mac board's popup labels.
    var macTitle: String {
        switch self {
        case .payee: "Payee"
        case .skip: "Don't import"
        default: title
        }
    }
}
#endif

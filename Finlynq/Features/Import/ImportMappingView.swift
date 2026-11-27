import SwiftUI

/// The column editor pushed inside the import sheet (ImportMapping, iPadImportMapping, iPadPImportMapping): what each
/// file column holds, the date order and the header row. The preview re-reads the file on the device with every
/// change. `done` gets the columns to use and whether to save them for the account, or nil for Back.
struct ImportMappingView: View {
    let model: ImportModel
    let accountName: String
    let currency: String?
    let layout: LayoutWidth
    let done: (ImportColumns?, Bool) -> Void
    @State private var draft: ImportColumns
    @State private var remember = true

    init(model: ImportModel, mapping: ImportColumns, accountName: String, currency: String?, layout: LayoutWidth,
         done: @escaping (ImportColumns?, Bool) -> Void) {
        self.model = model
        self.accountName = accountName
        self.currency = currency
        self.layout = layout
        self.done = done
        _draft = State(initialValue: mapping)
    }

    private var records: [[String]] { model.records }
    private var read: (rows: [ImportColumns.Row], unread: Int) { draft.read(records) }

    var body: some View {
        VStack(spacing: 0) {
            ImportHeader(title: "Columns") {
                Button { done(nil, false) } label: {
                    Label("Import", systemImage: "chevron.left").labelStyle(BackLabelStyle())
                }
                .font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent).buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                if layout == .wide {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            intro
                            columnsCard
                        }
                        .frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 10) {
                            optionsCard
                            previewCard
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 2)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        intro
                        columnsCard
                        optionsCard
                        previewCard
                    }
                    .padding(.horizontal, 16).padding(.bottom, 20).padding(.top, 2)
                }
            }
            footer
        }
    }

    private var intro: some View {
        Text("Pick what each column in **\(model.file?.filename ?? "the file")** holds. The preview follows your changes.")
            .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
    }

    // MARK: Columns

    private var columnsCard: some View {
        let headers = draft.headers(records)
        return VStack(spacing: 0) {
            HStack {
                Text(draft.hasHeader ? "Column in the file, first row" : "Column, first row")
                Spacer()
                Text("Holds").frame(width: pickerWidth, alignment: .leading)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.top, 12).padding(.bottom, 4)
            ForEach(headers.indices, id: \.self) { index in
                columnRow(index, header: headers[index])
                if index < headers.count - 1 { Rectangle().fill(Theme.fill).frame(height: 1) }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 4)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var pickerWidth: CGFloat { layout == .compact ? 122 : 150 }

    private func columnRow(_ index: Int, header: String) -> some View {
        let field = index < draft.fields.count ? draft.fields[index] : .skip
        let detected = model.detected.flatMap { index < $0.fields.count ? $0.fields[index] : nil } ?? .skip
        let changed = field != detected
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(header).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    if changed { Text("Changed").font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent) }
                }
                Text(sampleText(index)).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary.opacity(0.7))
                .accessibilityHidden(true)
            Menu {
                Picker(header, selection: fieldBinding(index)) {
                    ForEach(ImportColumns.Field.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                HStack {
                    Text(field.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(changed ? Theme.accent : Theme.text)
                .padding(.horizontal, 12).frame(width: pickerWidth, height: 34)
                .background(changed ? Theme.accentTint : Theme.page, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain)
            .accessibilityLabel("\(header) holds")
            .accessibilityValue(field.title)
        }
        .padding(.vertical, 9)
    }

    /// "27.99", or "4,897.70 on Nov 1" when the first row leaves the column empty.
    private func sampleText(_ index: Int) -> String {
        guard let sample = draft.sample(column: index, in: records) else { return "Empty" }
        return sample.value + (sample.date.map { " on \(reviewDay($0))" } ?? "")
    }

    private func fieldBinding(_ index: Int) -> Binding<ImportColumns.Field> {
        Binding {
            index < draft.fields.count ? draft.fields[index] : .skip
        } set: { field in
            while draft.fields.count <= index { draft.fields.append(.skip) }
            draft.fields[index] = field
        }
    }

    // MARK: Options and preview

    private var optionsCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Dates read as").font(.subheadline).foregroundStyle(Theme.text)
                Spacer()
                Picker("Dates read as", selection: $draft.dateOrder) {
                    ForEach(ImportColumns.DateOrder.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().tint(Theme.secondary)
            }
            .frame(minHeight: 50)
            Rectangle().fill(Theme.fill).frame(height: 1)
            Toggle("First row is a header", isOn: $draft.hasHeader).font(.subheadline).tint(Theme.positive.opacity(0.9))
                .frame(minHeight: 50)
        }
        .padding(.horizontal, 16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var previewCard: some View {
        let read = read
        let incoming = read.rows.filter { $0.amount > 0 }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Preview").font(.system(size: 15, weight: .bold))
                Spacer()
                Text("With these columns").font(.footnote).foregroundStyle(Theme.secondary)
            }
            .padding(.top, 12).padding(.bottom, 4)
            ForEach(ImportColumns.preview(read.rows, count: layout == .compact ? 2 : 3), id: \.self) { row in
                ImportLineRow(date: row.date, payee: row.payee, amount: row.amount, currency: currency, tintsIncome: true)
                    .foregroundStyle(Theme.text)
                    .overlay(alignment: .bottom) { Rectangle().fill(Theme.fill).frame(height: 1) }
            }
            Group {
                if read.rows.isEmpty {
                    Label(draft.isReady ? "No rows could be read" : "Pick a date column and an amount column",
                          systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
                } else if read.unread == 0 {
                    Label("All \(read.rows.count) rows read: \(read.rows.count - incoming) out, \(incoming) in", systemImage: "checkmark")
                        .foregroundStyle(Theme.positive)
                } else {
                    Label("\(read.rows.count) of \(read.rows.count + read.unread) rows read. \(read.unread) have no date or amount.",
                          systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
                }
            }
            .font(.subheadline.weight(.semibold)).padding(.vertical, 12)
            .accessibilityIdentifier("importMappingStatus")
        }
        .padding(.horizontal, 16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Footer

    private var footer: some View {
        let layoutRow = layout != .compact
        return Group {
            if layoutRow {
                HStack(spacing: 16) {
                    rememberBox
                    Spacer()
                    useButton.frame(width: 208)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    rememberBox
                    useButton
                }
            }
        }
        .padding(.horizontal, layoutRow ? 20 : 16).padding(.top, 12).padding(.bottom, 16)
        .overlay(alignment: .top) {
            if layoutRow { Rectangle().fill(Theme.fill).frame(height: 1).padding(.horizontal, 20) }
        }
    }

    private var rememberBox: some View {
        Button { remember.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: remember ? "checkmark.square.fill" : "square").font(.system(size: 20))
                    .foregroundStyle(remember ? Theme.accent : Theme.secondary)
                Text(layout == .wide ? "Use these columns for every \(accountName) import" : "Use for every \(accountName) import")
                    .font(.subheadline).foregroundStyle(Theme.text)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(remember ? .isSelected : [])
        .accessibilityIdentifier("importRemember")
    }

    private var useButton: some View {
        Button("Use these columns") { done(draft, remember) }
            .font(.system(size: 17, weight: .semibold))
            .buttonStyle(PrimaryButtonStyle(height: 50))
            .disabled(read.rows.isEmpty)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("importUseColumns")
    }
}

/// "< Import": the chevron and the title side by side, as a navigation back button draws them.
private struct BackLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 15, weight: .semibold))
            configuration.title
        }
    }
}

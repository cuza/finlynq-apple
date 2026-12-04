import SwiftUI
import UniformTypeIdentifiers

/// Import a bank statement (Import.dc.html): pick the account and a CSV, OFX or QFX file, check the preview, then
/// upload. The server books what the account's rules match; the rest waits in Review. A phone-width sheet scrolls
/// as one column; a wider one pins the button (iPadPImport) and, from `.wide`, puts the preview beside the form
/// (iPadImport). "Change mapping" pushes the column editor inside the sheet (ImportMapping). The Mac draws its
/// own form (MacImport, `macForm`).
struct ImportSheet: View {
    /// A file dropped on the window, opened as soon as the sheet appears.
    var droppedURL: URL?
    /// A file to open as soon as the sheet appears (debug screenshots).
    var sample: UploadFile?
    /// Opens the column editor at once (debug screenshots).
    var startEditing = false
    @Environment(Session.self) var session
    @Environment(\.dismiss) var dismiss
    @State var model = ImportModel()
    @State var choosing = false
    @State var showAll = false
    @State var email: String?
    @State var copied = false
    @State private var editing = false
    /// The sheet's width, nil until measured.
    @State private var width: CGFloat?
    @Environment(\.shellSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    var layout: LayoutWidth {
        #if os(iOS)
        LayoutWidth(measured: width, typeSize: typeSize, sizeClass: sizeClass)
        #else
        .wide
        #endif
    }

    static let types: [UTType] = [.commaSeparatedText] + ["ofx", "qfx"].compactMap { UTType(filenameExtension: $0) }

    var accounts: [Account] { session.accounts.filter { !$0.archived } }
    var account: Account? { accounts.first { $0.id == model.accountId } }
    var accountName: String? { account?.name ?? account?.alias }

    var body: some View {
        content
            .background(Theme.page)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            #if os(iOS)
            // The form sheet clipped the footnote and the email card; a page-height sheet shows the whole form.
            .presentationSizing(CappedPageSizing())
            #endif
            .fileImporter(isPresented: $choosing, allowedContentTypes: Self.types) { result in
                switch result {
                case .success(let url): Task { await model.pick(url: url, api: session.api, accountName: accountName) }
                case .failure(let error): model.error = error.localizedDescription
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                Task { await model.pick(url: url, api: session.api, accountName: accountName) }
                return true
            }
            .onChange(of: accounts.map(\.id), initial: true) {
                // Accounts can arrive after the sheet opens, right after launch.
                if model.accountId == nil { model.accountId = accounts.first { !$0.isInvestment }?.id ?? accounts.first?.id }
            }
            .onChange(of: model.accountId) { old, _ in
                // A CSV without an Account column was previewed for the old account, and the new one may have saved
                // columns; read the file again.
                if old != nil, let file = model.file {
                    Task { await model.pick(file, api: session.api, accountName: accountName) }
                }
            }
            .task {
                if let sample { await model.pick(sample, api: session.api, accountName: accountName) }
                if let droppedURL { await model.pick(url: droppedURL, api: session.api, accountName: accountName) }
                editing = startEditing && model.mapping != nil
                email = try? await session.api.importEmailAddress()
            }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
        macForm
        #else
        if editing, let mapping = model.mapping {
            ImportMappingView(model: model, mapping: mapping, accountName: account?.displayName ?? "",
                              currency: account?.currency, layout: layout) { columns, remember in
                withAnimation { editing = false }
                guard let columns else { return }
                Task { await model.apply(columns, remember: remember, api: session.api, accountName: accountName) }
            }
            .transition(.move(edge: .trailing))
        } else {
            form.transition(.move(edge: .leading))
        }
        #endif
    }

    private var form: some View {
        VStack(spacing: 0) {
            ImportHeader(title: "Import statement") {
                Button("Cancel") { dismiss() }.font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent)
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            ScrollView {
                if layout == .wide {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 10) { formCards }.frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 10) { previewAndError }.frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 2)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        formCards
                        previewAndError
                        if layout == .compact { footer }
                        if let email, layout == .compact { emailCard(email) }
                    }
                    .clampWidth()
                    .padding(.horizontal, 20).padding(.bottom, 28).padding(.top, 2)
                }
            }
            if layout != .compact {
                VStack(spacing: 10) { footer }
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 16)
                    .overlay(alignment: .top) { divider.padding(.horizontal, 20) }
            }
        }
    }

    /// Account, file, the columns and, beside a wide preview, the email card.
    @ViewBuilder private var formCards: some View {
        sourceCard
        Text("Works with CSV, OFX and QFX files from your bank.")
            .font(.caption).foregroundStyle(Theme.secondary).padding(.horizontal, 4).padding(.top, -4)
        if let mapping = model.mapping { columnsCard(mapping) }
        if let email, layout == .wide { emailCard(email) }
    }

    @ViewBuilder private var previewAndError: some View {
        if let summary = model.summary { previewCard(summary) }
        if let message = model.error {
            Text(message).font(.footnote).foregroundStyle(Theme.negative).padding(.horizontal, 4)
                .accessibilityIdentifier("importError")
        }
        if let email, layout == .medium { emailCard(email) }
    }

    @ViewBuilder private var footer: some View {
        primaryButton
        Text(footnote).font(.caption).foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, -4)
    }

    // MARK: Sections

    private var sourceCard: some View {
        VStack(spacing: 0) {
            Menu {
                Picker("Into account", selection: $model.accountId) {
                    ForEach(accounts) { Text($0.displayName).tag(Optional($0.id)) }
                }
            } label: {
                HStack(spacing: 12) {
                    IconTile(symbol: "building.columns", size: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Into account").font(.footnote).foregroundStyle(Theme.secondary)
                        Text(account?.displayName ?? "Choose an account").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.secondary.opacity(0.7))
                }
                .frame(minHeight: 52).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain)
            divider
            fileRow
            divider
            AdaptiveStack(spacing: 12) {
                (Text("Ending balance ") + Text("(optional)").font(.footnote)).font(.subheadline).foregroundStyle(Theme.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer()
                TextField("Optional", text: $model.endingBalance)
                    .multilineTextAlignment(.trailing).font(.subheadline.weight(.semibold)).frame(maxWidth: 120)
                    .textFieldStyle(.plain)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .accessibilityLabel("Ending balance, optional")
            }
            .frame(minHeight: 50)
        }
        .padding(.horizontal, 16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    var divider: some View { Rectangle().fill(Theme.fill).frame(height: 1) }

    private var fileRow: some View {
        AdaptiveStack(spacing: 12) {
            IconTile(symbol: "doc.text", tint: Theme.positive, background: Theme.positiveTint, size: 34)
            VStack(alignment: .leading, spacing: 0) {
                if let file = model.file {
                    Text(file.filename).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                        .lineLimit(1).truncationMode(.middle)
                    Text(fileDetail).font(.footnote).foregroundStyle(Theme.secondary)
                } else {
                    Text("No file yet").fontWeight(.semibold).foregroundStyle(Theme.text)
                }
            }
            Spacer()
            if model.isWorking { ProgressView().controlSize(.small) }
            Button(model.file == nil ? "Choose file" : "Change file") { choosing = true }
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                .padding(.horizontal, 12).frame(height: 32)
                .overlay(Capsule().strokeBorder(Theme.hairline))
                .contentShape(Capsule())
                .buttonStyle(.plain)
        }
        .frame(minHeight: 52)
    }

    /// "46 rows · Oct 10 to Nov 8".
    var fileDetail: String {
        guard let summary = model.summary else { return model.isWorking ? "Reading…" : "" }
        var parts = ["\(summary.total) row\(summary.total == 1 ? "" : "s")"]
        if let first = summary.firstDate, let last = summary.lastDate { parts.append("\(reviewDay(first)) to \(reviewDay(last))") }
        return parts.joined(separator: " · ")
    }

    // MARK: Import

    private var primaryButton: some View {
        Button(action: importOrClose) {
            Group {
                if model.isWorking && model.summary != nil { ProgressView().tint(.white) } else { Text(primaryTitle) }
            }
            .font(.system(size: 17, weight: .semibold))
        }
        .buttonStyle(PrimaryButtonStyle(height: 54, busy: model.isWorking && model.summary != nil))
        .disabled(!canImport)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("importButton")
    }

    var canImport: Bool { model.result != nil || (model.summary != nil && model.accountId != nil && !model.isWorking) }

    /// Uploads the statement, or closes the sheet once it is in.
    func importOrClose() {
        if model.result != nil { dismiss(); return }
        Task {
            if await model.upload(api: session.api) { await session.didSave() }
        }
    }

    var primaryTitle: String {
        if model.result != nil { return "Done" }
        guard let summary = model.summary else { return "Import" }
        return "Import \(summary.importable) transaction\(summary.importable == 1 ? "" : "s")"
    }

    var footnote: String {
        guard let result = model.result else { return "Rules categorize what they can. The rest goes to Review." }
        let added = result.counts?.new ?? model.summary?.importable ?? 0
        let skipped = result.counts?.skippedDuplicate ?? 0
        return "Imported \(added). " + (skipped > 0 ? "\(skipped) already in Finlynq were skipped. " : "") + "Check Review for the rest."
    }
}

// MARK: Cards

extension ImportSheet {
    /// The columns read and a way to change them when detection got them wrong.
    private func columnsCard(_ mapping: ImportColumns) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Columns").font(.system(size: 15, weight: .bold))
                Spacer()
                Button("Change mapping") { withAnimation { editing = true } }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain)
                    .accessibilityIdentifier("importChangeMapping")
            }
            .frame(height: 32)
            if !model.columns.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(model.columns, id: \.self) { name in
                        Text(name).font(.footnote.weight(.medium)).foregroundStyle(Theme.text)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.page, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            Text(columnsStatus(mapping)).font(.footnote).foregroundStyle(Theme.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// "Detected from the file, saved for Chequing" or "Changed for this file".
    func columnsStatus(_ mapping: ImportColumns) -> String {
        guard mapping.isReady else { return "Pick the date and amount columns to read this file." }
        let source = mapping == model.detected ? "Detected from the file" : "Changed for this file"
        return model.isSaved ? source + ", saved for \(account?.displayName ?? "this account")" : source
    }

    private func previewCard(_ summary: ImportModel.Summary) -> some View {
        // Collapsed: the newest new rows and the newest duplicate, so both kinds show. A wider sheet has room for 5.
        let size = layout == .compact ? 3 : 5
        let fresh = summary.lines.filter { !$0.isDuplicate }.prefix(summary.duplicates > 0 ? size - 1 : size)
        let sample = (Array(fresh) + summary.lines.filter(\.isDuplicate).prefix(1)).sorted { $0.date > $1.date }
        let lines = showAll ? summary.lines : sample
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Preview").font(.system(size: 15, weight: .bold))
                Spacer()
                if layout != .compact, !showAll, summary.total > lines.count {
                    Text("First \(lines.count) of \(summary.total) rows").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .padding(.top, 12).padding(.bottom, 4)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                ImportLineRow(date: line.date, payee: line.payee, amount: line.amount, currency: account?.currency,
                              note: line.isDuplicate ? "Already in Finlynq" : nil)
                    .foregroundStyle(line.isDuplicate ? Theme.secondary : Theme.text)
                    .overlay(alignment: .bottom) { divider }
            }
            if summary.duplicates > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "square.on.square").font(.system(size: 15)).foregroundStyle(Theme.positive)
                    (Text("\(summary.duplicates) already in Finlynq").fontWeight(.semibold) + Text(", will be skipped"))
                        .font(.system(size: 14)).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer()
                    Button(showAll ? "Hide" : "Show") { showAll.toggle() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain)
                }
                .padding(.vertical, 12)
            } else if summary.lines.count > size {
                Button(showAll ? "Show fewer" : "Show all \(summary.lines.count)") { showAll.toggle() }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).buttonStyle(.plain)
                    .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func emailCard(_ address: String) -> some View {
        AdaptiveStack(spacing: 12) {
            Image(systemName: "envelope").font(.system(size: 17)).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text("Or forward statements to").font(.footnote).foregroundStyle(Theme.secondary)
                Text(address).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button(copied ? "Copied" : "Copy") { copy(address) }
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).frame(height: 32)
                .background(Theme.accentTint, in: Capsule())
                .buttonStyle(.plain)
                .accessibilityLabel("Copy import email address")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    func copy(_ address: String) {
        #if os(iOS)
        UIPasteboard.general.string = address
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address, forType: .string)
        #endif
        copied = true
    }
}

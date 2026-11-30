import PhotosUI
import SwiftUI

/// Edit account's Logo section (AccountEditor.dc.html, MacAccountEditor.dc.html): Get logo fetches the icon from the
/// bank's website, Choose photo uploads an image from Photos or Files (the Mac: a file, or an image dropped on the
/// tile), Remove clears it. Each change saves at once through `Session.logos`, which redraws every tile.
struct LogoControls: View {
    let balance: Dashboard.Balance
    /// The editor's name field, so the letter and the heading follow it.
    let name: String
    @Environment(Session.self) private var session
    @State private var domain = ""
    @State private var busy: Busy?
    @State private var error: String?
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var importing = false

    private enum Busy { case fetch, upload, remove }

    private var accountId: Int { balance.accountId }
    private var hasLogo: Bool { session.logos.versions[accountId] != nil }
    private static let note = "Enter the bank's website, for example examplebank.com, and Get logo finds its icon. Finlynq keeps "
        + "a copy, so the app never loads it from the bank. A logo change saves right away."

    var body: some View { content }

    /// The photo and file pickers, on one row of the section (a Section takes no presentation modifiers).
    private func pickers(_ row: some View) -> some View {
        row
            .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                run(.upload) {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw WealthModel.LogoError.unreadable }
                    try await save(data)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
                run(.upload) {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    try await save(try Data(contentsOf: url))
                }
            }
    }

    #if os(macOS)
    private var content: some View {
        pickers(HStack(alignment: .top, spacing: 12) {
            AccountLogo(balance, name: name, size: 44)
                .dropDestination(for: Data.self) { items, _ in
                    guard let data = items.first else { return false }
                    run(.upload) { try await save(data) }
                    return true
                }
                .help("Drop an image here to use it as the logo")
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("Bank website", text: $domain, prompt: Text("Bank website")).labelsHidden()
                        .onSubmit(fetch)
                    Button(action: fetch) { label("Get logo", systemImage: "globe", busy: .fetch) }
                        .disabled(domain.trimmingCharacters(in: .whitespaces).isEmpty || busy != nil)
                }
                HStack(spacing: 12) {
                    Button { importing = true } label: { label("Choose image…", systemImage: nil, busy: .upload) }
                        .disabled(busy != nil)
                    if hasLogo {
                        Button(action: remove) { label("Remove", systemImage: nil, busy: .remove).foregroundStyle(Theme.negative) }
                            .buttonStyle(.plain).disabled(busy != nil)
                    }
                }
                if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.negative) }
                MacNote(Self.note)
            }
        })
    }
    #else
    private var content: some View {
        Section {
            pickers(HStack(spacing: 12) {
                AccountLogo(balance, name: name, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.isEmpty ? balance.name : name).font(.callout.weight(.semibold))
                    Text("Shown instead of the letter").font(.footnote).foregroundStyle(Theme.secondary)
                }
            })
            HStack {
                TextField("Bank website", text: $domain)
                    .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.go).onSubmit(fetch)
                Button(action: fetch) { label("Get logo", systemImage: "globe", busy: .fetch) }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Theme.accent)
                    .disabled(domain.trimmingCharacters(in: .whitespaces).isEmpty || busy != nil)
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            Menu {
                Button("Photo Library", systemImage: "photo.on.rectangle") { choosingPhoto = true }
                Button("Files", systemImage: "folder") { importing = true }
            } label: {
                label("Choose photo", systemImage: "photo", busy: .upload)
            }
            .disabled(busy != nil)
            if hasLogo {
                Button(role: .destructive, action: remove) { label("Remove logo", systemImage: "trash", busy: .remove) }
                    .foregroundStyle(Theme.negative).disabled(busy != nil)
            }
        } header: {
            Text("Logo")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let error { Text(error).foregroundStyle(Theme.negative) }
                Text(Self.note)
            }
        }
    }
    #endif

    /// A button's title with its symbol, or a spinner while that action runs.
    private func label(_ title: String, systemImage: String?, busy action: Busy) -> some View {
        HStack(spacing: 6) {
            if busy == action {
                ProgressView().controlSize(.small)
            } else if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func save(_ data: Data) async throws {
        try await WealthModel.saveLogo(data, accountId: accountId, logos: session.logos)
    }

    private func fetch() {
        guard !domain.trimmingCharacters(in: .whitespaces).isEmpty, busy == nil else { return }
        run(.fetch) { [domain] in
            try await WealthModel.fetchLogo(domain: domain, accountId: accountId, api: session.api, logos: session.logos)
        }
    }

    private func remove() {
        run(.remove) { try await session.logos.remove(accountId: accountId) }
    }

    private func run(_ action: Busy, _ work: @escaping () async throws -> Void) {
        error = nil
        busy = action
        Task {
            defer { busy = nil }
            do { try await work() } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

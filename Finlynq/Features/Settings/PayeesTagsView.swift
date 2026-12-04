import SwiftUI

/// Settings > Payees & tags on iPhone and iPad, per PayeesTags.dc.html: payees or tags with how many transactions use
/// them, groups of likely duplicates with Merge, and a menu per name (Rename, Merge with..., Move to note, Stop
/// suggesting or Remove). Alerts confirm Move to note and Remove (PayeesMoveNote, TagsRemove). After a change a notice
/// says what changed and every screen reloads. The Mac has the same page as a Settings tab (MacPayeesTagsTab).
struct PayeesTagsView: View {
    @Environment(Session.self) private var session
    @State private var kind = NameKind.payees
    @State private var lists: [NameKind: NameList] = [:]
    @State private var loadError: String?
    @State private var attempt = 0
    @State private var query = ""
    @State private var notice: String?
    @State private var actionError: String?
    @State private var dialog: NameDialog?
    @State private var confirm: NameConfirm?

    /// Rows drawn at once. Search finds the rest.
    private static let listCap = 200

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Tidy names across your transactions").font(.footnote).foregroundStyle(Theme.secondary).padding(.top, -8)
                Picker("Show", selection: $kind) {
                    ForEach(NameKind.allCases, id: \.self) { kind in
                        Text(lists[kind].map { "\(kind.title) · \($0.items.count.formatted())" } ?? kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Show")
                searchField
                if let notice { NameNotice(text: notice) { self.notice = nil } }
                if let actionError { InlineError(message: actionError) { self.actionError = nil; attempt += 1 } }
                content
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 28)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.page)
        .pushedPageTitle("Payees & tags")
        .task(id: "\(session.revision)|\(attempt)") { await load() }
        .refreshable { await load() }
        .onChange(of: kind) { query = "" }
        .sheet(item: $dialog) { dialog in
            NameDialogSheet(dialog: dialog, all: lists[dialog.kind]?.items ?? [], show: { self.dialog = $0 }, done: changed)
        }
        .alert(confirm?.title ?? "", isPresented: Binding { confirm != nil } set: { if !$0 { confirm = nil } },
               presenting: confirm) { confirm in
            Button("Cancel", role: .cancel) {}
            Button(confirm.button, role: confirm.isDestructive ? .destructive : nil) { Task { await run(confirm) } }
        } message: { Text($0.message) }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary).accessibilityHidden(true)
            TextField("Search \(kind.many)", text: $query).autocorrectionDisabled()
        }
        .font(.subheadline)
        .padding(.horizontal, 12).frame(height: 38)
        .background(Theme.fill.opacity(0.8), in: Capsule())
    }

    @ViewBuilder private var content: some View {
        if let list = lists[kind] {
            if list.locked {
                Text(NameCleanup.locked(kind)).font(.subheadline).foregroundStyle(Theme.secondary)
            } else {
                duplicates(NameCleanup.groups(list, kind: kind))
                names(NameCleanup.filter(list.items, query))
            }
        } else if let loadError {
            InlineError(message: loadError) { attempt += 1 }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        }
    }

    @ViewBuilder private func duplicates(_ groups: [[NameUsage]]) -> some View {
        if !groups.isEmpty, query.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                header("Likely duplicates", count: groups.count)
                VStack(spacing: 0) {
                    ForEach(Array(groups.prefix(30).enumerated()), id: \.offset) { index, group in
                        if index > 0 { Divider() }
                        groupRow(group)
                    }
                }
                .padding(.horizontal, 14)
                .settingsCard()
            }
        }
    }

    private func groupRow(_ group: [NameUsage]) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.map(\.name).joined(separator: ", ")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                Text(NameCleanup.transactions(NameCleanup.affected(group))).font(.footnote).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Merge") { dialog = .merge(kind, group) }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                .padding(.horizontal, 14).frame(height: 32)
                .background(Theme.accentTint, in: Capsule())
                .buttonStyle(.plain)
                .accessibilityLabel("Merge \(group.map(\.name).joined(separator: ", "))")
        }
        .padding(.vertical, 10)
    }

    private func names(_ items: [NameUsage]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header("All \(kind.many)")
            VStack(spacing: 0) {
                if items.isEmpty {
                    Text(query.isEmpty ? "No \(kind.many) yet." : "No \(kind.many) match your search.")
                        .font(.subheadline).foregroundStyle(Theme.secondary).padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(items.prefix(Self.listCap)) { item in
                    if item.id != items.first?.id { Divider() }
                    row(item)
                }
            }
            .padding(.horizontal, 14)
            .settingsCard()
            if items.count > Self.listCap {
                Text("Showing \(Self.listCap) of \(items.count.formatted()). Search to find others.")
                    .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
            }
        }
    }

    private func row(_ item: NameUsage) -> some View {
        HStack(spacing: 12) {
            if kind == .tags { IconTile(symbol: "tag", tint: Theme.secondary, background: Theme.fill, size: 30) }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(NameCleanup.usage(item)).font(.footnote).foregroundStyle(Theme.secondary)
                if let variants = item.variants, !variants.isEmpty {
                    Text("Also written \(variants.joined(separator: ", "))").font(.footnote).foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu { actions(item) } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.inactive)
                    .frame(width: 32, height: 32).background(Theme.fill.opacity(0.6), in: Circle())
                    .frame(width: 44, height: 44)
            }
            .plainMenu()
            .padding(.trailing, -6)
            .accessibilityLabel("Actions for \(item.name)")
        }
        .frame(minHeight: 56)
    }

    @ViewBuilder private func actions(_ item: NameUsage) -> some View {
        Button("Rename", systemImage: "pencil") { dialog = .rename(kind, item) }
        if (lists[kind]?.items.count ?? 0) > 1 {
            Button("Merge with…", systemImage: "arrow.triangle.merge") { dialog = .pick(kind, item) }
        }
        if kind == .payees {
            if item.count >= 1 { Button("Move to note", systemImage: "doc.text") { confirm = NameConfirm(.toNote, [item]) } }
            if item.suggestionId != nil {
                Button("Stop suggesting", systemImage: "nosign", role: .destructive) { confirm = NameConfirm(.stopSuggesting, [item]) }
            }
        } else {
            Button("Remove", systemImage: "trash", role: .destructive) { confirm = NameConfirm(.removeTags, [item]) }
        }
    }

    private func header(_ title: String, count: Int? = nil) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let count { Text(count.formatted()) }
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    // MARK: Actions

    private func load() async {
        async let payees = optionalLoad("payees") { try await session.api.nameUsage(.payees) }
        async let tags = optionalLoad("tags") { try await session.api.nameUsage(.tags) }
        let loaded = await [NameKind.payees: payees, .tags: tags]
        for (kind, list) in loaded { if let list { lists[kind] = list } }
        loadError = loaded.values.contains { $0 == nil } ? "Couldn't load your payees and tags." : nil
    }

    private func run(_ confirm: NameConfirm) async {
        do {
            notice = try await confirm.perform(session.api)
            actionError = nil
            await session.didSave()
        } catch {
            actionError = "Couldn't change \(confirm.subject). \(error.localizedDescription)"
        }
    }

    /// After a sheet saved: say what changed, then reload every screen (lists, payees on rows, rules).
    private func changed(_ message: String) {
        notice = message
        actionError = nil
        Task { await session.didSave() }
    }
}

/// The success line at the top of the page after a change, with a close button.
struct NameNotice: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.positiveBar).accessibilityHidden(true)
            Text(text).foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly).buttonStyle(.borderless)
                .foregroundStyle(Theme.secondary)
        }
        .font(.subheadline)
        .padding(12)
        .background(Theme.positiveTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

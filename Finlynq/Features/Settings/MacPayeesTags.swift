#if os(macOS)
import SwiftUI

/// The Payees & Tags tab of Mac Settings, per MacPayeesTags.dc.html: Payees or Tags, likely duplicates with Not
/// Duplicates (remembered on this Mac) and Merge..., and every name in a table. Command-click rows to pick several; the
/// buttons under the table merge, rename, move to the note or remove them. After a change a notice says what changed.
struct MacPayeesTagsTab: View {
    @Environment(Session.self) private var session
    @State private var kind = NameKind.payees
    @State private var lists: [NameKind: NameList] = [:]
    @State private var loadError: String?
    @State private var attempt = 0
    @State private var query = ""
    @State private var selection = Set<String>()
    @State private var sortOrder = [KeyPathComparator(\NameUsage.count, order: .reverse)]
    @State private var hidden = NameCleanup.hidden
    @State private var notice: String?
    @State private var editing: [NameUsage]?
    @State private var confirm: NameConfirm?
    @State private var actionError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Show", selection: $kind) {
                    ForEach(NameKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().accessibilityLabel("Show").fixedSize()
                Spacer()
                TextField("Search \(kind.many)", text: $query).textFieldStyle(.roundedBorder).frame(width: 200)
            }
            Text(NameCleanup.intro).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let notice { NameNotice(text: notice) { self.notice = nil } }
            if let actionError { Text(actionError).font(.system(size: 12)).foregroundStyle(Theme.negative) }
            content
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
        .frame(height: 560, alignment: .top)
        .task(id: "\(session.revision)|\(attempt)") { await load() }
        .onChange(of: kind) { query = ""; selection = [] }
        .sheet(isPresented: Binding { editing != nil } set: { if !$0 { editing = nil } }) {
            if let editing {
                MacNameChangeSheet(kind: kind, items: editing, all: lists[kind]?.items ?? [], done: changed)
            }
        }
        .confirmationDialog(confirm?.title ?? "", isPresented: Binding { confirm != nil } set: { if !$0 { confirm = nil } },
                            titleVisibility: .visible, presenting: confirm) { confirm in
            Button(confirm.button, role: confirm.isDestructive ? .destructive : nil) { Task { await run(confirm) } }
        } message: { Text($0.message) }
    }

    @ViewBuilder private var content: some View {
        if let list = lists[kind] {
            if list.locked {
                Text(NameCleanup.locked(kind)).foregroundStyle(Theme.secondary)
            } else {
                let groups = NameCleanup.groups(list, kind: kind, hidden: hidden)
                if !groups.isEmpty { duplicates(groups) }
                table(list.items)
            }
        } else if let loadError {
            InlineError(message: loadError) { attempt += 1 }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 40)
        }
    }

    // MARK: Likely duplicates

    private func duplicates(_ groups: [[NameUsage]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Likely duplicates").font(.system(size: 13, weight: .semibold))
                Text("\(NameCleanup.plural(groups.count, "group", "groups")) · \(NameCleanup.duplicatesHint)")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(groups.prefix(50).enumerated()), id: \.offset) { index, group in
                        if index > 0 { Divider() }
                        groupRow(group)
                    }
                }
            }
            .frame(maxHeight: 118)
            .fixedSize(horizontal: false, vertical: true)
        }
        .background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.badge))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func groupRow(_ group: [NameUsage]) -> some View {
        HStack(spacing: 6) {
            ForEach(group) { item in
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1)
                    Text(item.count.formatted()).foregroundStyle(Theme.secondary).monospacedDigit()
                }
                .font(.system(size: 12))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.badge))
            }
            Spacer(minLength: 8)
            Button("Not Duplicates") {
                hidden.insert(NameCleanup.groupID(kind, group.map(\.key)))
                NameCleanup.hidden = hidden
            }
            .buttonStyle(.borderless).foregroundStyle(Theme.text)
            Button("Merge…") { open(group) }.disabled(group.count > NameChange.maxSources)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    // MARK: Table

    private func table(_ all: [NameUsage]) -> some View {
        let rows = NameCleanup.filter(all, query).sorted(using: sortOrder)
        let selected = all.filter { selection.contains($0.key) }
        return VStack(spacing: 0) {
            Table(rows, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name) { item in
                    HStack(spacing: 6) {
                        Text(item.name)
                        if let variants = item.variants, !variants.isEmpty {
                            Text("also written \(variants.joined(separator: ", "))").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                }
                TableColumn("Transactions", value: \.count) { Text($0.count.formatted()).monospacedDigit() }
                    .width(min: 80, ideal: 110).alignment(.trailing)
                TableColumn("Last used", value: \.lastDateSort) { Text(NameCleanup.shortDate($0.lastDate) ?? "") }
                    .width(min: 70, ideal: 100)
                if kind == .payees {
                    TableColumn("Suggested", value: \.suggestedSort) { item in
                        Image(systemName: "checkmark").foregroundStyle(Theme.accent).opacity(item.suggestionId == nil ? 0 : 1)
                            .accessibilityLabel(item.suggestionId == nil ? "Not suggested" : "Suggested")
                    }
                    .width(min: 70, ideal: 90).alignment(.center)
                }
            }
            .contextMenu(forSelectionType: String.self) { keys in
                actions(all.filter { keys.contains($0.key) })
            } primaryAction: { keys in
                if keys.count == 1, let item = all.first(where: { keys.contains($0.key) }) { open([item]) }
            }
            bar(selected, total: all.count)
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.badge))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func bar(_ selected: [NameUsage], total: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(selected.count.formatted()) of \(total.formatted()) selected · ⌘-click to pick more")
                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            Spacer()
            if selected.count >= 2 {
                Button("Merge…") { open(selected) }.buttonStyle(.borderedProminent)
                    .disabled(selected.count > NameChange.maxSources)
            } else {
                Button("Merge…") {}.disabled(true)
            }
            Button("Rename…") { open(selected) }.disabled(selected.count != 1)
            HStack(spacing: 8) { actions(selected) }
        }
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.toolbar)
        .overlay(alignment: .top) { Divider() }
    }

    /// Move to Note and Remove for the picked rows, under the table and in its context menu.
    @ViewBuilder private func actions(_ items: [NameUsage]) -> some View {
        let tooMany = items.count > NameChange.maxSources
        if kind == .payees {
            Button("Move to Note…") { confirm = NameConfirm(.toNote, items) }
                .disabled(items.isEmpty || tooMany || items.contains { $0.count < 1 })
            Button("Remove from Suggestions…") { confirm = NameConfirm(.stopSuggesting, items) }
                .disabled(items.isEmpty || items.contains { $0.suggestionId == nil })
        } else {
            Button("Remove…") { confirm = NameConfirm(.removeTags, items) }.disabled(items.isEmpty || tooMany)
        }
    }

    // MARK: Actions

    private func open(_ items: [NameUsage]) {
        actionError = nil
        editing = items.sorted { $0.count > $1.count }
    }

    private func load() async {
        async let payees = optionalLoad("payees") { try await session.api.nameUsage(.payees) }
        async let tags = optionalLoad("tags") { try await session.api.nameUsage(.tags) }
        let loaded = await [NameKind.payees: payees, .tags: tags]
        for (kind, list) in loaded { if let list { lists[kind] = list } }
        loadError = loaded.values.contains { $0 == nil } ? "Couldn't load your payees and tags." : nil
        // Rows that are gone after a change can't stay picked.
        let keys = Set(lists[kind]?.items.map(\.key) ?? [])
        selection.formIntersection(keys)
    }

    private func run(_ confirm: NameConfirm) async {
        do {
            changed(try await confirm.perform(session.api))
        } catch {
            actionError = "Couldn't change \(confirm.subject). \(error.localizedDescription)"
        }
    }

    private func changed(_ message: String) {
        notice = message
        actionError = nil
        selection = []
        Task { await session.didSave() }
    }
}

extension NameUsage {
    /// Sort keys for the Mac table: names never used sort first in Last used, unsuggested first in Suggested.
    fileprivate var lastDateSort: String { lastDate ?? "" }
    fileprivate var suggestedSort: Int { suggestionId == nil ? 0 : 1 }
}

/// Merge (two or more names) or rename (one), per MacPayeesMerge.dc.html: untick names to leave them out, type the
/// name to keep, and for payees optionally add "rename on import" rules.
private struct MacNameChangeSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let kind: NameKind
    let items: [NameUsage]
    let all: [NameUsage]
    let done: (String) -> Void
    @State private var included: Set<String>
    @State private var target: String
    @State private var addRules = false
    @State private var saving = false
    @State private var error: String?

    init(kind: NameKind, items: [NameUsage], all: [NameUsage], done: @escaping (String) -> Void) {
        self.kind = kind
        self.items = items
        self.all = all
        self.done = done
        _included = State(initialValue: Set(items.map(\.key)))
        _target = State(initialValue: items.first?.name ?? "")
    }

    private var isRename: Bool { items.count == 1 }
    private var chosen: [NameUsage] { items.filter { included.contains($0.key) } }
    private var trimmed: String { target.trimmingCharacters(in: .whitespaces) }
    private var nameError: String? { NameCleanup.nameError(target, kind: kind) }
    private var canSave: Bool {
        !saving && nameError == nil && (isRename ? trimmed != items[0].name : chosen.count >= 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isRename ? "Rename \(kind.one)" : "Merge \(items.count) \(kind.many)").font(.headline)
                MacNote("Changes the \(kind.one) on your transactions. Bank statement rows keep what the bank sent.")
            }
            Form {
                if !isRename { LabeledContent("Merge these:") { checklist } }
                LabeledContent(isRename ? "New name:" : "Keep as:") {
                    VStack(alignment: .leading, spacing: 5) {
                        TextField(isRename ? "New name" : "Keep as", text: $target).labelsHidden().frame(width: 300)
                        if let nameError, !trimmed.isEmpty || !isRename {
                            Text(nameError).font(.system(size: 12)).foregroundStyle(Theme.negative)
                        }
                        if isRename, let clash = NameCleanup.clash(all, renaming: items[0], to: target) {
                            Text(NameCleanup.clashMessage(clash, kind: kind)).font(.system(size: 12)).foregroundStyle(Theme.warning)
                        }
                    }
                }
                if kind == .payees {
                    LabeledContent("") {
                        VStack(alignment: .leading, spacing: 3) {
                            Toggle("Also rename \(isRename ? "it" : "these") on future imports", isOn: $addRules)
                            MacNote("Adds a rule for each old spelling. Rules apply to rows from bank feeds and statements.")
                        }
                    }
                }
                LabeledContent("") {
                    Text("\(NameCleanup.transactions(NameCleanup.affected(chosen))) will get the \(kind.one) \"\(trimmed)\".")
                }
            }
            .formStyle(.columns)
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.negative) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saving ? "Saving…" : isRename ? "Rename" : "Merge") { Task { await save() } }
                    .keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var checklist: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                if item.id != items.first?.id { Divider() }
                HStack {
                    Toggle(item.name, isOn: Binding { included.contains(item.key) } set: { isOn in
                        if isOn { included.insert(item.key) } else { included.remove(item.key) }
                    })
                    .lineLimit(1)
                    Spacer()
                    Text(item.count.formatted()).foregroundStyle(Theme.secondary).monospacedDigit()
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
            }
        }
        .frame(width: 300)
        .background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.badge))
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            done(try await NameCleanup.merge(chosen, into: target, kind: kind, addImportRules: addRules, api: session.api))
            dismiss()
        } catch {
            self.error = "Couldn't save the change. \(error.localizedDescription)"
        }
    }
}
#endif

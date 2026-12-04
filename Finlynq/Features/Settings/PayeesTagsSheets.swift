import SwiftUI

/// A sheet over Payees & tags: merge a group (PayeesMerge.dc.html), rename one name (PayeesRename.dc.html), or pick the
/// name to merge one with ("Merge with...", which then opens the merge sheet).
enum NameDialog: Identifiable {
    case merge(NameKind, [NameUsage]), rename(NameKind, NameUsage), pick(NameKind, NameUsage)

    var kind: NameKind {
        switch self {
        case .merge(let kind, _), .rename(let kind, _), .pick(let kind, _): kind
        }
    }

    var id: String {
        switch self {
        case .merge(_, let items): "merge:" + items.map(\.key).joined(separator: "|")
        case .rename(_, let item): "rename:" + item.key
        case .pick(_, let item): "pick:" + item.key
        }
    }
}

/// Shows the dialog's sheet. `show` swaps it for another (the picker hands over to the merge sheet); `done` gets the
/// confirmation after a saved change.
struct NameDialogSheet: View {
    let dialog: NameDialog
    let all: [NameUsage]
    let show: (NameDialog?) -> Void
    let done: (String) -> Void

    var body: some View {
        NavigationStack {
            switch dialog {
            case let .merge(kind, items): NameMergeSheet(kind: kind, items: items, done: done)
            case let .rename(kind, item): NameRenameSheet(kind: kind, item: item, all: all, done: done)
            case let .pick(kind, item):
                NameMergePicker(kind: kind, item: item, all: all) { other in
                    show(.merge(kind, [item, other].sorted { $0.count > $1.count }))
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 480)
        #endif
    }
}

/// Merge: tap the name to keep or type a new one, optionally add "rename on import" rules (payees), then merge.
private struct NameMergeSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let kind: NameKind
    let items: [NameUsage]
    let done: (String) -> Void
    /// The kept name's key, or nil while the typed name is chosen.
    @State private var kept: String?
    @State private var typed = ""
    @State private var addRules = false
    @State private var saving = false
    @State private var error: String?
    @FocusState private var typing: Bool

    init(kind: NameKind, items: [NameUsage], done: @escaping (String) -> Void) {
        self.kind = kind
        self.items = items
        self.done = done
        _kept = State(initialValue: items.first?.key)
    }

    private var target: String { items.first { $0.key == kept }?.name ?? typed }
    private var nameError: String? { NameCleanup.nameError(target, kind: kind) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Keep as").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        Button { kept = item.key; typing = false } label: { choice(item) }
                        Divider()
                    }
                    HStack(spacing: 12) {
                        radio(kept == nil)
                        TextField("Or type a new name", text: $typed).focused($typing).autocorrectionDisabled()
                            .accessibilityLabel("New name")
                    }
                    .frame(minHeight: 50)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .settingsCard()
                note("Tap a name to keep it, or type a new one.")
                if kind == .payees { rulesToggle }
                summary.padding(.top, 8)
                if let error { Text(error).font(.footnote).foregroundStyle(Theme.negative).padding(.horizontal, 4) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Theme.page)
        .onChange(of: typing) { if typing { kept = nil } }
        .nameSheetBar(title: "Merge \(items.count) \(kind.many)") { dismiss() }
        .safeAreaInset(edge: .bottom) {
            Button { Task { await save() } } label: {
                Text(saving ? "Merging…" : "Merge into \(target.isEmpty ? "…" : target)").font(.headline).lineLimit(1)
            }
            .buttonStyle(PrimaryButtonStyle(busy: saving))
            .disabled(saving || nameError != nil)
            .padding(.horizontal, 20).padding(.bottom, 8)
        }
    }

    private func choice(_ item: NameUsage) -> some View {
        HStack(spacing: 12) {
            radio(kept == item.key)
            Text(item.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer()
            Text(NameCleanup.transactions(item.count)).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .frame(minHeight: 50)
        .contentShape(Rectangle())
        .accessibilityAddTraits(kept == item.key ? .isSelected : [])
    }

    private func radio(_ isOn: Bool) -> some View {
        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3)
            .foregroundStyle(isOn ? Theme.accent : Theme.secondary.opacity(0.5)).accessibilityHidden(true)
    }

    @ViewBuilder private var rulesToggle: some View {
        Toggle("Also rename these on future imports", isOn: $addRules)
            .font(.subheadline.weight(.medium)).tint(Theme.positiveBar)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .settingsCard()
            .padding(.top, 8)
        let spellings = NameCleanup.ruleSpellings(items, to: target)
        if !spellings.isEmpty {
            note("Adds an import rule for \(spellings.formatted(.list(type: .and))).")
        }
    }

    private var summary: some View {
        let changing = NameCleanup.transactions(NameCleanup.changing(items, to: target))
        return (Text("\(changing) change to \(target.isEmpty ? "…" : target).").bold() + Text(" \(NameCleanup.bankNote)"))
            .font(.subheadline).foregroundStyle(Theme.accent)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            done(try await NameCleanup.merge(items, into: target, kind: kind, addImportRules: addRules, api: session.api))
            dismiss()
        } catch {
            self.error = "Couldn't merge. \(error.localizedDescription)"
        }
    }
}

/// Rename one name. A new name that another entry already has merges the two, which a warning says.
private struct NameRenameSheet: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    let kind: NameKind
    let item: NameUsage
    let all: [NameUsage]
    let done: (String) -> Void
    @State private var name: String
    @State private var addRules = false
    @State private var saving = false
    @State private var error: String?

    init(kind: NameKind, item: NameUsage, all: [NameUsage], done: @escaping (String) -> Void) {
        self.kind = kind
        self.item = item
        self.all = all
        self.done = done
        _name = State(initialValue: item.name)
    }

    private var count: String { NameCleanup.transactions(item.count) }
    private var unchanged: Bool { name.trimmingCharacters(in: .whitespaces) == item.name }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    field("From") {
                        Text(item.name).lineLimit(1)
                        Spacer()
                        Text(count).foregroundStyle(Theme.secondary)
                    }
                    Divider()
                    field("New name") { TextField("New name", text: $name).autocorrectionDisabled() }
                }
                .font(.subheadline)
                .padding(.horizontal, 14)
                .settingsCard()
                if let clash = NameCleanup.clash(all, renaming: item, to: name) {
                    Label(NameCleanup.clashMessage(clash, kind: kind), systemImage: "arrow.triangle.merge")
                        .font(.subheadline).foregroundStyle(Theme.warning)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if let message = unchanged ? nil : NameCleanup.nameError(name, kind: kind) {
                    note(message, color: Theme.negative)
                }
                if kind == .payees {
                    Toggle("Also rename on future imports", isOn: $addRules)
                        .font(.subheadline.weight(.medium)).tint(Theme.positiveBar)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .settingsCard()
                }
                note("\(count) change to \(name.trimmingCharacters(in: .whitespaces)). \(NameCleanup.bankNote)")
                if let error { note(error, color: Theme.negative) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(Theme.page)
        .nameSheetBar(title: "Rename \(kind.one)") { dismiss() }
        .safeAreaInset(edge: .bottom) {
            Button { Task { await save() } } label: {
                Text(saving ? "Renaming…" : "Rename \(count)").font(.headline)
            }
            .buttonStyle(PrimaryButtonStyle(busy: saving))
            .disabled(saving || unchanged || NameCleanup.nameError(name, kind: kind) != nil)
            .padding(.horizontal, 20).padding(.bottom, 8)
        }
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(Theme.text).frame(width: 84, alignment: .leading)
            content()
        }
        .frame(minHeight: 50)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            done(try await NameCleanup.merge([item], into: name, kind: kind, addImportRules: addRules, api: session.api))
            dismiss()
        } catch {
            self.error = "Couldn't rename. \(error.localizedDescription)"
        }
    }
}

/// "Merge with...": the other names, searchable. Picking one opens the merge sheet with both.
private struct NameMergePicker: View {
    @Environment(\.dismiss) private var dismiss
    let kind: NameKind
    let item: NameUsage
    let all: [NameUsage]
    let pick: (NameUsage) -> Void
    @State private var query = ""

    var body: some View {
        let others = NameCleanup.filter(all.filter { $0.key != item.key }, query)
        List(others.prefix(200)) { other in
            Button { pick(other) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(other.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(NameCleanup.usage(other)).font(.footnote).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .overlay { if others.isEmpty { ContentUnavailableView.search(text: query) } }
        .searchable(text: $query, prompt: "Search \(kind.many)")
        .nameSheetBar(title: "Merge \"\(item.name)\" with") { dismiss() }
    }
}

private func note(_ text: String, color: Color = Theme.secondary) -> some View {
    Text(text).font(.footnote).foregroundStyle(color).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
}

extension View {
    /// An inline title with Cancel, as the merge and rename boards draw the sheet's bar.
    fileprivate func nameSheetBar(title: String, cancel: @escaping () -> Void) -> some View {
        navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) } }
    }
}

import SwiftUI

/// The Tags row (TransactionTags and MacTransactionTags boards): finished tags as chips with an x, then a field for the
/// tag being typed. While the field has focus the tags in use are suggested for the piece being typed, the most used
/// when nothing is typed, and a new chip close to an existing tag ("Vacations" beside "vacation") turns orange with a
/// "Use vacation" fix. The value stays one comma separated string, as the server stores it.
///
/// A tag is finished by a comma, Return, picking a suggestion or leaving the field. The tag being typed is also the
/// last tag of `tags`, so saving mid-word keeps it. The list loads on the field's first focus.
struct TagsField: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Session.self) private var session
    @Binding var tags: String
    /// The Mac inspector's smaller chips and drop-down menu.
    let compact: Bool
    let label: Text
    var labelWidth: CGFloat = 78
    var rowHeight: CGFloat = 48
    /// iOS: called when the field gains focus, so the host can scroll the suggestions above the keyboard.
    var onFocus: () -> Void = {}

    @FocusState private var focused: Bool
    /// The field's text. A computed binding that rewrote it on a comma left the field showing the old text, so the
    /// field keeps its own state and `onChange` turns commas into chips.
    @State private var input = ""
    /// The text `emit` put in the field itself, which `onChange` then leaves alone.
    @State private var written: String?
    @State private var options: [TagOption]?
    @State private var highlighted = 0

    private var all: [String] { NameSuggest.tags(in: tags) }
    /// The typed piece, while it is still the value's last tag. A change from outside drops it.
    private var draft: String { chips.count == all.count ? "" : input }
    private var chips: [String] { chips(typing: input) }

    /// The finished tags while `text` is in the field: all of them, less the last when it is the text.
    private func chips(typing text: String) -> [String] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        return !typed.isEmpty && all.last == typed ? Array(all.dropLast()) : all
    }

    private var suggestions: [TagOption] {
        focused ? NameSuggest.tags(options ?? [], typing: draft, after: chips) : []
    }

    private var near: [(typed: String, existing: TagOption)] {
        var seen: Set<String> = []
        return chips.compactMap { typed in
            guard seen.insert(typed).inserted, let existing = NameSuggest.nearDuplicate(of: typed, in: options ?? []) else { return nil }
            return (typed, existing)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            AdaptiveStack(spacing: 10) {
                label.frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
                box
            }
            .frame(minHeight: rowHeight)
            #if os(iOS)
            if !suggestions.isEmpty { list }
            #endif
            ForEach(near, id: \.typed) { warning($0.typed, $0.existing) }
            #if os(iOS)
            if focused {
                Text("Type a comma to finish a tag. With nothing typed, the list shows your most used tags.")
                    .font(.footnote).foregroundStyle(Theme.secondary).padding(.bottom, 8)
            }
            #endif
        }
        .task(id: focused) {
            guard focused, options == nil else { return }
            options = (try? await session.api.transactionTags()) ?? []
        }
        // Leaving the field finishes the tag in progress: it is already in `tags`, so it becomes a chip.
        .onChange(of: focused) { _, now in
            if now {
                #if os(iOS)
                onFocus()
                #endif
            } else if !input.isEmpty {
                written = ""
                input = ""
            }
        }
        .onChange(of: input) { old, new in
            highlighted = 0
            if new == written { written = nil } else { type(new, chipsBefore: chips(typing: old)) }
        }
    }

    private var box: some View {
        let near = Set(near.map(\.typed))
        return FlowLayout(spacing: compact ? 4 : 6) {
            ForEach(Array(chips.enumerated()), id: \.offset) { index, tag in
                chip(tag, warn: near.contains(tag)) { emit(chips.enumerated().filter { $0.offset != index }.map(\.element), draft) }
            }
            inputField
        }
        .padding(.vertical, chips.isEmpty || compact ? 0 : 8)
        .padding(compact && focused ? 4 : 0)
        .overlay {
            if compact && focused {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 2)
            }
        }
        #if os(macOS)
        .overlay(alignment: .bottomLeading) {
            if !suggestions.isEmpty { list.alignmentGuide(.bottom) { $0[.top] - 4 } }
        }
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inputField: some View {
        TextField("Tags", text: $input, prompt: Text(chips.isEmpty ? "Add tags" : ""))
            .textFieldStyle(.plain)
            .focused($focused)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #else
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard !suggestions.isEmpty else { return .ignored }
                highlighted = (highlighted + (press.key == .upArrow ? suggestions.count - 1 : 1)) % suggestions.count
                return .handled
            }
            .onKeyPress(.return) {
                // With nothing typed, Return finishes nothing rather than adding the most used tag.
                guard !draft.isEmpty, suggestions.indices.contains(highlighted) else { return .ignored }
                emit(chips + [suggestions[highlighted].tag], "")
                return .handled
            }
            #endif
            .onSubmit {
                let typed = draft.trimmingCharacters(in: .whitespaces)
                if !typed.isEmpty { emit(chips + [typed], "") }
            }
            .frame(minWidth: 60)
            .fixedSize()
            .accessibilityLabel("Tags")
    }

    private var list: some View {
        SuggestionList(
            items: suggestions.map {
                SuggestionItem(id: $0.tag, title: SuggestionItem.bold($0.tag, typed: draft), count: $0.count)
            },
            icon: "tag", nested: true, highlighted: $highlighted,
            pick: { emit(chips + [suggestions[$0].tag], "") }
        )
    }

    // MARK: Pieces

    private func chip(_ tag: String, warn: Bool, remove: @escaping () -> Void) -> some View {
        let tint = warn ? Theme.warning : compact ? Theme.accent : Theme.text
        let shape = RoundedRectangle(cornerRadius: compact ? 5 : 14, style: .continuous)
        return HStack(spacing: 4) {
            Text(tag).font(.system(size: compact ? 12 : 13, weight: .semibold)).lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: compact ? 8 : 10, weight: .bold)).foregroundStyle(tint.opacity(0.7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove tag \(tag)")
        }
        .foregroundStyle(tint)
        .padding(.horizontal, compact ? 6 : 10).frame(height: compact ? 20 : 28)
        .background(warn ? Theme.warningTint : compact ? Theme.accentTint : Theme.page, in: shape)
        .overlay { if warn { shape.strokeBorder(Theme.warning.opacity(0.5)) } }
    }

    /// "Vacations" is close to your tag "vacation" (12 transactions). [Use vacation]
    private func warning(_ typed: String, _ existing: TagOption) -> some View {
        let uses = "\(existing.count) transaction\(existing.count == 1 ? "" : "s")"
        return HStack(spacing: 8) {
            if !compact { Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
            Text("\"\(typed)\" is close to your tag \"\(existing.tag)\" (\(uses)).")
                .font(compact ? .system(size: 12) : .footnote).foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Use \(existing.tag)") { use(existing.tag, for: typed) }
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                #if os(iOS)
                .buttonStyle(.plain).foregroundStyle(Theme.warning)
                .padding(.horizontal, 12).frame(height: 30).background(Theme.card, in: Capsule())
                #else
                .controlSize(.small)
                #endif
        }
        .padding(compact ? 8 : 12)
        .background(Theme.warningTint, in: RoundedRectangle(cornerRadius: compact ? 6 : 12, style: .continuous))
        .padding(.bottom, compact ? 0 : 8)
    }

    // MARK: Editing

    /// The field's text changed: each comma finishes the tags before it.
    private func type(_ text: String, chipsBefore chips: [String]) {
        guard text.contains(",") else { return write(chips, text) }
        var parts = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let rest = parts.removeLast()
        emit(chips + parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
             String(rest.drop { $0.isWhitespace }))
    }

    /// Swaps a new tag for the existing one it is close to, once.
    private func use(_ existing: String, for typed: String) {
        emit(chips.map { $0 == typed ? existing : $0 }, draft)
    }

    /// Writes the chips back to `tags` and puts `draft` in the field.
    private func emit(_ chips: [String], _ draft: String) {
        write(chips, draft)
        if input != draft {
            written = draft
            input = draft
        }
    }

    /// Writes the chips and the typed piece to `tags`. A tag already in the field (ignoring case) is not added twice.
    private func write(_ chips: [String], _ draft: String) {
        let typed = draft.trimmingCharacters(in: .whitespaces)
        var seen: Set<String> = []
        let unique = chips.filter { seen.insert($0.lowercased()).inserted }
        tags = (typed.isEmpty ? unique : unique + [typed]).joined(separator: ", ")
    }
}

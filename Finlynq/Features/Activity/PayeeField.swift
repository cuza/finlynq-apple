import SwiftUI

/// The Payee text field with the payees the server remembers under it (AddPayee, TransactionPayee, iPadAddPayee and
/// MacAdd boards). iOS lists them in rows under the field's row; the Mac drops a menu under the field, which the
/// arrow keys and Return drive. Long-press (iOS) or right-click (Mac) a row to forget that payee.
///
/// The list loads on the field's first focus into `options`, which the host keeps, so a sheet asks once.
struct PayeeField: View {
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var text: String
    @Binding var options: [PayeeOption]?
    /// The row's caption; nil when the host draws it (the Mac Add form's grid).
    var label: Text?
    var labelWidth: CGFloat = 56
    var spacing: CGFloat = 12
    var rowHeight: CGFloat = 48
    var prompt = "Payee"
    /// iOS: the rows sit on a grey block of their own (transaction detail) instead of continuing the host's card.
    var nested = false
    var autofocus = false
    /// Mac: true while the menu is open with a row highlighted, so the host can take Return off its default button and
    /// Return picks the row instead of submitting the form.
    var menuOpen: Binding<Bool>?
    let onPick: (PayeeOption) -> Void

    @FocusState private var focused: Bool
    /// The name last picked: the list stays closed until the text changes from it.
    @State private var picked: String?
    @State private var highlighted = 0

    private var matches: [PayeeOption] { PayeeMenu.matches(options ?? [], text: text, picked: picked, focused: focused) }

    var body: some View {
        VStack(spacing: 0) {
            // The caption goes above the field at accessibility sizes, so it keeps whole words.
            AdaptiveStack(spacing: spacing) {
                if let label { label.frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading) }
                field
            }
            .frame(minHeight: label == nil ? nil : rowHeight)
            #if os(iOS)
            if !matches.isEmpty { list.transition(.opacity) }
            #endif
        }
        .task(id: focused) {
            guard focused, options == nil else { return }
            options = (try? await session.api.payees()) ?? []
        }
        .onChange(of: text) { _, _ in highlighted = 0 }
        .onChange(of: matches.isEmpty, initial: true) { _, empty in menuOpen?.wrappedValue = !empty }
        .onAppear { if autofocus { focused = true } }
    }

    private var field: some View {
        TextField("Payee", text: $text, prompt: Text(prompt))
            .focused($focused)
            #if os(iOS)
            .textFieldStyle(.plain)
            .textInputAutocapitalization(.words)
            .overlay(alignment: .trailing) {
                if focused && !text.isEmpty && label != nil {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear payee")
                }
            }
            #else
            // The Mac host picks the style: bordered in the Add form, plain in the inspector.
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard !matches.isEmpty else { return .ignored }
                highlighted = PayeeMenu.step(highlighted, upward: press.key == .upArrow, count: matches.count)
                return .handled
            }
            .onKeyPress(.return) { pickHighlighted() ? .handled : .ignored }
            // Return reaches onSubmit if the field editor takes it before onKeyPress does.
            .onSubmit { _ = pickHighlighted() }
            .onKeyPress(.escape) {
                guard !matches.isEmpty else { return .ignored }
                picked = text
                return .handled
            }
            .overlay(alignment: .bottomLeading) {
                if !matches.isEmpty {
                    list.alignmentGuide(.bottom) { $0[.top] - 4 }
                }
            }
            #endif
            .accessibilityIdentifier("payee")
    }

    private var list: some View {
        SuggestionList(
            items: matches.map { option in
                SuggestionItem(id: String(option.id), title: SuggestionItem.bold(option.name, typed: text),
                               note: session.categories.first { $0.id == option.categoryId }?.displayName,
                               count: option.count, unit: "time")
            },
            nested: nested, highlighted: $highlighted,
            footer: "Picking a payee fills the category you last used with it. Right-click one to forget it.",
            pick: { pick(matches[$0]) }, forget: { forget(matches[$0]) }
        )
    }

    #if os(macOS)
    /// Picks the highlighted row of an open menu. False when no menu is open.
    private func pickHighlighted() -> Bool {
        guard let option = PayeeMenu.returnPick(matches, highlighted: highlighted) else { return false }
        pick(option)
        return true
    }
    #endif

    private func pick(_ option: PayeeOption) {
        picked = option.name
        text = option.name
        onPick(option)
    }

    /// Drops the payee from the list now and tells the server. A failed request only means it comes back next time.
    private func forget(_ option: PayeeOption) {
        options?.removeAll { $0.id == option.id }
        Task { try? await session.api.forgetPayee(id: option.id) }
    }
}

/// The payee suggestions' rows and keys. On the Mac, while rows show, the arrows move the highlight and Return picks
/// it; the host takes Return off its default button meanwhile (`menuOpen`).
enum PayeeMenu {
    /// No rows until the field has focus, and none while the text is the name just picked.
    static func matches(_ options: [PayeeOption], text: String, picked: String?, focused: Bool) -> [PayeeOption] {
        guard focused, text != picked else { return [] }
        return NameSuggest.payees(options, matching: text)
    }

    /// The row an arrow key highlights next, wrapping around.
    static func step(_ highlighted: Int, upward: Bool, count: Int) -> Int { (highlighted + (upward ? count - 1 : 1)) % count }

    /// The row Return picks, or nil when no rows show, so Return reaches the form's default button.
    static func returnPick(_ matches: [PayeeOption], highlighted: Int) -> PayeeOption? {
        matches.indices.contains(highlighted) ? matches[highlighted] : nil
    }
}

/// One row of a suggestion list.
struct SuggestionItem: Identifiable {
    let id: String
    let title: AttributedString
    /// The payee's last category.
    var note: String?
    let count: Int
    /// "time" reads "Groceries · 42 times" on iOS; nil shows the bare count (tags).
    var unit: String?

    /// The name with the typed text in bold where it first appears.
    static func bold(_ name: String, typed: String) -> AttributedString {
        var title = AttributedString(name)
        let typed = typed.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty, let range = title.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive]) {
            title[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return title
    }
}

/// Suggestion rows: full-width rows with dividers on iOS, a drop-down menu with a highlighted row on the Mac.
struct SuggestionList: View {
    let items: [SuggestionItem]
    var icon: String?
    var nested = false
    @Binding var highlighted: Int
    /// The Mac menu's note under the rows.
    var footer: String?
    let pick: (Int) -> Void
    var forget: ((Int) -> Void)?

    var body: some View {
        #if os(iOS)
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 || !nested { Divider() }
                Button { pick(index) } label: { row(item) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if let forget {
                            Button("Forget This Payee", systemImage: "trash", role: .destructive) { forget(index) }
                        }
                    }
            }
        }
        .padding(.horizontal, nested ? 12 : 0)
        .background(nested ? Theme.page : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.bottom, nested ? 8 : 0)
        #else
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                macRow(item, selected: index == highlighted)
                    .contentShape(Rectangle())
                    .onTapGesture { pick(index) }
                    .onHover { if $0 { highlighted = index } }
                    .contextMenu {
                        if let forget { Button("Forget This Payee") { forget(index) } }
                    }
            }
            if let footer {
                Divider().padding(.horizontal, 5).padding(.vertical, 5)
                Text(footer).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.bottom, 2)
            }
        }
        .padding(5)
        .frame(minWidth: 220)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 8)
        .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    #if os(iOS)
    private func row(_ item: SuggestionItem) -> some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Theme.secondary).accessibilityHidden(true) }
            Text(item.title).font(.system(size: 15)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 8)
            Text(detail(item)).font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(1).monospacedDigit()
        }
        .frame(height: nested ? 46 : 48)
        .contentShape(Rectangle())
    }

    /// "Groceries · 42 times", or the bare count.
    private func detail(_ item: SuggestionItem) -> String {
        guard let unit = item.unit else { return String(item.count) }
        let times = "\(item.count) \(unit)\(item.count == 1 ? "" : "s")"
        return item.note.map { "\($0) \u{00B7} \(times)" } ?? times
    }
    #else
    private func macRow(_ item: SuggestionItem, selected: Bool) -> some View {
        let dim = selected ? Color.white.opacity(0.85) : Theme.secondary
        return HStack(spacing: 8) {
            Text(item.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let note = item.note { Text(note).font(.system(size: 12)).foregroundStyle(dim) }
            Text(String(item.count)).font(.system(size: 12)).monospacedDigit().foregroundStyle(dim)
                .frame(minWidth: 22, alignment: .trailing)
        }
        .foregroundStyle(selected ? .white : Theme.text)
        .padding(.horizontal, 8).frame(height: 24)
        .background(selected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
    #endif
}

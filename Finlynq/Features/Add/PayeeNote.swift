import SwiftUI

/// iPhone: "+ Payee, note" pushes the Payee and note page inside the Add sheet (AddPayee.dc.html). Transfers have no
/// payee.
struct PayeeNoteChip: View {
    @Bindable var model: AddModel
    @State private var open = false

    private var hasPayee: Bool { model.kind != .transfer }

    private var text: String {
        let parts = [hasPayee ? model.payee : "", model.note].filter { !$0.isEmpty }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return hasPayee ? "+ Payee, note" : "+ Note"
    }

    var body: some View {
        Button { open = true } label: {
            AddChip(text: text, secondary: model.payee.isEmpty && model.note.isEmpty)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("addDetails")
        .navigationDestination(isPresented: $open) { PayeeNotePage(model: model) }
    }
}

/// The payee with its suggestions on one grey card and the note on another. Done goes back to the sheet.
private struct PayeeNotePage: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AddModel

    private var hasPayee: Bool { model.kind != .transfer }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if hasPayee {
                    PayeeField(text: $model.payee, options: $model.payeeOptions, label: PayeeNoteRows.label("Payee"),
                               prompt: model.kind.payeePrompt, autofocus: true) { model.pickPayee($0, categories: session.categories) }
                        .modifier(PayeeNoteRows.Card())
                }
                PayeeNoteRows.noteRow($model.note).modifier(PayeeNoteRows.Card())
                if hasPayee {
                    Text("Picking a payee also picks the category you used with it last time, unless you already picked one.")
                        .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
                }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 20).padding(.top, 8)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.card)
        .navigationTitle(hasPayee ? "Payee and note" : "Note")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }
}

/// iPad and the invest form: payee and note rows on a grey card (iPadAdd.dc.html, iPadAddPayee.dc.html), with the
/// payee suggestions between them. Transfers have no payee.
struct PayeeNoteRows: View {
    @Environment(Session.self) private var session
    @Bindable var model: AddModel

    var body: some View {
        VStack(spacing: 0) {
            if model.kind != .transfer {
                PayeeField(text: $model.payee, options: $model.payeeOptions, label: Self.label("Payee"),
                           prompt: model.kind.payeePrompt) { model.pickPayee($0, categories: session.categories) }
                Divider()
            }
            Self.noteRow($model.note)
        }
        .font(.system(size: 15))
        .modifier(Card())
    }

    static func label(_ title: String) -> Text {
        Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
    }

    static func noteRow(_ note: Binding<String>) -> some View {
        HStack(spacing: 12) {
            label("Note").frame(width: 56, alignment: .leading)
            TextField("Note", text: note, prompt: Text("Optional")).textFieldStyle(.plain)
        }
        .frame(height: 48)
    }

    struct Card: ViewModifier {
        func body(content: Content) -> some View {
            content.padding(.horizontal, 14).background(Theme.page, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

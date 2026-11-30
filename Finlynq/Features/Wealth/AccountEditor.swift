import SwiftUI

/// Renames, regroups or archives an account with `PUT /api/accounts`, and sets its logo (AccountEditor.dc.html,
/// MacAccountEditor.dc.html). Logo changes save at once; the other fields save with Save. Import settings are changed
/// on the website.
struct EditAccountSheet: View {
    let balance: Dashboard.Balance
    let account: Account?
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var fields = WealthModel.AccountFields()
    @State private var saving = false
    @State private var error: String?

    private static let aliasNote = "The alias is used when matching transactions, for example a card's last 4 digits or a receipt label."
    private static let importsNote = "Change the import mode, CSV mapping and cash sleeves on the Finlynq website."
    private var canSave: Bool { !fields.name.trimmingCharacters(in: .whitespaces).isEmpty && !saving }

    var body: some View {
        content
            .onAppear { fields = WealthModel.accountFields(balance, account: account) }
    }

    #if os(macOS)
    private var content: some View {
        VStack(spacing: 14) {
            Text("Edit account").font(.headline)
            Form {
                LabeledContent("Logo") { LogoControls(balance: balance, name: fields.name) }
                Divider()
                TextField("Name", text: $fields.name).frame(maxWidth: 300)
                LabeledContent("Alias") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Alias", text: $fields.alias, prompt: Text("Optional")).labelsHidden().frame(width: 140)
                        MacNote("Used when matching transactions, for example a card's last 4 digits or a receipt label.")
                    }
                }
                TextField("Group", text: $fields.group).frame(maxWidth: 260)
                Toggle("Archived", isOn: $fields.archived)
                if balance.accountType == "A" { Toggle("Investment account", isOn: $fields.isInvestment) }
                LabeledContent("Currency", value: balance.currency)
                LabeledContent("Imports") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(account?.mode?.capitalized ?? "Not set")
                        MacNote(Self.importsNote)
                    }
                }
            }
            .formStyle(.columns)
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.negative) }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { Task { await save() } }.keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
    #else
    private var content: some View {
        NavigationStack {
            Form {
                LogoControls(balance: balance, name: fields.name)
                Section {
                    field("Name") { TextField("Name", text: $fields.name) }
                    field("Alias") { TextField("Optional", text: $fields.alias) }
                    field("Group") { TextField("Group", text: $fields.group) }
                    Toggle("Archived", isOn: $fields.archived)
                } footer: {
                    Text(Self.aliasNote)
                }
                if balance.accountType == "A" {
                    Section {
                        Toggle("Investment account", isOn: $fields.isInvestment)
                    } footer: {
                        Text("Investment accounts hold securities and show on Investments. "
                            + "Every transaction in one names a holding or cash.")
                    }
                }
                Section {
                    LabeledContent("Currency", value: balance.currency)
                    LabeledContent("Imports", value: account?.mode?.capitalized ?? "Not set")
                } footer: {
                    Text(Self.importsNote)
                }
                if let error { Text(error).foregroundStyle(Theme.negative) }
            }
            .formStyle(.grouped)
            .navigationTitle("Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(!canSave)
                }
            }
        }
    }

    /// A label in a fixed column with its field beside it, as AccountEditor.dc.html lines up Name, Alias and Group.
    private func field(_ label: String, @ViewBuilder _ field: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 74, alignment: .leading)
            field()
        }
    }
    #endif

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await session.api.updateAccount(WealthModel.accountUpdate(id: balance.accountId, fields))
            await session.didSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

import SwiftUI

/// "Record everything else as Uncategorized" (Rules.dc.html, MacRules.dc.html): adds the catch-all rule. The rules
/// lists hide it while such a rule exists.
struct CatchAllCard: View {
    @Environment(Session.self) private var session
    /// Called with what changed once the rule is added, before the rules reload.
    var added: (String) -> Void = { _ in }
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "tray").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.secondary)
                .frame(width: 32, height: 32).background(Theme.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Record everything else as Uncategorized").font(DetailFont.body.weight(.semibold)).foregroundStyle(Theme.text)
                Text("Adds one rule, run last, that files every new transaction no other rule matches under an Uncategorized "
                    + "category. Finlynq makes the category if you don't have one.")
                    .font(DetailFont.small).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                if let error { Text(error).font(DetailFont.small).foregroundStyle(Theme.negative) }
                #if os(iOS)
                Button { Task { await add() } } label: {
                    Text("Add catch-all rule").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(minHeight: 36).background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain).padding(.top, 8)
                #endif
            }
            #if os(macOS)
            Spacer(minLength: 12)
            Button("Add Catch-All Rule") { Task { await add() } }
            #endif
        }
        .disabled(adding)
    }

    private func add() async {
        adding = true
        defer { adding = false }
        do {
            let madeCategory = try await session.api.addCatchAllRule()
            error = nil
            added(madeCategory
                ? "Added the catch-all rule and the Uncategorized category. New transactions no other rule matches now go there."
                : "Added the catch-all rule. New transactions no other rule matches now go to Uncategorized.")
            await session.didSave()
        } catch {
            self.error = "Couldn't add the catch-all rule. \(error.localizedDescription)"
        }
    }
}

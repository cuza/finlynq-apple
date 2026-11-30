import SwiftUI

/// "Not a subscription" (BillsNotSub.dc.html, MacBills.dc.html): which found payees to list, which show Undo, and
/// which payees are marked. Payees compare trimmed and ignoring case, as the server's lookup does.
nonisolated enum NotSubscription {
    /// A marked payee: one the server lists (with its id) or one marked on this visit that the loaded list predates.
    struct Item: Identifiable, Hashable {
        let payee: String?
        let dismissalId: Int?
        var id: String { dismissalId.map(String.init) ?? "new|" + NotSubscription.key(payee ?? "") }
    }

    /// A found suggestion, and whether it was marked on this visit.
    struct Row: Identifiable {
        let suggestion: RecurringSuggestion
        let marked: Bool
        var id: String { suggestion.id }
    }

    static func key(_ payee: String) -> String { payee.trimmingCharacters(in: .whitespaces).lowercased() }

    /// The found suggestions to list, each with whether it was marked on this visit (shown with Undo). A payee marked
    /// before is left out: the server drops it from `/api/recurring`, and the fixtures don't.
    static func rows(_ suggestions: [RecurringSuggestion], dismissed: [SubscriptionDismissal], marked: Set<String>) -> [Row] {
        let saved = Set(dismissed.compactMap(\.payee).map(key))
        let markedKeys = Set(marked.map(key))
        return suggestions.compactMap { suggestion in
            let payee = key(suggestion.payee)
            if markedKeys.contains(payee) { return Row(suggestion: suggestion, marked: true) }
            return saved.contains(payee) ? nil : Row(suggestion: suggestion, marked: false)
        }
    }

    /// Every marked payee: the server's list, then those marked on this visit that it doesn't have yet.
    static func items(dismissed: [SubscriptionDismissal], marked: Set<String>) -> [Item] {
        let saved = Set(dismissed.compactMap(\.payee).map(key))
        let new = marked.filter { !saved.contains(key($0)) }.sorted()
        return dismissed.map { Item(payee: $0.payee, dismissalId: $0.id) } + new.map { Item(payee: $0, dismissalId: nil) }
    }
}

extension BillsView {
    /// Marks the payee not a subscription. Its row stays, with Undo, until the page reloads without it.
    func dismiss(_ payees: [String]) async { await store.dismiss(payees, api: session.api) }

    func undoDismiss(_ payee: String) async { await store.undoDismiss(payee, api: session.api) }

    /// Suggest again: undoes a mark, then reloads the suggestions.
    func restore(_ item: NotSubscription.Item) async -> Bool {
        await store.restore(item, api: session.api) { await session.didSave() }
    }
}

/// A found payee just marked not a subscription, with Undo (BillsNotSub.dc.html).
struct NotSubscriptionUndoRow: View {
    let payee: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: "nosign", tint: Theme.secondary, background: Theme.fill, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(payee).font(.body.weight(.semibold)).foregroundStyle(Theme.secondary).lineLimit(1)
                Text("Not a subscription. It won't be suggested again.").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 8)
            Button("Undo", action: undo).buttonStyle(.plain).font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                .accessibilityLabel("Undo, suggest \(payee) again")
        }
        .padding(.vertical, 9)
    }
}

/// "Marked not a subscription": the payees Bills no longer suggests, each with Suggest again. `restore` undoes one and
/// returns whether it worked.
struct NotSubscriptionList: View {
    let items: [NotSubscription.Item]
    let restore: (NotSubscription.Item) async -> Bool
    /// Rows restored here, hidden until Bills reloads the list.
    @State private var restored: Set<String> = []

    var body: some View {
        List {
            Section {
                ForEach(items.filter { !restored.contains($0.id) }) { item in
                    HStack {
                        Text(item.payee ?? "Locked payee").foregroundStyle(item.payee == nil ? Theme.secondary : Theme.text)
                        Spacer()
                        Button("Suggest again") {
                            Task { if await restore(item) { restored.insert(item.id) } }
                        }
                        .buttonStyle(.borderless).font(.subheadline.weight(.semibold))
                    }
                }
            } footer: {
                Text("Bills doesn't suggest these payees. Suggest one again to see it under Found in your transactions.")
            }
        }
        .navigationTitle("Not a subscription")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

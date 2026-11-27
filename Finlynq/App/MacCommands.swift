#if os(macOS)
import SwiftUI

/// What the menu bar commands do in the front window. RootView sets it with `focusedSceneValue`.
struct ShellCommandActions {
    let add: () -> Void
    let importStatement: () -> Void
    let open: (AppRoute) -> Void
    let refresh: () -> Void
    /// Command-F where the page has no search field of its own: Activity, with its search focused.
    let find: () -> Void
}

extension FocusedValues {
    @Entry var shellCommands: ShellCommandActions?
    /// Activity's CSV export, while its table is on screen.
    @Entry var exportCSV: (() -> Void)?
}

/// File > New Transaction, Import Statement and Export CSV, Edit > Find Transactions, View > Refresh, and a Go menu
/// with Command-1 to Command-9 for the sidebar pages.
struct ShellCommands: Commands {
    @FocusedValue(\.shellCommands) private var shell
    @FocusedValue(\.exportCSV) private var export

    static let pages: [(title: String, route: AppRoute)] = [
        ("Home", .home), ("Activity", .activity), ("Budget", .budget), ("Bills", .bills), ("Goals", .goals),
        ("Accounts", .accounts), ("Investments", .investments), ("Debts", .debts), ("Insights", .insights)
    ]

    var body: some Commands {
        // Replaces New Window: each window has its own sidebar place, and Command-N is the + button's shortcut.
        CommandGroup(replacing: .newItem) {
            Button("New Transaction") { shell?.add() }.keyboardShortcut("n").disabled(shell == nil)
            Button("Import Statement\u{2026}") { shell?.importStatement() }
                .keyboardShortcut("i", modifiers: [.command, .shift]).disabled(shell == nil)
        }
        CommandGroup(replacing: .importExport) {
            Button("Export CSV\u{2026}") { export?() }.keyboardShortcut("e", modifiers: [.command, .shift]).disabled(export == nil)
        }
        // A page with its own search field takes Command-F first: the window sees the key before the menu bar does.
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Find Transactions\u{2026}") { shell?.find() }.keyboardShortcut("f").disabled(shell == nil)
        }
        CommandGroup(before: .sidebar) {
            Button("Refresh") { shell?.refresh() }.keyboardShortcut("r").disabled(shell == nil)
            Divider()
        }
        CommandMenu("Go") {
            ForEach(Array(Self.pages.enumerated()), id: \.offset) { index, page in
                Button(page.title) { shell?.open(page.route) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1)))).disabled(shell == nil)
            }
        }
    }
}
#endif

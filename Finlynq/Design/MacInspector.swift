#if os(macOS)
import SwiftUI

/// A Mac page's side panel in the window's system inspector (MacActivity, MacPlan, MacInvestments, MacStatementList):
/// resizable, full height, with its own section of the toolbar, and shown or hidden by one Details toggle that every
/// page shares, as does View > Show Inspector (Control-Command-I).
/// macOS splits the toolbar at the inspector only when the inspector belongs to the window's split view; one inside
/// the detail column sits under a single toolbar strip. So the page hands its panel up and `MacInspectorHost`, on the
/// split view, shows it. The page's toolbar items then stay left of the inspector, and a page without a panel closes
/// the inspector and drops the toggle.
struct MacInspector<Panel: View>: ViewModifier {
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @ViewBuilder let panel: Panel

    func body(content: Content) -> some View {
        // The panel keeps the page's width classes: the split view above the column has none.
        let view = panel.environment(\.layoutWidth, width).environment(\.layoutColumn, column)
        content.preference(key: MacInspectorKey.self, value: MacInspectorSlot(panel: MacInspectorPanel(view: AnyView(view))))
    }
}

/// Shows the panel of the page on screen in the window's inspector. Apply it to the `NavigationSplitView`.
struct MacInspectorHost: ViewModifier {
    @AppStorage("showsInspector") private var shown = true
    @State private var panel: MacInspectorPanel?
    /// The open inspector's width, which the pages beside it count as theirs (`macInspectorRoom`). It drops to 0 only
    /// once the column has closed, so a page doesn't lose its Mac layout (and its panel) halfway through. It is the
    /// ideal width, not the measured one: a measured width fed the page's layout, which redrew the panel, which
    /// resized the column.
    @State private var room: CGFloat = 0
    private static let width: CGFloat = 320
    /// When the page on screen last gained or lost its panel.
    @State private var pageChange = Date.distantPast

    /// Whether the inspector is open on screen. It follows `wanted`, and macOS sets it when it opens or closes the
    /// column itself.
    @State private var open = false
    private var wanted: Bool { shown && panel != nil }

    func body(content: Content) -> some View {
        content
            .environment(\.macInspectorRoom, room)
            .onPreferenceChange(MacInspectorKey.self) { panel = $0.panel }
            .onChange(of: panel == nil) { pageChange = .now }
            .onChange(of: wanted, initial: true) { open = wanted }
            .inspector(isPresented: Binding(get: { open }, set: setOpen)) {
                Group { panel?.view }
                    .onAppear { room = Self.width }
                    .onDisappear { room = 0 }
                    .inspectorColumnWidth(min: 280, ideal: Self.width, max: 420)
                    // Items inside the inspector get its section of the toolbar. The copy macOS leaves while the
                    // inspector is closed does not update, so the label is fixed and it toggles rather than hides.
                    .toolbar {
                        if panel != nil {
                            if #available(macOS 26, *) { ToolbarSpacer(.flexible) }
                            ToolbarItem {
                                Toggle("Details", systemImage: "sidebar.trailing", isOn: $shown)
                                    .help("Show or hide the details (Control-Command-I)")
                            }
                        }
                    }
            }
    }
}

extension MacInspectorHost {
    /// macOS reports closing the inspector for a page without a panel a moment later, when the next page (a Budget
    /// that has loaded) may have one. A close or open that isn't near a page change is the person's (View > Show
    /// Inspector, or dragging the column shut), so it is kept. Otherwise the column goes back to what the page
    /// wants, a turn later so SwiftUI sees the change.
    private func setOpen(_ value: Bool) {
        open = value
        if panel != nil && Date.now.timeIntervalSince(pageChange) > 1 {
            shown = value
        } else if value != wanted {
            Task { @MainActor in open = wanted }
        }
    }
}

/// A page's inspector panel. Each one the page draws counts as new, so the inspector redraws with the page.
final class MacInspectorPanel: Equatable {
    let view: AnyView
    init(view: AnyView) { self.view = view }
    static func == (lhs: MacInspectorPanel, rhs: MacInspectorPanel) -> Bool { lhs === rhs }
}

/// What a page in the stack says about the inspector. The stack lists its pages bottom to top, so the last page that
/// says anything wins: a pushed page without a panel (`macInspectorPage`) hides the panel of the page under it.
struct MacInspectorSlot: Equatable {
    var panel: MacInspectorPanel?
    var isSet = true
}

private struct MacInspectorKey: PreferenceKey {
    static var defaultValue: MacInspectorSlot { MacInspectorSlot(panel: nil, isSet: false) }
    static func reduce(value: inout MacInspectorSlot, nextValue: () -> MacInspectorSlot) {
        let next = nextValue()
        if next.isSet { value = next }
    }
}

extension EnvironmentValues {
    /// The open inspector's width. The Mac designs are drawn with the inspector inside their column, so
    /// `layoutColumn` adds it back (`MacDesignWidth`).
    @Entry var macInspectorRoom: CGFloat = 0
}

extension View {
    /// Shows `panel` in the window's inspector beside this page. See `MacInspector`.
    func macInspector(@ViewBuilder _ panel: () -> some View) -> some View {
        modifier(MacInspector(panel: panel))
    }

    /// Marks a pushed page, so the page under it doesn't keep its panel in the inspector. A panel of its own stays.
    func macInspectorPage() -> some View {
        transformPreference(MacInspectorKey.self) { if !$0.isSet { $0 = MacInspectorSlot(panel: nil) } }
    }
}
#endif

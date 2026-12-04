import SwiftUI

/// A system segmented control over a list of options (Plan's Budget/Bills/Goals, Insights' periods).
struct SegmentBar<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    @Binding var selection: Value

    init(_ title: String, options: [(Value, String)], selection: Binding<Value>) {
        self.title = title
        self.options = options
        _selection = selection
    }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        }
        .pickerStyle(.segmented).labelsHidden().accessibilityLabel(title)
    }
}

/// Round-ended chip: black when active, white with a hairline otherwise (Plan.dc.html filters, Statement.dc.html ranges).
struct FilterChip: View {
    let title: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 13).padding(.vertical, 5).frame(minHeight: 30)
                .foregroundStyle(active ? Theme.page : Theme.text)
                .background(active ? Theme.text : Theme.card, in: Capsule())
                .overlay { if !active { Capsule().strokeBorder(Theme.hairline) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// White capsule in a page header: a month stepper or "+ Add bill" (Plan.dc.html, Bills.dc.html).
struct HeaderPill<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 4) { content }
            .padding(.horizontal, 4)
            .frame(height: 40)
            .background(Theme.card, in: Capsule())
    }
}

/// "‹ November ›": steps a month back or forward. Command-Option-Left and Right step it; Command-[ and ] mean Back and
/// Forward on the Mac.
struct MonthStepper: View {
    @Binding var month: Date
    var format: Date.FormatStyle = .dateTime.month(.wide)

    var body: some View {
        HeaderPill {
            Button { step(-1) } label: { chevron("chevron.left") }.accessibilityLabel("Previous month")
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Text(month.formatted(format)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                .monospacedDigit().fixedSize()
            Button { step(1) } label: { chevron("chevron.right") }.accessibilityLabel("Next month")
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        .buttonStyle(.plain)
    }

    private func chevron(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text).frame(width: 32, height: 32)
            .contentShape(Rectangle())
    }

    private func step(_ months: Int) { month = Self.step(month, by: months) }

    static func step(_ month: Date, by months: Int) -> Date {
        Calendar(identifier: .gregorian).date(byAdding: .month, value: months, to: month) ?? month
    }
}

/// The month stepper as system toolbar items: ‹ November ›.
struct MonthStepperItems: ToolbarContent {
    @Binding var month: Date
    var format: Date.FormatStyle = .dateTime.month(.wide)

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Previous month", systemImage: "chevron.left") { month = MonthStepper.step(month, by: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Text(month.formatted(format)).monospacedDigit().fixedSize()
            Button("Next month", systemImage: "chevron.right") { month = MonthStepper.step(month, by: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
    }
}

/// An inline error with a Retry button, for a source that failed while the rest of the screen loaded.
/// At least 44pt tall, so Retry is a full-size tap target.
struct InlineError: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            Text(message).foregroundStyle(Theme.secondary)
            Spacer(minLength: 4)
            Button("Retry", action: retry).buttonStyle(.borderless).foregroundStyle(Theme.accent)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

/// A pushed page's bar: its title and a trailing control.
/// Off for an embedded pane, so it doesn't replace its host's title.
struct PushedPageBar<Trailing: View>: ViewModifier {
    let enabled: Bool
    let title: String
    /// Beside the title in iPad landscape.
    var subtitle: String?
    @ViewBuilder let trailing: Trailing

    func body(content: Content) -> some View {
        if enabled {
            content
                .pushedPageTitle(title, subtitle: subtitle)
                .toolbar { ToolbarItem(placement: .primaryAction) { trailing } }
        } else {
            content
        }
    }
}

/// A pushed page's title. In iPad landscape it sits on the bar's row after the back button, with the subtitle beside
/// it, as the iPad boards draw it (iPadLoan, iPadGoal, iPadTax). The system ignores `.inlineLarge` on a page with a
/// back button and puts a large title under the bar, so there the title is a leading toolbar item over an inline bar
/// with its own title removed. Large under the bar elsewhere.
/// With a `logo` (the account page) the title row starts with it and the alias follows the title in grey: in iPad
/// landscape and on the Mac in the bar; on narrower columns the bar is inline without a title and the page draws the
/// header itself (Account.dc.html).
private struct PushedPageTitle: ViewModifier {
    @Environment(\.layoutWidth) private var width
    let title: String
    let subtitle: String?
    var alias: String?
    var logo: AnyView?
    /// The page's width. The title gets at most half of it, so the trailing buttons keep their room and a long
    /// account name or payee truncates instead of running under them.
    @State private var pageWidth: CGFloat = 0

    /// The modifiers apply in every width, with values that depend on it, so a rotation keeps the page's state.
    func body(content: Content) -> some View {
        #if os(iOS)
        let wide = width == .wide
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
            .navigationTitle(title)
            .toolbarTitleDisplayMode(wide || logo != nil ? .inline : .large)
            .toolbar(removing: wide || logo != nil ? .title : nil)
            .toolbar {
                if wide {
                    ToolbarItem(placement: .topBarLeading) {
                        // The subtitle drops out before the title truncates.
                        ViewThatFits(in: .horizontal) {
                            titleRow(subtitle: subtitle)
                            titleRow(subtitle: nil)
                        }
                        .frame(width: max(pageWidth / 2, 200), alignment: .leading)
                        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    }
                    .sharedBackgroundHidden()
                }
            }
        #else
        content
            .navigationTitle(title)
            .toolbar(removing: logo != nil ? .title : nil)
            .toolbar {
                // MacAccount.dc.html: the logo, the name and the alias in grey.
                if let logo {
                    ToolbarItem(placement: .navigation) {
                        HStack(spacing: 8) {
                            logo
                            Text.account(title, alias: alias, aliasFont: .system(size: 15)).font(.system(size: 15, weight: .bold))
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                    }
                    .sharedBackgroundHidden()
                }
            }
        #endif
    }

    private func titleRow(subtitle: String?) -> some View {
        HStack(spacing: 12) {
            logo
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text.account(title, alias: alias, aliasFont: .title2).font(.largeTitle.bold()).foregroundStyle(Theme.text)
                    .layoutPriority(1)
                if let subtitle { Text(subtitle).foregroundStyle(Theme.secondary).fixedSize() }
            }
        }
        .lineLimit(1)
    }
}

/// A sidebar page's title: in iPad landscape on one row with the toolbar buttons, as the iPad boards draw it, so no
/// empty band sits over the content. Large under the bar otherwise.
private struct RootPageTitle: ViewModifier {
    @Environment(\.layoutWidth) private var width

    func body(content: Content) -> some View {
        #if os(iOS)
        content.toolbarTitleDisplayMode(width == .wide ? .inlineLarge : .large)
        #else
        content
        #endif
    }
}

extension View {
    func rootPageTitle() -> some View { modifier(RootPageTitle()) }

    /// A pushed page's title, with `subtitle` beside it in iPad landscape. Off for an embedded pane, so it doesn't
    /// replace its host's title.
    @ViewBuilder
    func pushedPageTitle(
        _ title: String, subtitle: String? = nil, enabled: Bool = true, alias: String? = nil, logo: AnyView? = nil
    ) -> some View {
        if enabled { modifier(PushedPageTitle(title: title, subtitle: subtitle, alias: alias, logo: logo)) } else { self }
    }

    /// A page's own toolbar action (New goal, Add bill, Edit) as text on iOS, as the boards draw it, so it doesn't
    /// read as a second +. The Mac shows the title beside the symbol, as in the Mac designs.
    func pageActionLabel() -> some View {
        #if os(macOS)
        labelStyle(.titleAndIcon)
        #else
        labelStyle(.titleOnly)
        #endif
    }

    /// Pins `bar` under a pushed page's content. On iPhone the tab bar hides while the page is up, as the boards
    /// draw these pages, so the two bars don't stack and cover the content.
    func pinnedBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        #if os(iOS)
        safeAreaInset(edge: .bottom, spacing: 0, content: bar).toolbar(.hidden, for: .tabBar)
        #else
        safeAreaInset(edge: .bottom, spacing: 0, content: bar)
        #endif
    }
}

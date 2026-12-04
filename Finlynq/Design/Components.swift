import SwiftUI

/// White rounded container used for every block on a page. In dark mode a hairline keeps it apart from the page.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        // A row that can't shrink at the largest text sizes stays inside its card instead of widening every card on
        // the page past the screen.
        ClampWidth { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
            #if os(macOS)
            .shadow(color: Theme.cardShadow, radius: 1, y: 1)
            #endif
    }
}

struct SectionTitle: View {
    let title: String
    var actionTitle: String?
    var action: (() -> Void)?

    init(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        HStack {
            Text(title).font(.headline).foregroundStyle(Theme.text)
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action).font(.subheadline).foregroundStyle(Theme.accent)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// Rounded square with a symbol, for rows and cards.
struct IconTile: View {
    let symbol: String
    var tint: Color = Theme.accent
    var background: Color = Theme.accentTint
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(background, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Small pill label such as "Due soon" or "Over budget".
struct Chip: View {
    let text: String
    var tint: Color = Theme.accent
    var background: Color = Theme.accentTint

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(background, in: Capsule())
    }
}

/// Thin progress bar. `value` is a fraction; values above 1 fill the bar.
struct ProgressLine: View {
    let value: Double
    var color: Color = Theme.accent
    var height: CGFloat = 6
    /// What the percent counts, read after it: "66% used", "40% paid".
    var meaning: String?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.categoryPalette[4].opacity(0.5))
                Capsule().fill(color).frame(width: proxy.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue([value.formatted(.percent.precision(.fractionLength(0))), meaning].compactMap { $0 }.joined(separator: " "))
    }
}

/// A money amount with tabular digits. Negative amounts use the true minus sign (U+2212).
struct MoneyText: View {
    let amount: Double
    var currency: String?
    /// Shows "+" before positive amounts and colors by sign.
    var signed = false
    var cents = true

    var body: some View {
        Text(Self.format(amount, currency: currency, signed: signed, cents: cents))
            .monospacedDigit()
            .foregroundStyle(signed ? color : Theme.text)
    }

    private var color: Color {
        amount > 0 ? Theme.positive : amount < 0 ? Theme.negative : Theme.secondary
    }

    static func format(_ amount: Double, currency: String?, signed: Bool = false, cents: Bool = true) -> String {
        let text = abs(amount).money(currency, cents: cents)
        if amount < 0 { return "\u{2212}" + text }
        return signed && amount > 0 ? "+" + text : text
    }
}

/// A row's amount. A row in another currency than the display currency leads with the converted amount in whole
/// units and puts the native amount under it, as the Home and iPad boards draw it ("−₹3,593" over "US$38.26").
/// Without a rate it shows the native amount alone. Totals over such rows use `Double.total`, which adds "≈".
struct RowAmount: View {
    @Environment(Session.self) private var session
    let amount: Double
    let currency: String
    var signed = false
    var font: Font = .subheadline.weight(.semibold)
    var color: Color = Theme.text

    var body: some View {
        let lines = Self.lines(amount, currency: currency, display: session.currency, rate: session.rates[currency], signed: signed)
        if let native = lines.native {
            VStack(alignment: .trailing, spacing: 1) {
                Text(lines.main).font(font).foregroundStyle(color)
                Text(native).font(.caption).foregroundStyle(Theme.secondary)
            }
            .monospacedDigit().amountFit()
        } else {
            Text(lines.main).font(font).foregroundStyle(color).monospacedDigit().amountFit()
        }
    }

    /// The converted amount in whole units over the native amount, or the native amount alone when the row is in the
    /// display currency or has no rate. Both lines carry the amount's sign.
    static func lines(_ amount: Double, currency: String, display: String, rate: Double?, signed: Bool) -> (main: String, native: String?) {
        let native = MoneyText.format(amount, currency: currency, signed: signed)
        guard currency != display, let rate else { return (native, nil) }
        return (MoneyText.format(amount * rate, currency: display, signed: signed, cents: false), native)
    }
}

struct EmptyState: View {
    let title: String
    let message: String
    var symbol = "tray"

    var body: some View {
        ContentUnavailableView(title, systemImage: symbol, description: Text(message))
    }
}

/// The filled main button of a sheet or page (Add expense, Sign in, Approve). Disabled, it turns grey with secondary
/// text, so its label stays readable. A faded accent left white text on pale blue.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 52
    /// Keeps the accent while disabled, for a button that is busy rather than blocked (Sign in with its spinner).
    var busy = false

    func makeBody(configuration: Configuration) -> some View {
        Fill(configuration: configuration, height: height, busy: busy)
    }

    private struct Fill: View {
        let configuration: Configuration
        let height: CGFloat
        let busy: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let active = isEnabled || busy
            configuration.label
                .foregroundStyle(active ? Color.white : Theme.secondary)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(active ? Theme.accent : Theme.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.85 : 1)
        }
    }
}

/// Grey rounded search field from the designs, always visible above the list.
struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.subheadline.weight(.medium)).accessibilityHidden(true)
            TextField("Search payee, note, tag or amount", text: $text)
                .foregroundStyle(Theme.text)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityLabel("Search transactions")
                .accessibilityIdentifier("activitySearch")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Takes the width it is offered even when its content asks for more: the content is laid out at that width and an
/// unshrinkable part draws past the trailing edge, so the parents keep the screen's width.
struct ClampWidth: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: min(size.width, proposal.width ?? size.width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: proposal.height))
    }
}

/// Lays children out in rows, wrapping to the next row when one is full: chips, tags and chart legends. A child wider
/// than a row gets the row's width, so long text wraps inside it.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in zip(row.indices, row.sizes) {
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var sizes: [CGSize] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            row.sizes.append(size)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// A row that stacks its parts at accessibility text sizes, where side by side they would not fit the screen.
struct AdaptiveStack<Content: View>: View {
    var alignment: VerticalAlignment = .center
    var spacing: CGFloat?
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        // Stacked, it keeps to the leading edge even inside a centred parent.
        layout { content }.frame(maxWidth: large ? .infinity : nil, alignment: .leading)
    }
}

/// One amount on one line. At its full size beside a name; at accessibility sizes, where the row stacks, it scales
/// down to the row's width rather than splitting mid-number or running off the screen.
struct AmountFit: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let large = typeSize.isAccessibilitySize
        content.lineLimit(1).minimumScaleFactor(large ? 0.5 : 1).fixedSize(horizontal: !large, vertical: false)
    }
}

extension View {
    /// `ClampWidth` around this view: a page's column keeps the screen's width when one row can't shrink.
    func clampWidth() -> some View { ClampWidth { self } }

    /// `AmountFit`: an amount that never wraps, and shrinks only at accessibility sizes.
    func amountFit() -> some View { modifier(AmountFit()) }
}

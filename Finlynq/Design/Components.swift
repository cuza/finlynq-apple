import SwiftUI

/// White rounded container used for every block on a page. In dark mode a hairline keeps it apart from the page.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content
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

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.categoryPalette[4].opacity(0.5))
                Capsule().fill(color).frame(width: proxy.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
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
        if currency != session.currency, let rate = session.rates[currency] {
            VStack(alignment: .trailing, spacing: 1) {
                Text(MoneyText.format(amount * rate, currency: session.currency, signed: signed, cents: false))
                    .font(font).foregroundStyle(color)
                Text(abs(amount).money(currency)).font(.caption).foregroundStyle(Theme.secondary)
            }
            .monospacedDigit().lineLimit(1).fixedSize()
        } else {
            Text(MoneyText.format(amount, currency: currency, signed: signed))
                .font(font).foregroundStyle(color).monospacedDigit().lineLimit(1).fixedSize()
        }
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

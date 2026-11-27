#if os(macOS)
import SwiftUI

/// The date column: "Nov 8" fits in 48pt, which a narrow window gives to the description instead of 64.
func reviewDateWidth(_ column: CGFloat?) -> CGFloat { (column ?? .infinity) < MacDesignWidth.reviewToolbar ? 48 : 64 }

/// Toolbar popup: icon, value, optional grey detail and a chevron, 26pt high.
struct ReconcilePopup: View {
    let symbol: String
    let text: String
    var detail: String?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            Text(text).font(.system(size: 13, weight: .medium))
            if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.secondary) }
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
        }
        .foregroundStyle(Theme.text).lineLimit(1)
        .padding(.leading, 10).padding(.trailing, 8).frame(height: 26)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline))
        .contentShape(Rectangle())
    }
}

/// A card with a title row, a table header and scrolling rows (one side of MacReview.dc.html).
struct ReconcilePane<Rows: View>: View {
    @Environment(\.layoutColumn) private var column
    let title: String
    let symbol: String
    let subtitle: String
    let selected: Int
    let columns: (String, String)
    let allSelected: Bool
    let onSelectAll: (Bool) -> Void
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Theme.secondary)
                Text(title).font(.system(size: 15, weight: .bold))
                Text(subtitle).foregroundStyle(Theme.secondary).lineLimit(1)
                Spacer()
                if selected > 0 {
                    Text("\(selected) selected").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .padding(.horizontal, 16).frame(height: 48)
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack(spacing: 0) {
                Toggle("Select all", isOn: Binding(get: { allSelected }, set: { onSelectAll($0) })).toggleStyle(.checkbox).labelsHidden()
                    .frame(width: 36, alignment: .leading)
                HStack(spacing: 4) {
                    Text("Date").fontWeight(.semibold).foregroundStyle(Theme.text)
                    Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.accent)
                }
                .frame(width: reviewDateWidth(column), alignment: .leading).padding(.horizontal, 8)
                Text(columns.0).padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                Text("Amount").padding(.horizontal, 8).frame(width: 120, alignment: .trailing)
                Text(columns.1).padding(.leading, 8).frame(width: 100, alignment: .leading)
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            .padding(.horizontal, 16).frame(height: 30)
            .background(Theme.toolbar, ignoresSafeAreaEdges: [])
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.fill).frame(height: 1) }
            ScrollView {
                LazyVStack(spacing: 0) { rows }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: Theme.cardShadow, radius: 1, y: 1)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
    }
}

struct ReconcilePaneRow<Description: View>: View {
    @Environment(\.layoutColumn) private var column
    let isSelected: Bool
    let date: String
    let amount: Double
    let currency: String?
    let status: ReconcileModel.Status
    let label: String
    /// The arrow keys' row: an accent outline.
    var isCursor = false
    let onToggle: () -> Void
    @ViewBuilder let description: Description

    var body: some View {
        HStack(spacing: 0) {
            Toggle(label, isOn: Binding(get: { isSelected }, set: { _ in onToggle() })).toggleStyle(.checkbox).labelsHidden()
                .frame(width: 36, alignment: .leading)
            Text(reviewDay(date)).foregroundStyle(Theme.secondary).frame(width: reviewDateWidth(column), alignment: .leading)
                .padding(.horizontal, 8)
            description.padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
            Text(reviewMoney(amount, currency)).fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(amount > 0 ? Theme.positive : Theme.text)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 8).frame(width: 120, alignment: .trailing)
            badge.padding(.leading, 8).frame(width: 100, alignment: .leading)
        }
        .padding(.horizontal, 16).frame(minHeight: 34).padding(.vertical, 1)
        .background(isSelected ? Theme.accentTint : .clear)
        .overlay(alignment: .leading) { if isSelected { Rectangle().fill(Theme.accent).frame(width: 3) } }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.fill.opacity(0.7)).frame(height: 1) }
        .overlay { if isCursor { Rectangle().strokeBorder(Theme.accent, lineWidth: 2) } }
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
    }

    @ViewBuilder
    private var badge: some View {
        switch status {
        case .linked: ReviewBadge(text: "Linked", tint: Theme.positive, background: Theme.positiveTint)
        case .suggested: ReviewBadge(text: "Suggested", tint: Theme.accent, background: Theme.accentTint)
        case .bankOnly: ReviewBadge(text: "Bank only", tint: Theme.warning, background: Theme.warningTint)
        case .ledgerOnly: ReviewBadge(text: "Finlynq only", tint: Theme.warning, background: Theme.warningTint)
        }
    }
}
#endif

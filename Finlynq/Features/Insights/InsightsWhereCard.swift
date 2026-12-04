import SwiftUI

/// "Where it went": the period's spending by category, with each against its usual.
struct InsightsWhereCard: View {
    /// iPhone rows, the iPad landscape table, or iPad portrait rows with the share and usual under the name.
    enum Style { case phone, table, list }

    let insights: InsightsView
    let data: InsightsView.Data
    let style: Style
    @Environment(\.dynamicTypeSize) private var typeSize
    private var table: Bool { style == .table }
    /// iPad landscape's half-width card fits the four columns at the design's 15pt; the Mac's body is already 13pt.
    private var rowFont: Font {
        #if os(iOS)
        table ? .subheadline : .body
        #else
        .body
        #endif
    }
    /// "20% under usual" in 13pt fits the iPad's column on one line.
    private var usualFont: Font {
        #if os(iOS)
        .footnote
        #else
        .body
        #endif
    }
    private var usualWidth: CGFloat {
        // Wide enough for "20% under usual" at full size; at 108 some rows shrank and others didn't.
        #if os(iOS)
        table ? 122 : 96
        #else
        table ? 130 : 96
        #endif
    }

    var body: some View {
        let (rows, total) = insights.spends(data)
        Card(padding: style == .phone ? 16 : 18) {
            VStack(alignment: .leading, spacing: 10) {
                HomeCardHeader(title: "Where it went", detail: "\(total.wholeMoney(insights.currency)) \(insights.periodLabel)",
                               layout: style == .phone ? .phone : .pad)
                if rows.isEmpty {
                    Text("No spending in this period.").font(.subheadline).foregroundStyle(Theme.secondary)
                } else {
                    CategoryBar(segments: rows.map { .init(id: $0.id, label: $0.name, amount: $0.amount, color: $0.color) },
                                total: total, height: 12, currency: insights.currency)
                    if table {
                        HStack {
                            Text("Category").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 20)
                            Text("Share").frame(width: 48, alignment: .trailing)
                            Text("Vs usual").frame(width: usualWidth, alignment: .trailing)
                            Text("Spent").frame(width: 84, alignment: .trailing)
                        }
                        // The rows' chevron and its spacing.
                        .padding(.trailing, 20)
                        .font(.subheadline).foregroundStyle(Theme.secondary).padding(.top, 6)
                        Divider()
                    }
                    DividedRows(items: rows) { row in self.row(row, total: total) }
                }
            }
        }
    }

    /// A row opens its category's spending in the period, and "N more" opens the income statement.
    private func row(_ row: InsightsView.Spend, total: Double) -> some View {
        let color = row.change.map { abs($0) < 0.05 ? Theme.secondary : $0 > 0 ? Theme.warning : Theme.positive } ?? Theme.secondary
        return NavigationLink(value: insights.route(row)) {
            HStack(spacing: 10) {
                // The column rows have no room for a name at accessibility sizes; the list stacks it over the amount.
                if style == .list || typeSize.isAccessibilitySize {
                    listLine(row, total: total, color: color)
                } else {
                    columns(row, total: total, color: color)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .frame(width: 10)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// "Health & Personal Care / 17% of spending · 140% over usual", the amount on the right (iPadPInsights.dc.html).

    private func listLine(_ row: InsightsView.Spend, total: Double, color: Color) -> some View {
        let share = Text(((total > 0 ? row.amount / total : 0)).formatted(.percent.precision(.fractionLength(0))) + " of spending")
        let usual = row.change.map { Text(" \u{00B7} ") + Text(StatementModel.usualLabel($0)).foregroundStyle(color) } ?? Text("")
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3).fill(row.color).frame(width: 12, height: 12)
            AdaptiveStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(2)
                    Text("\(share)\(usual)").font(.subheadline).foregroundStyle(Theme.secondary)
                        .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.amount.wholeMoney(insights.currency)).font(.body.weight(.bold)).foregroundStyle(Theme.text)
                    .monospacedDigit().amountFit()
            }
        }
        .padding(.vertical, 9)
    }

    private func columns(_ row: InsightsView.Spend, total: Double, color: Color) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(row.color).frame(width: 10, height: 10)
            Text(row.name).foregroundStyle(Theme.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if table {
                Text((row.amount / total).formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(Theme.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
            Text(row.change.map(StatementModel.usualLabel) ?? "").font(table ? usualFont : .caption.weight(.medium)).foregroundStyle(color)
                .multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: usualWidth, alignment: .trailing)
            Text(row.amount.wholeMoney(insights.currency)).fontWeight(.bold).foregroundStyle(Theme.text)
                .frame(minWidth: table ? 84 : 70, alignment: .trailing).fixedSize()
        }
        .font(rowFont).monospacedDigit()
        .padding(.vertical, table ? 11 : 8)
    }
}

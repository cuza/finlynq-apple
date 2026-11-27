import SwiftUI

/// One total in a row of them. On the Mac the label and detail share a line over the figure. On iOS the label, figure
/// and detail stack, at 15, 26 and 13pt (iPadStatement.dc.html, iPadNetWorth.dc.html).
struct MacKPI: View {
    let label: String
    let value: String
    var color = Theme.text
    var detail: String?

    var body: some View {
        #if os(macOS)
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(label).fontWeight(.medium).foregroundStyle(Theme.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    // Shrinks a little before it cuts off ("₹180,147 a month" beside Expenses).
                    if let detail { Text(detail).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8) }
                }
                Text(value).font(.system(size: 22, weight: .bold)).foregroundStyle(color).monospacedDigit().lineLimit(1)
            }
        }
        #else
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
                // A fixed line height, so a figure scaled down to fit doesn't make its tile shorter than the others.
                Text(value).font(.system(size: 26, weight: .bold)).foregroundStyle(color).monospacedDigit()
                    .minimumScaleFactor(0.6).frame(height: 32)
                Text(detail ?? " ").font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit()
            }
            .lineLimit(1)
            .padding(.horizontal, 2)
        }
        .accessibilityElement(children: .combine)
        #endif
    }
}

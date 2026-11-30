import SwiftUI

/// "Use 3-month average  ₹402" in an accent tint, under a category's budget. `small` is the Mac inspector's size.
/// `detail` goes under the title ("November only, instead of the rule").
struct UseAverageButton: View {
    let average: Double
    let currency: String
    let small: Bool
    var detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Use 3-month average")
                    if let detail { Text(detail).font(.footnote.weight(.regular)) }
                }
                Spacer()
                Text(average.wholeMoney(currency)).monospacedDigit()
            }
            .font(small ? .body.weight(.medium) : .body.weight(.semibold)).foregroundStyle(Theme.accent)
            .padding(.horizontal, small ? 12 : 16)
            .padding(.vertical, detail == nil ? 0 : 8)
            .frame(minHeight: small ? 30 : 44)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: small ? 8 : 14, style: .continuous))
            .overlay {
                if small { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }
}

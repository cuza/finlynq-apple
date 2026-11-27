import SwiftUI

/// "Use 3-month average  ₹402" in an accent tint, under a category's budget. `small` is the Mac inspector's size.
struct UseAverageButton: View {
    let average: Double
    let currency: String
    let small: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text("Use 3-month average")
                Spacer()
                Text(average.wholeMoney(currency)).monospacedDigit()
            }
            .font(small ? .body.weight(.medium) : .body.weight(.semibold)).foregroundStyle(Theme.accent)
            .padding(.horizontal, small ? 12 : 16)
            .frame(height: small ? 30 : 44)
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

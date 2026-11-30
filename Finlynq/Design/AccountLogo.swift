import SwiftUI

/// An account's tile: its logo from `Session.logos`, framed as the web frames it, or the first letter of its name on
/// the colour its type uses (Wealth.dc.html). Every screen that shows an account's tile uses this view.
struct AccountLogo: View {
    let id: Int
    let name: String
    var tint: Color = Theme.accent
    var size: CGFloat = 36
    /// Optional: macOS builds table cells outside the view tree (for accessibility and offscreen rows), where the
    /// environment has no session. A required read crashes there (see `CategoryPill`); without one the tile shows the letter.
    @Environment(Session.self) private var session: Session?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * (size < 20 ? 0.24 : 0.28), style: .continuous)
        Group {
            if let logo = session?.logos.logo(for: id) {
                let bleed = logo.frame == .bleed
                Image(decorative: logo.image, scale: 1).resizable().interpolation(.high)
                    .aspectRatio(contentMode: bleed ? .fill : .fit)
                    .padding(bleed ? 0 : size * 0.08)
                    .frame(width: size, height: size)
                    .background(Self.background(logo.frame))
                    .clipShape(shape)
                    .overlay { if !bleed { shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 1) } }
            } else {
                Text(LogoImage.letter(name))
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: size, height: size)
                    .background(tint.opacity(0.14), in: shape)
            }
        }
        .accessibilityHidden(true)
    }

    private static func background(_ frame: LogoImage.Frame) -> Color {
        switch frame {
        case .bleed, .light: .white
        case .dark: Color(white: 0.1)
        case .fill(let red, let green, let blue): Color(red: red, green: green, blue: blue)
        }
    }

    /// The letter tile's colour, as the account icons had it: purple for investments, orange for loans and mortgages,
    /// green for savings, blue for cards and other bank accounts.
    static func tint(name: String, group: String, isLiability: Bool, isInvestment: Bool) -> Color {
        let text = "\(name) \(group)".lowercased()
        if isInvestment && !isLiability { return Theme.invest }
        if isLiability { return text.contains("loan") || text.contains("mortgage") ? Theme.warning : Theme.accent }
        return text.contains("saving") ? Theme.positive : Theme.accent
    }
}

extension AccountLogo {
    init(_ balance: Dashboard.Balance, name: String? = nil, size: CGFloat = 36) {
        self.init(id: balance.accountId, name: name ?? balance.name, size: size)
        tint = Self.tint(name: balance.name, group: balance.accountGroup, isLiability: balance.isLiability,
                         isInvestment: balance.isInvestment)
    }

    init(_ account: Account, size: CGFloat = 36) {
        self.init(id: account.id, name: account.displayName, size: size)
        tint = Self.tint(name: account.displayName, group: account.group, isLiability: account.type == "L",
                         isInvestment: account.isInvestment)
    }

    /// A transaction's account, for table cells.
    init?(_ transaction: Transaction, accounts: [Account], size: CGFloat = 16) {
        guard let id = transaction.accountId else { return nil }
        if let account = accounts.first(where: { $0.id == id }) {
            self.init(account, size: size)
        } else {
            self.init(id: id, name: transaction.account, size: size)
        }
    }
}

/// A transaction table's Account cell: the account's 16pt logo and its name in grey.
struct AccountCell: View {
    let transaction: Transaction
    /// Optional, as in `AccountLogo`: this is a table cell.
    @Environment(Session.self) private var session: Session?

    var body: some View {
        HStack(spacing: 6) {
            if let logo = AccountLogo(transaction, accounts: session?.accounts ?? []) { logo }
            Text(transaction.account).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

extension Text {
    /// "Chequing (4821)": the name, then the alias in grey at `aliasFont`, as the web lists accounts. The alias is
    /// usually an account number used to match imports, so it never replaces the name.
    static func account(_ name: String, alias: String?, aliasFont: Font) -> Text {
        let alias = alias?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !alias.isEmpty, alias != name else { return Text(name) }
        return Text(name) + Text(" (\(alias))").font(aliasFont).fontWeight(.regular).foregroundStyle(Theme.secondary)
    }
}

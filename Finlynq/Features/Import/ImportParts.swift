import SwiftUI

/// The iOS import sheet's top bar: the grabber, a leading button and the centered title.
struct ImportHeader<Leading: View>: View {
    let title: String
    @ViewBuilder let leading: Leading

    var body: some View {
        VStack(spacing: 10) {
            Capsule().fill(Theme.hairline).frame(width: 40, height: 5).accessibilityHidden(true)
            ZStack {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    leading
                    Spacer()
                }
            }
            .frame(height: 32)
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 10)
    }
}

/// One previewed transaction: "Nov 8 · AMZN Mktp CA · −US$27.99", with an optional note under the payee.
struct ImportLineRow: View {
    let date: String
    let payee: String
    let amount: Double
    let currency: String?
    var note: String?
    /// Money in shows green, as in the column editor's preview.
    var tintsIncome = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Date, description and amount on their own lines at accessibility sizes.
        AdaptiveStack(spacing: 12) {
            Text(reviewDay(date)).font(.footnote).foregroundStyle(Theme.secondary)
                .frame(width: typeSize.isAccessibilitySize ? nil : 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(payee.isEmpty ? "No description" : payee).font(.subheadline.weight(.semibold)).lineLimit(1)
                if let note { Text(note).font(.caption).foregroundStyle(Theme.secondary) }
            }
            Spacer()
            Text(reviewMoney(amount, currency)).font(.subheadline.weight(.semibold)).monospacedDigit().amountFit()
                .foregroundStyle(tintsIncome && amount > 0 ? AnyShapeStyle(Theme.positive) : AnyShapeStyle(.primary))
        }
        .padding(.vertical, 9)
    }
}

/// A page sheet capped at `width` by `height`. Import caps it in portrait only (iPadPImport): there a page sheet is
/// as wide as the screen, which left the two-column layout mostly empty, and landscape keeps the page width
/// (iPadImport). Add caps it in both, so the form doesn't float in a sheet twice its size. An iPhone ignores sizing.
struct CappedPageSizing: PresentationSizing {
    var width: CGFloat = 620
    var height: CGFloat = 1000
    var portraitOnly = true

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        let page = PagePresentationSizing.page.proposedSize(for: root, context: context)
        guard let pageWidth = page.width, let pageHeight = page.height, !portraitOnly || pageWidth < pageHeight else { return page }
        return ProposedViewSize(width: min(pageWidth, width), height: min(pageHeight, height))
    }
}

extension View {
    /// Mac: dropping a statement file on the screen opens the import sheet with it.
    func importsDroppedStatements() -> some View { modifier(StatementDrop()) }
}

private struct StatementDrop: ViewModifier {
    @State private var dropped: DroppedFile?

    private struct DroppedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                dropped = DroppedFile(url: url)
                return true
            }
            .sheet(item: $dropped) { ImportSheet(droppedURL: $0.url) }
        #else
        content
        #endif
    }
}

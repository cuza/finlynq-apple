import SwiftUI

extension Double {
    /// The currency's own decimals (2 for USD, 0 for JPY, 3 for KWD). `cents: false` rounds to whole units, as in
    /// sidebar balances.
    func money(_ currency: String?, cents: Bool = true) -> String {
        let style = FloatingPointFormatStyle<Double>.Currency(code: currency ?? "USD")
        return formatted(cents ? style : style.precision(.fractionLength(0)))
    }

    /// Short form for chart axes and tiles, e.g. "$12.3K". Negatives use U+2212 like every other amount.
    func compactMoney(_ currency: String?) -> String {
        let text = abs(self).formatted(.currency(code: currency ?? "USD").notation(.compactName).precision(.significantDigits(1...3)))
        return self < 0 && text.contains(where: { $0.isNumber && $0 != "0" }) ? "\u{2212}" + text : text
    }

    /// A total in `currency` over amounts in `sources` (the rows' currencies). The one rule for a converted total next
    /// to native amounts: when any source is in another currency, a non-zero total starts with "≈", so the reader knows
    /// the rows beside it, each in its own currency, are converted before they add up to it. Negatives use U+2212.
    func total(_ currency: String, over sources: [String], signed: Bool = false, cents: Bool = false) -> String {
        let text = MoneyText.format(self, currency: currency, signed: signed, cents: cents)
        return self != 0 && sources.contains { $0 != currency } ? "\u{2248}" + text : text
    }

    var percent: String {
        (self / 100).formatted(.percent.precision(.fractionLength(1)))
    }
}

extension Color {
    static func gain(_ value: Double) -> Color {
        value > 0 ? .green : value < 0 ? .red : .secondary
    }
}

nonisolated enum APIDate {
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func parse(_ text: String) -> Date? { day.date(from: String(text.prefix(10))) }
    static func string(_ date: Date) -> String { day.string(from: date) }
}

/// Full-screen loading, error and content states for a screen whose main source is required.
struct LoadState<Value, Content: View>: View {
    let value: Value?
    let error: String?
    let retry: () -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if let value {
            content(value)
        } else if let error {
            ContentUnavailableView {
                Label("Couldn't load", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Try again", action: retry)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Loads data for a screen and shows a spinner, an error with a retry button, or the content.
struct Loader<T, Content: View>: View {
    let load: () async throws -> T
    @ViewBuilder let content: (T) -> Content

    @State private var value: T?
    @State private var error: String?

    var body: some View {
        LoadState(value: value, error: error, retry: { Task { await run() } }, content: content)
            .task { await run() }
            .refreshable { await run() }
    }

    private func run() async {
        do {
            value = try await load()
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

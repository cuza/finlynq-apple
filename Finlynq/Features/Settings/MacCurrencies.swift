import SwiftUI

/// The rate line beside a currency, such as "1 CAD = 0.72 USD", or the other way round when inverted.
enum RateText {
    /// `rate` turns one `code` into the display currency.
    static func line(code: String, display: String, rate: Double, inverted: Bool) -> String {
        guard rate > 0 else { return "" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))
        return inverted
            ? "1 \(display) = \((1 / rate).formatted(format)) \(code)"
            : "1 \(code) = \(rate.formatted(format)) \(display)"
    }
}

#if os(macOS)
/// "Currencies you use" with add and remove, each with its rate to the display currency, and "Show exchange rates"
/// (MacSettings.dc.html). The shared demo is read-only.
struct MacCurrencies: View {
    @Environment(Session.self) private var session
    @State private var store = CurrencyStore()
    @State private var selected: String?
    @State private var removing: String?
    @State private var attempt = 0

    var body: some View {
        LabeledContent("Currencies you use:") {
            VStack(alignment: .leading, spacing: 5) {
                if let codes = store.codes {
                    list(codes)
                } else if store.failed {
                    InlineError(message: "Couldn't load your currencies.") { attempt += 1 }.frame(width: 300)
                } else {
                    ProgressView().controlSize(.small)
                }
                if let error = store.error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.negative) }
            }
        }
        LabeledContent("Show exchange rates:") {
            VStack(alignment: .leading, spacing: 5) {
                let shown = Binding { store.inverted ?? false } set: { value in
                    Task { await store.setInverted(value, api: session.api, isDemo: session.isDemo) }
                }
                Picker("Show exchange rates", selection: shown) {
                    Text("As quoted").tag(false)
                    Text("Inverted").tag(true)
                }
                .labelsHidden().fixedSize().frame(width: 200, alignment: .leading)
                .disabled(store.inverted == nil || session.isDemo)
                MacNote("Custom rates are on the web.")
            }
        }
        .task(id: "\(session.revision)|\(attempt)") { await store.load(session.api, display: session.currency) }
        .confirmationDialog("Stop using \(removing ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } },
                            titleVisibility: .visible) {
            Button("Remove \(removing ?? "")", role: .destructive) {
                if let code = removing { Task { await remove(code) } }
            }
        } message: {
            Text("Accounts in it keep their amounts. It just leaves this list.")
        }
    }

    private func list(_ codes: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(codes, id: \.self) { code in
                HStack {
                    Text("\(code) \(Text(CurrencyList.name(code)).foregroundStyle(Theme.secondary))")
                    Spacer()
                    Text(code == session.currency ? "Display" : store.rates[code].map {
                        RateText.line(code: code, display: session.currency, rate: $0, inverted: store.inverted ?? false)
                    } ?? "")
                    .foregroundStyle(Theme.secondary)
                }
                .frame(height: 26).padding(.horizontal, 10)
                .background(selected == code ? Theme.accentTint : .clear)
                .contentShape(Rectangle())
                .onTapGesture { selected = code }
                .accessibilityAddTraits(selected == code ? [.isButton, .isSelected] : .isButton)
                Divider()
            }
            HStack(spacing: 0) {
                Menu {
                    ForEach(store.addable, id: \.self) { code in
                        Button("\(code), \(CurrencyList.name(code))") { Task { await add(code) } }
                    }
                } label: {
                    Image(systemName: "plus").frame(width: 26, height: 22)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Add currency")
                Divider().frame(height: 22)
                Button { removing = selected } label: { Image(systemName: "minus").frame(width: 26, height: 22) }
                    .buttonStyle(.borderless)
                    .disabled(!store.canRemove(selected, display: session.currency))
                    .accessibilityLabel("Remove currency")
                Divider().frame(height: 22)
                Spacer()
            }
            .background(Theme.toolbar)
            .disabled(session.isDemo)
        }
        .frame(width: 300)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.badge))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func add(_ code: String) async {
        if await store.add(code, api: session.api, display: session.currency, isDemo: session.isDemo) { selected = nil }
    }

    private func remove(_ code: String) async {
        if await store.remove(code, api: session.api, display: session.currency, isDemo: session.isDemo) { selected = nil }
    }
}
#endif

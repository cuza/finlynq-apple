#if os(macOS)
import SwiftUI

/// The Invest kind of the Mac Add form (MacAddInvest.dc.html): an Action popup in place of the iPhone's operation
/// pills, the accounts, the holding, shares, price and fees or an amount, and the total. No payee: the account says
/// where it happened.
struct MacInvestFields: View {
    @Environment(Session.self) private var session
    @Bindable var model: AddModel
    let rates: ActivityModel.Rates
    @State private var positions: [PortfolioOverview.Position] = []

    private var brokerages: [Account] { session.accounts.filter { $0.isInvestment && !$0.archived } }
    private var banks: [Account] { session.accounts.filter { !$0.isInvestment && !$0.archived } }
    private var account: Account? { session.accounts.first { $0.id == model.accountId } }
    private var held: [PortfolioOverview.Position] { positions.filter { $0.accountId == model.accountId && !$0.isCash } }
    private var position: PortfolioOverview.Position? { held.first { $0.id == model.holdingId } }
    private var currency: String { account?.currency ?? session.currency }

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                MacAddParts.label("Action")
                Picker("Action", selection: $model.operation) {
                    ForEach(AddModel.InvestOperation.allCases) { Text($0.title).tag($0) }
                }
                .modifier(MacAddParts.Popup())
            }
            accountRows
            if model.operation.usesShares || model.operation == .dividend {
                GridRow {
                    MacAddParts.label("Holding")
                    Picker("Holding", selection: $model.holdingId) {
                        Text(model.operation == .dividend ? "None" : "Choose a holding").tag(Int?.none)
                        ForEach(held) { holding in
                            Text([holding.label, holding.name].compactMap { $0 }.uniqued().joined(separator: " \u{00B7} "))
                                .tag(Int?.some(holding.id))
                        }
                    }
                    .modifier(MacAddParts.Popup())
                }
            }
            if model.operation.usesShares {
                GridRow {
                    MacAddParts.label("Shares")
                    TextField("Shares", text: $model.sharesText, prompt: Text("0")).textFieldStyle(.roundedBorder).frame(width: 120)
                }
                GridRow {
                    MacAddParts.label("Price per share")
                    VStack(alignment: .leading, spacing: 4) {
                        MacAddParts.moneyField($model.priceText, currency: currency, prompt: position?.price.map { "\($0)" } ?? "0.00")
                        if let price = position?.price {
                            Text("Last price \(price.money(currency))").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                    }
                }
                GridRow {
                    MacAddParts.label("Fees")
                    MacAddParts.moneyField($model.feesText, currency: currency)
                }
            } else {
                GridRow {
                    MacAddParts.label("Amount")
                    MacAddParts.moneyField($model.amountText, currency: currency, large: true).accessibilityIdentifier("addAmount")
                }
            }
            GridRow {
                MacAddParts.label("Date")
                MacAddParts.datePicker($model.date)
            }
            GridRow {
                MacAddParts.label("Note")
                TextField("Note", text: $model.note, prompt: Text("Optional")).textFieldStyle(.roundedBorder).frame(width: 300)
            }
            if model.operation.usesShares {
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow(alignment: .firstTextBaseline) {
                    MacAddParts.label(model.operation == .buy ? "Total cost" : "Total proceeds").fontWeight(.semibold)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(model.investTotal.money(currency)).font(.system(size: 20, weight: .bold)).monospacedDigit()
                        if model.investTotal != 0,
                           let converted = MacAddParts.converted(model.investTotal, from: currency, to: session.currency, rates: rates) {
                            Text(converted).foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
        }
        .task { await loadHoldings() }
        .onChange(of: session.accounts) { _, _ in defaults() }
        .onChange(of: model.accountId) { _, _ in
            if !held.contains(where: { $0.id == model.holdingId }) { model.holdingId = nil }
        }
        .onChange(of: model.operation) { _, _ in
            model.holdingId = nil
            model.accountId = nil
            model.toAccountId = nil
            defaults()
        }
    }

    @ViewBuilder private var accountRows: some View {
        switch model.operation {
        case .deposit:
            accountRow("From", $model.accountId, banks)
            accountRow("To brokerage", $model.toAccountId, brokerages)
        case .withdraw:
            accountRow("From brokerage", $model.accountId, brokerages)
            accountRow("To", $model.toAccountId, banks)
        default:
            accountRow("Account", $model.accountId, brokerages)
        }
    }

    private func accountRow(_ title: String, _ selection: Binding<Int?>, _ options: [Account]) -> some View {
        GridRow {
            MacAddParts.label(title)
            MacAddParts.accountPicker(title, selection: selection, options: options)
        }
    }

    private func loadHoldings() async {
        positions = (try? await session.api.portfolioOverview())?.holdings ?? []
        defaults()
        if let symbol = model.prefillSymbol, model.holdingId == nil {
            model.holdingId = held.first { $0.symbol == symbol }?.id
        }
    }

    private func defaults() { InvestForm.defaultAccounts(model, banks: banks, brokerages: brokerages) }
}

private extension Array where Element == String {
    /// Drops repeats, keeping the first: a holding whose name is its symbol shows it once.
    func uniqued() -> [String] { reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}
#endif

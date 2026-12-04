import Foundation

// What the Wealth screens send: each save's request body, built from the form's values, so tests can check it.

/// A form value that isn't valid, with the message the form shows.
nonisolated struct LoanFormError: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}

nonisolated extension WealthModel {
    // MARK: Accounts

    /// `POST /api/accounts` from the Add account form: trimmed, the currency upper-cased, and the investment flag only
    /// on an asset.
    static func accountInput(name: String, type: String, group: String, currency: String, isInvestment: Bool) -> AccountInput {
        AccountInput(
            name: name.trimmingCharacters(in: .whitespaces), type: type, group: group.trimmingCharacters(in: .whitespaces),
            currency: currency.trimmingCharacters(in: .whitespaces).uppercased(), isInvestment: type == "A" && isInvestment
        )
    }

    /// The Edit account form's fields.
    struct AccountFields: Equatable {
        var name = ""
        var alias = ""
        var group = ""
        var archived = false
        var isInvestment = false
    }

    /// The form's starting values: the saved account's name and alias, else the dashboard's. Encrypted values start empty.
    static func accountFields(_ balance: Dashboard.Balance, account: Account?) -> AccountFields {
        AccountFields(
            name: (account?.name ?? balance.accountName)?.readable ?? "", alias: (account?.alias ?? balance.alias)?.readable ?? "",
            group: balance.shownGroup, archived: balance.archived, isInvestment: account?.isInvestment ?? balance.isInvestment
        )
    }

    /// `PUT /api/accounts`: every field, trimmed. A blank alias is sent as null, which clears it.
    static func accountUpdate(id: Int, _ fields: AccountFields) -> AccountUpdate {
        let alias = fields.alias.trimmingCharacters(in: .whitespaces)
        return AccountUpdate(
            id: id, name: fields.name.trimmingCharacters(in: .whitespaces), alias: alias.isEmpty ? nil : alias,
            group: fields.group.trimmingCharacters(in: .whitespaces), archived: fields.archived, isInvestment: fields.isInvestment
        )
    }

    // MARK: Loans

    /// Record payment: a transfer of the next scheduled payment, on its date, from `accountId` to the loan's account.
    /// Nil when the loan has no account or the schedule has no payment left.
    static func paymentTransfer(_ loan: Loan, next: Amortization.Row?, from accountId: Int) -> TransferInput? {
        guard let loanAccount = loan.accountId, let next else { return nil }
        return TransferInput(
            fromAccountId: accountId, toAccountId: loanAccount, enteredAmount: next.payment, date: next.date,
            note: "\(loan.displayName) payment"
        )
    }

    /// What-if's Apply: the loan's saved extra payment plus `extra`, and nothing else.
    static func extraUpdate(_ loan: Loan, adding extra: Double) -> LoanUpdate {
        LoanUpdate(id: loan.id, extraPayment: (loan.extraPayment ?? 0) + extra)
    }

    // MARK: Holdings

    /// Edit holding's fields for one row: the saved row's values, else the overview position's. Encrypted values
    /// start empty, so they are never shown or sent back.
    static func holdingFields(_ id: Int, positions: [PortfolioOverview.Position], rows: [PortfolioHolding]) -> HoldingFields {
        let position = positions.first { $0.id == id }
        let row = rows.first { $0.id == id }
        return HoldingFields(
            name: (row?.name ?? position?.name)?.readable ?? "", symbol: (row?.symbol ?? position?.symbol)?.readable ?? "",
            currency: row?.currency ?? position?.currency ?? "",
            isCrypto: row.map { $0.isCrypto == 1 } ?? (position?.assetType == "crypto"), note: row?.note?.readable ?? ""
        )
    }

    /// The fields as Save sends them: name and symbol trimmed, the currency trimmed and upper-cased.
    static func trimmed(_ fields: HoldingFields) -> HoldingFields {
        var edited = fields
        edited.name = edited.name.trimmingCharacters(in: .whitespaces)
        edited.symbol = edited.symbol.trimmingCharacters(in: .whitespaces)
        edited.currency = edited.currency.trimmingCharacters(in: .whitespaces).uppercased()
        return edited
    }
}

extension WealthModel {
    /// Buy or Sell on a holding: the Add sheet in invest mode on the holding, in the first account that holds it.
    static func tradePrefill(
        _ operation: AddModel.InvestOperation, holding: PortfolioOverview.Holding, positions: [PortfolioOverview.Position]
    ) -> AddModel.InvestPrefill {
        AddModel.InvestPrefill(operation: operation, symbol: holding.symbol, accountId: positions.first?.accountId)
    }

    // MARK: Logos

    enum LogoError: LocalizedError {
        case unreadable
        var errorDescription: String? { "Couldn't read that image. Try a PNG or JPEG." }
    }

    /// Saves any image as the account's logo: made into the small square PNG the server takes, then `PUT` as a data
    /// URL. `domain` is the website it came from, nil for an upload.
    static func saveLogo(_ image: Data, accountId: Int, domain: String? = nil, logos: AccountLogos) async throws {
        guard let png = LogoImage.normalized(image) else { throw LogoError.unreadable }
        try await logos.save(png, accountId: accountId, domain: domain)
    }

    /// Get logo: the server fetches the icon from the typed website, then it saves as the account's logo with the
    /// domain the server used.
    static func fetchLogo(domain: String, accountId: Int, api: APIClient, logos: AccountLogos) async throws {
        let fetched = try await api.fetchLogo(accountId: accountId, domain: domain.trimmingCharacters(in: .whitespaces))
        try await saveLogo(fetched.image, accountId: accountId, domain: fetched.domain, logos: logos)
    }
}

extension AccountDetailView.AccountData {
    /// One account's page: its dashboard balance, history in its own currency, newest 100 rows, bank check and
    /// pending charges. Nil when the dashboard has no such account. Only the dashboard's failure throws; each other
    /// part that fails is marked or left empty. Pending charges stay apart from the rows: they are not in the balance.
    static func load(api: APIClient, id: Int, period: String, accounts: [Account], today: Date) async throws -> Self? {
        let dashboard = try await api.dashboard()
        guard let balance = dashboard.balances.first(where: { $0.accountId == id }) else { return nil }
        async let history = try? api.netWorthHistory(period: period, accountId: id)
        async let page = try? api.transactions(TransactionQuery(accountId: id, limit: 100))
        async let summary = try? api.balanceSummary(accountId: id)
        async let pending = try? api.pendingCharges(accountId: id)
        var account = accounts.first { $0.id == id }
        if account == nil { account = (try? await api.accounts())?.first { $0.id == id } }
        let points = await history
        let rows = await page
        if points == nil { WealthView.log.error("account history failed for \(id)") }
        if rows == nil { WealthView.log.error("account transactions failed for \(id)") }
        let rate = WealthModel.nativeRate(balance)
        return Self(
            balance: balance, account: account,
            history: points.map { WealthModel.accountSeries($0.series, accountId: id, toNative: rate) } ?? [],
            historyFailed: points == nil,
            rows: rows?.data.filter { $0.accountId == id } ?? [], rowsFailed: rows == nil, today: today,
            check: await summary, pending: await pending ?? []
        )
    }
}

import Foundation
import Observation

/// "Currencies you use" and "Show exchange rates" (MacCurrencies): loads the list, the rates to the display currency and
/// the rate view, and saves changes. The shared demo is read-only, so `isDemo` sends nothing.
@Observable
final class CurrencyStore {
    private(set) var codes: [String]?
    private(set) var failed = false
    private(set) var rates: [String: Double] = [:]
    /// Nil until the rate view loads, which keeps its picker off.
    private(set) var inverted: Bool?
    var error: String?

    /// The currencies the add menu offers: the built-in list without the ones in use.
    var addable: [String] { CurrencyList.codes.filter { !(codes ?? []).contains($0) } }

    /// The display currency, and the last one left, can't be removed.
    func canRemove(_ code: String?, display: String) -> Bool {
        guard let code else { return false }
        return code != display && (codes?.count ?? 0) > 1
    }

    func load(_ api: APIClient, display: String) async {
        failed = false
        async let codes = optionalLoad("active currencies") { try await api.activeCurrencies() }
        async let rates = optionalLoad("fx rates") { try await api.fxRates(target: display) }
        async let inverted = optionalLoad("fx rate view") { try await api.fxRatesInverted() }
        self.codes = await codes
        failed = self.codes == nil
        self.rates = await rates ?? [:]
        self.inverted = await inverted
    }

    /// Saves the whole list with `code` added. Returns true when saved.
    @discardableResult
    func add(_ code: String, api: APIClient, display: String, isDemo: Bool) async -> Bool {
        guard let codes else { return false }
        return await save(codes + [code], api: api, display: display, isDemo: isDemo)
    }

    /// Saves the whole list without `code`. Returns true when saved.
    @discardableResult
    func remove(_ code: String, api: APIClient, display: String, isDemo: Bool) async -> Bool {
        guard let codes else { return false }
        return await save(codes.filter { $0 != code }, api: api, display: display, isDemo: isDemo)
    }

    private func save(_ list: [String], api: APIClient, display: String, isDemo: Bool) async -> Bool {
        guard !list.isEmpty, !isDemo else { return false }
        do {
            codes = try await api.setActiveCurrencies(list)
            error = nil
            // An added currency has no rate until the rates load again.
            if let fresh = await optionalLoad("fx rates", { try await api.fxRates(target: display) }) { rates = fresh }
            return true
        } catch {
            self.error = "Couldn't save your currencies. \(error.localizedDescription)"
            return false
        }
    }

    /// Shows the change at once and puts it back when the save fails.
    func setInverted(_ value: Bool, api: APIClient, isDemo: Bool) async {
        guard !isDemo else { return }
        let before = inverted
        inverted = value
        do {
            try await api.setFxRatesInverted(value)
            error = nil
        } catch {
            inverted = before
            self.error = "Couldn't change how rates show. \(error.localizedDescription)"
        }
    }
}

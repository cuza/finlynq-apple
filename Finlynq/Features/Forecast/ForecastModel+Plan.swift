import Foundation

// Editing the plan: events, layers, assumptions, length, the three "Start from a question" presets and birth year.
extension ForecastModel {
    // MARK: Events and layers

    func upsert(_ event: ForecastEvent) {
        guard var config else { return }
        if let index = config.events.firstIndex(where: { $0.id == event.id }) {
            config.events[index] = event
        } else {
            config.events.append(event)
        }
        self.config = config
    }

    func removeEvent(_ id: String) { config?.events.removeAll { $0.id == id } }

    func upsert(_ layer: ForecastLayer) {
        guard var config else { return }
        if let index = config.layers.firstIndex(where: { $0.id == layer.id }) {
            config.layers[index] = layer
        } else {
            config.layers.append(layer)
        }
        self.config = config
    }

    func removeLayer(_ id: String) { config?.layers.removeAll { $0.id == id } }

    func moveLayers(from source: IndexSet, to destination: Int) { config?.layers.move(fromOffsets: source, toOffset: destination) }

    /// Events numbered as the chart marks them: enabled ones inside the horizon, by month.
    var markers: [(number: Int, event: ForecastEvent)] {
        guard let config, let result, let last = result.months.last else { return [] }
        let shown = stableSorted(config.events.filter { $0.enabled && $0.month >= result.startMonth && $0.month <= last }) {
            $0.month < $1.month ? -1 : $0.month > $1.month ? 1 : 0
        }
        return shown.enumerated().map { ($0.offset + 1, $0.element) }
    }

    /// Your loans' names by line key (`debt:<accountId>`), for event summaries.
    var loanNames: [String: String] {
        Dictionary((inputs?.loans ?? []).map { ("debt:\($0.accountId)", $0.label) }, uniquingKeysWith: { first, _ in first })
    }

    func markerNumber(_ event: ForecastEvent) -> Int? { markers.first { $0.event.id == event.id }?.number }

    // MARK: Settings

    func fillFromHistory() { config = config.map { ForecastQuickFill.withHistoryFill($0) } }

    /// Months from the first forecast month to the December of the year the user turns `age`, uncapped.
    static func monthsToAge(_ startMonth: String, birthYear: Int, age: Int) -> Int {
        let year = Int(startMonth.prefix(4)) ?? 0, month = Int(startMonth.dropFirst(5).prefix(2)) ?? 1
        return max(1, (birthYear + age) * 12 + 11 - (year * 12 + month - 1) + 1)
    }

    /// The lengths to pick: 1 to 50 years, "To age 100" when that falls within 50 years, and the current length.
    var horizonOptions: [(months: Int, label: String)] {
        guard let inputs else { return [] }
        var options = ForecastConfig.horizonChoices.filter { $0 <= inputs.maxHorizonMonths }.map { ($0, ForecastText.horizon($0)) }
        if let birthYear = inputs.birthYear {
            let age100 = Self.monthsToAge(inputs.startMonth, birthYear: birthYear, age: 100)
            if age100 <= min(inputs.maxHorizonMonths, ForecastConfig.maxHorizonMonths), !ForecastConfig.horizonChoices.contains(age100) {
                options.append((age100, "To age 100"))
            }
        }
        if let current = config?.horizonMonths, !options.contains(where: { $0.0 == current }) {
            options.append((current, ForecastText.horizon(current)))
        }
        return options.sorted { $0.0 < $1.0 }
    }

    func horizonLabel(_ months: Int) -> String { horizonOptions.first { $0.months == months }?.label ?? ForecastText.horizon(months) }

    /// Saves the birth year to the account (the year only) and re-runs with it.
    @discardableResult
    func setBirthYear(_ year: Int?) async -> Bool {
        do {
            let saved = try await api.setBirthYear(year)
            inputs?.birthYear = saved
            scheduleRun()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    // MARK: Presets

    private func startPreset(_ label: String) {
        guard let config else { return }
        beforePreset = (label, config)
    }

    /// "Pay off my debt faster": a debt strategy from the first month, compared with the forecast before it.
    func applyDebtPreset(extra: Double, method: String) {
        guard var config, let inputs else { return }
        startPreset("before the debt plan")
        let name = method == "snowball" ? "Snowball" : "Avalanche"
        var event = ForecastText.newEvent("debt_strategy", month: inputs.startMonth, loans: [])
        event.label = "\(name): \(extra.money(inputs.currency, cents: false)) extra a month"
        event.params = .debtStrategy(.init(method: method, extraPerMonth: extra))
        config.events = config.events.filter { $0.kind != "debt_strategy" } + [event]
        self.config = config
        compare = .before
    }

    struct RetireAnswers {
        var birthYear: Int
        var age: Int
        var spendingPct: Double
        var pension: Double
        var pensionAge: Int
        var fixedPct: Bool
    }

    /// "Can I retire at…": checks the answers, saves a new birth year, adds the retirement, runs to age 100 (at most 50
    /// years) in today's money by year, and compares with not retiring. Returns the problem to show, or nil.
    func applyRetirePreset(_ answers: RetireAnswers, thisYear: Int) async -> String? {
        guard var config, let inputs else { return nil }
        if answers.birthYear < 1900 || answers.birthYear > thisYear { return "Birth year: a year from 1900 to \(thisYear)." }
        if answers.age < 30 || answers.age > 90 { return "Retirement age: from 30 to 90." }
        let month = "\(answers.birthYear + answers.age)-01"
        if month < inputs.startMonth { return "That age has already passed." }
        if inputs.birthYear != answers.birthYear, await !setBirthYear(answers.birthYear) {
            error = nil
            return "Couldn't save your birth year. Try again."
        }
        startPreset("before retiring")
        var event = ForecastText.newEvent("retire", month: month, loans: [])
        event.label = "Retire at \(answers.age)"
        let pensions = answers.pension > 0
            ? [ForecastEvent.Pension(label: "Pension or benefit", amount: answers.pension,
                                     startMonth: "\(answers.birthYear + answers.pensionAge)-01", growthPct: nil)]
            : []
        event.params = .retire(.init(spendingFactor: answers.spendingPct / 100, pensions: pensions,
                                     withdrawal: answers.fixedPct ? .fixedPct(pct: 4, growWithInflation: true) : .coverShortfall))
        config.horizonMonths = min(ForecastConfig.maxHorizonMonths,
                                   Self.monthsToAge(inputs.startMonth, birthYear: answers.birthYear, age: 100))
        config.events = config.events.filter { $0.kind != "retire" } + [event]
        self.config = config
        real = true
        period = .years
        compare = .before
        return nil
    }

    /// "Next 3 months by category": 3 months of budget, history and scheduled payments, by month.
    func applyThreeMonthPreset() {
        guard var config else { return }
        startPreset("before the 3-month view")
        config.horizonMonths = 3
        config.layers = [
            ForecastLayer(id: "budget", label: "Budget", operation: .fill, params: .budget(.init())),
            ForecastLayer(id: "history-3m", label: "Your history", operation: .fill,
                          params: .history(.init(lookbackMonths: 6, method: "average", seasonal: false))),
            ForecastLayer(id: "scheduled-3m", label: "Scheduled payments", operation: .floor, params: .scheduled)
        ]
        self.config = config
        period = .months
    }
}

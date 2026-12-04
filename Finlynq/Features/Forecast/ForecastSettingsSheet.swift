import SwiftUI

/// Forecast settings (ForecastSettings.dc.html): length, money and year display (this device only), assumptions,
/// filling blanks from history, and birth year (saved to the account).
struct ForecastSettingsSheet: View {
    let model: ForecastModel
    @Environment(\.dismiss) private var dismiss
    @State private var birthYear: Int?

    var body: some View {
        NavigationStack {
            Form {
                length
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Show amounts in")
                        ForecastMoneyPicker(model: model)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Years run")
                        Picker("Years run", selection: Binding { model.yearMode } set: { model.yearMode = $0 }) {
                            Text("Rolling").tag(ForecastEngine.YearMode.rolling); Text("Calendar").tag(ForecastEngine.YearMode.calendar)
                        }
                        .pickerStyle(.segmented).labelsHidden()
                    }
                } header: { Text("Showing") } footer: {
                    Text("Today's $ takes inflation out, so amounts compare with what money buys now. Rolling years start in "
                         + "\(ForecastText.monthName(model.inputs?.startMonth ?? "2026-01")), the first forecast month. "
                         + "These two apply on this device only.")
                }
                ForecastAssumptionRows(model: model)
                Section {
                    Toggle("Fill blank lines from my history", isOn: fillsBlanks).tint(Theme.positiveBar)
                } header: { Text("Blank lines") } footer: {
                    Text("Adds a Your history layer: each blank line gets its average from your last 12 months. Budgets you set still win.")
                }
                Section {
                    LabeledContent("Birth year") {
                        TextField("Year", value: $birthYear, format: .number.grouping(.never))
                            .multilineTextAlignment(.trailing).frame(maxWidth: 80)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                            .onSubmit(saveBirthYear)
                    }
                    if let retire = model.result?.retirement {
                        LabeledContent("Retirement age") {
                            Text("\(retire.age.map(String.init) ?? "Not known"), in \(ForecastText.monthLong(retire.month))")
                        }
                    }
                } header: { Text("About you") } footer: {
                    Text("Your birth year is saved to your account, the year only. Retirement age comes from the Retire event.")
                }
            }
            .forecastSheetForm()
            .forecastSheetTitle("Forecast settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        saveBirthYear()
                        dismiss()
                    }
                }
            }
            .onAppear { birthYear = model.inputs?.birthYear }
        }
    }

    private var length: some View {
        let months = model.config?.horizonMonths ?? 60
        return Section {
            LabeledContent("Length") { Text(model.horizonLabel(months)).font(.body.weight(.semibold)).foregroundStyle(Theme.text) }
            FlowLayout(spacing: 8) {
                ForEach(model.horizonOptions, id: \.months) { option in
                    FilterChip(title: option.label.hasPrefix("To age") ? option.label : ForecastText.horizonShort(option.months),
                               active: option.months == months) { model.config?.horizonMonths = option.months }
                }
            }
            if let last = model.result?.months.last {
                LabeledContent("Runs to") {
                    Text(ForecastText.monthLong(last) + (model.inputs?.birthYear.map { ", age \(ForecastText.year(last) - $0)" } ?? ""))
                }
            }
        } header: { Text("How far ahead") } footer: { Text("Up to 50 years. Ages in the table come from your birth year.") }
    }

    private var fillsBlanks: Binding<Bool> {
        Binding { model.config.map(ForecastQuickFill.hasHistoryFill) ?? false } set: { isOn in
            if isOn {
                model.fillFromHistory()
            } else if var config = model.config {
                for index in config.layers.indices where config.layers[index].kind == "history" { config.layers[index].enabled = false }
                model.config = config
            }
        }
    }

    private func saveBirthYear() {
        guard birthYear != model.inputs?.birthYear else { return }
        let year = birthYear
        Task { await model.setBirthYear(year) }
    }
}

/// Inflation, investment return and what happens when cash runs out: on the settings sheet and the Mac inspector.
struct ForecastAssumptionRows: View {
    let model: ForecastModel

    var body: some View {
        Section("Assumptions") {
            ForecastNumberRow(title: "Inflation", value: Binding { model.config?.assumptions.inflationPct ?? 0 } set: {
                model.config?.assumptions.inflationPct = $0
            }, unit: "% a year")
            ForecastNumberRow(title: "Investment return", value: Binding { model.config?.assumptions.investmentReturnPct ?? 0 } set: {
                model.config?.assumptions.investmentReturnPct = $0
            }, unit: "% a year")
            Picker("If cash goes below zero", selection: Binding { model.config?.shortfall
                ?? .negative } set: { model.config?.shortfall = $0 }) {
                Text("Let it go negative and warn me").tag(ForecastShortfall.negative)
                Text("Sell investments to cover it").tag(ForecastShortfall.drawInvestments)
            }
        }
    }
}

/// Can I retire at…? (ForecastRetireAt.dc.html).
struct ForecastRetireAtSheet: View {
    let model: ForecastModel
    @Environment(\.dismiss) private var dismiss
    @State private var answers = ForecastModel.RetireAnswers(birthYear: 1985, age: 65, spendingPct: 80, pension: 0, pensionAge: 65,
                                                             fixedPct: false)
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Birth year") { yearField($answers.birthYear) }
                    LabeledContent("Retire at age") { yearField($answers.age) }
                    ForecastNumberRow(title: "Spending then", value: $answers.spendingPct, unit: "% of now")
                } header: { Text("You") } footer: {
                    Text("Adds a retirement to this forecast, runs it to age 100 or 50 years, in today's money, "
                         + "and compares it with not retiring.")
                }
                Section("Paying for it from investments") {
                    ForecastChoiceRow(title: "Sell only what's needed", detail: "Investments cover what income doesn't.",
                                      selected: !answers.fixedPct) { answers.fixedPct = false }
                    ForecastChoiceRow(title: "4% a year", detail: "Growing with inflation.",
                        selected: answers.fixedPct) { answers.fixedPct = true }
                }
                Section {
                    ForecastNumberRow(title: "Per month", value: $answers.pension, currency: model.inputs?.currency)
                    LabeledContent("Starts at age") { yearField($answers.pensionAge) }
                } header: { Text("Pension or benefit") } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem { Text(problem).foregroundStyle(Theme.negative) }
                        Text("In today's money, optional. Your birth year is saved to your account, the year only, so ages can be shown. "
                             + "Taxes aren't modelled.")
                    }
                }
            }
            .forecastSheetForm()
            .forecastSheetTitle("Can I retire at…?")
            .forecastSheetButtons("Show me") { dismiss() } action: {
                Task {
                    problem = await model.applyRetirePreset(answers, thisYear: Calendar.current.component(.year, from: Fixtures.today))
                    if problem == nil { dismiss() }
                }
            }
            .onAppear { if let year = model.inputs?.birthYear { answers.birthYear = year } }
        }
    }

    private func yearField(_ value: Binding<Int>) -> some View {
        TextField("", value: value, format: .number.grouping(.never)).multilineTextAlignment(.trailing).frame(maxWidth: 80)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
    }
}

/// Pay off my debt faster: an extra amount a month and the order, then the forecast compared with before.
struct ForecastDebtPlanSheet: View {
    let model: ForecastModel
    @Environment(\.dismiss) private var dismiss
    @State private var extra = 300.0
    @State private var method = "avalanche"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForecastNumberRow(title: "Extra per month", value: $extra, currency: model.inputs?.currency)
                } footer: {
                    Text("Adds a debt payoff plan from \(ForecastText.monthLong(model.inputs?.startMonth ?? "2026-01")) "
                         + "and compares it with your forecast as it is now.")
                }
                Section("Order") {
                    ForecastChoiceRow(title: "Avalanche", detail: "Highest rate first, the least interest.",
                        selected: method == "avalanche") {
                        method = "avalanche"
                    }
                    ForecastChoiceRow(title: "Snowball", detail: "Smallest balance first, quick wins.", selected: method == "snowball") {
                        method = "snowball"
                    }
                }
            }
            .forecastSheetForm()
            .forecastSheetTitle("Pay off my debt faster")
            .forecastSheetButtons("Show me", disabled: extra < 0) { dismiss() } action: {
                model.applyDebtPreset(extra: extra, method: method)
                dismiss()
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }
}

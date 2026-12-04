import SwiftUI

/// The scenario card on iPhone: the name (opens Scenarios), what it is and whether it is saved, the length and the money.
struct ForecastScenarioCard: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Button { view.sheet = .scenarios } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(model.open?.name ?? "Baseline").font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                            }
                            ForecastScenarioSubtitle(model: model)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("forecastScenario")
                    Spacer()
                    ForecastMoreMenu(model: model, view: view).labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
                }
                HStack(spacing: 8) {
                    ForecastHorizonMenu(model: model)
                    ForecastMoneyPicker(model: model)
                }
            }
        }
    }
}

/// "Variant of Baseline · Not saved", or what the Baseline is.
struct ForecastScenarioSubtitle: View {
    let model: ForecastModel

    var body: some View {
        let open = model.open
        let kind: String = switch open?.parent {
        case .builtin: "Variant of Baseline"
        case .scenario(let id): "Variant of \(model.scenarios.first { $0.id == id }?.name ?? "a scenario")"
        case nil: open?.id == nil ? "Built in: your budgets and loans" : "Full copy"
        }
        (Text(kind).foregroundStyle(Theme.secondary)
            + Text(model.isDirty ? " · " : "").foregroundStyle(Theme.secondary)
            + Text(model.isDirty ? "Not saved" : "").foregroundStyle(Theme.warning).fontWeight(.semibold))
            .font(.footnote)
    }
}

/// "40 years": the lengths to pick.
struct ForecastHorizonMenu: View {
    let model: ForecastModel

    var body: some View {
        let months = model.config?.horizonMonths ?? 60
        Menu {
            Picker("How far ahead", selection: Binding { months } set: { model.config?.horizonMonths = $0 }) {
                ForEach(model.horizonOptions, id: \.months) { Text($0.label).tag($0.months) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(model.horizonLabel(months)).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12).frame(height: 34)
            .background(Theme.fill, in: Capsule())
        }
        .accessibilityLabel("How far ahead, \(model.horizonLabel(months))")
        .fixedSize()
    }
}

/// Future $ or Today's $.
struct ForecastMoneyPicker: View {
    let model: ForecastModel

    var body: some View {
        Picker("Show amounts in", selection: Binding { model.real } set: { model.real = $0 }) {
            Text("Future $").tag(false)
            Text("Today's $").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden()
    }
}

/// iPad landscape's controls under the bar: length, money, compare, and what the scenario is.
struct ForecastControlsRow: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        HStack(spacing: 10) {
            ForecastHorizonMenu(model: model)
            ForecastMoneyPicker(model: model).frame(width: 190)
            Button { view.sheet = .compareWith } label: {
                HStack(spacing: 4) {
                    Text("Compare: \(model.compareLabel ?? "nothing")").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(Theme.text).padding(.horizontal, 12).frame(height: 34).background(Theme.card, in: Capsule())
            }
            .buttonStyle(.plain)
            Spacer()
            ForecastScenarioSubtitle(model: model)
        }
    }
}

/// The chart card: Balances or Cash flow, the chart, its legend and the numbered events.
struct ForecastChartCard: View {
    let model: ForecastModel
    let view: ForecastView
    var height: CGFloat = 220
    /// iPad landscape has Years and Months beside the chart's own switch.
    var periodPicker = false

    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker("Chart", selection: view.$chartKind) {
                        Text("Balances").tag(ForecastChart.Kind.balances)
                        Text("Cash flow").tag(ForecastChart.Kind.cashFlow)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                    if periodPicker { ForecastPeriodPicker(model: model).fixedSize() }
                    Spacer()
                }
                ForecastChart(model: model, kind: view.chartKind, height: height)
                ForecastLegend(model: model)
            }
        }
    }
}

/// Years or Months, for the chart and the table at once.
struct ForecastPeriodPicker: View {
    let model: ForecastModel

    var body: some View {
        Picker("Period", selection: Binding { model.period } set: { model.period = $0 }) {
            Text("Years").tag(ForecastModel.Period.years)
            Text("Months").tag(ForecastModel.Period.months)
        }
        .pickerStyle(.segmented).labelsHidden()
    }
}

/// The page's closing notes on what the forecast leaves out.
struct ForecastFootnote: View {
    let model: ForecastModel

    var body: some View {
        Text("Loan payments come from each loan's schedule, with interest inside the payment. Card balances are paid in full each month. "
             + "Taxes are not modelled, so enter income and pensions as take-home amounts. Investment returns are an average."
             + (model.result?.retirement != nil && model.inputs?.birthYear == nil ? " Add your birth year in Settings to see ages." : ""))
            .font(.footnote).foregroundStyle(Theme.secondary)
            .padding(.horizontal, 4)
    }
}

/// With a comparison on: the end net worth of both and a link to the Compare page.
struct ForecastCompareSummary: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        if let comparison = model.comparison, let currency = model.result?.currency {
            Button { view.page = .compare } label: {
                Card(padding: 14) {
                    HStack(spacing: 12) {
                        IconTile(symbol: "rectangle.split.2x1")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Compared with \(model.compareLabel ?? "")").font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            if let diff = comparison.endNetWorth.diff {
                                Text("Net worth at the end: \(ForecastText.signed(diff, currency)) in the compared forecast")
                                    .font(.footnote).foregroundStyle(Theme.secondary).monospacedDigit()
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary.opacity(0.6))
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

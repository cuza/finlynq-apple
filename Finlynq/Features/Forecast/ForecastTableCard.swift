import SwiftUI

/// The year or month table on iPhone and iPad (Forecast.dc.html): a row per period with net worth, cash and net flow.
/// Tapping one opens every line for it.
struct ForecastTableCard: View {
    let model: ForecastModel
    let view: ForecastView
    private static let shown = 6

    var body: some View {
        let periods = model.periods
        let currency = model.result?.currency ?? "USD"
        let visible = view.showsAllPeriods ? periods : Array(periods.prefix(Self.shown))
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.period == .years ? "Year by year" : "Month by month").font(.title3.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    ForecastPeriodPicker(model: model).fixedSize()
                }
                HStack(spacing: 10) {
                    if model.period == .years {
                        Picker("Years run", selection: Binding { model.yearMode } set: { model.yearMode = $0 }) {
                            Text("Rolling").tag(ForecastEngine.YearMode.rolling)
                            Text("Calendar").tag(ForecastEngine.YearMode.calendar)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                    Text("Tap a \(model.period == .years ? "year" : "month") for every line").font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(model.period == .years ? "Year to" : "Month").frame(width: 84, alignment: .leading)
                        Text("Net worth").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("Cash").frame(maxWidth: .infinity, alignment: .trailing)
                        Text("Net flow").frame(maxWidth: .infinity, alignment: .trailing)
                        Color.clear.frame(width: 8, height: 1)
                    }
                    .font(.footnote).foregroundStyle(Theme.secondary).padding(.bottom, 6)
                    ForEach(visible) { period in
                        Divider()
                        row(period, currency)
                    }
                }
                if periods.count > Self.shown {
                    let unit = model.period == .years ? "years" : "months"
                    Button(view.showsAllPeriods ? "Show fewer" : "Show all \(periods.count) \(unit)") {
                        view.showsAllPeriods.toggle()
                    }
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.accent).frame(maxWidth: .infinity).padding(.top, 4)
                }
            }
        }
    }

    private func row(_ period: ForecastPeriod, _ currency: String) -> some View {
        Button { view.sheet = .period(period.id) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(period.label).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    if let age = period.age { Text("age \(age)").font(.caption).foregroundStyle(Theme.secondary) }
                }
                .frame(width: 84, alignment: .leading)
                Group {
                    Text(ForecastText.money(period.netWorth, currency)).foregroundStyle(Theme.text)
                    Text(ForecastText.money(period.cash, currency)).foregroundStyle(period.cash < 0 ? Theme.negative : Theme.text)
                    Text(ForecastText.signed(period.net, currency)).foregroundStyle(period.net < 0 ? Theme.negative : Theme.positive)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary.opacity(0.6))
            }
            .font(.footnote).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

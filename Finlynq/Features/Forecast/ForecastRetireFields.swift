import SwiftUI

/// The Retire event's rows (ForecastEventRetire.dc.html): spending, pensions, how investments pay, and income that stops.
struct ForecastRetireFields: View {
    let editor: ForecastEventEditor
    @Binding var retire: ForecastEvent.Retire

    var body: some View {
        Section("Spending") {
            ForecastNumberRow(title: "Spending in retirement", value: Binding { retire.spendingFactor * 100 } set: {
                retire.spendingFactor = $0 / 100
            }, unit: "% of now")
            Toggle("Stop saving into investments", isOn: $retire.stopContributions).tint(Theme.positiveBar)
        }
        Section {
            ForEach(retire.pensions.indices, id: \.self) { index in
                NavigationLink {
                    ForecastPensionEditor(pension: $retire.pensions[index], start: editor.draft.month, currency: editor.currency,
                                          birthYear: editor.inputs?.birthYear) { retire.pensions.remove(at: index) }
                } label: {
                    pensionRow(retire.pensions[index])
                }
            }
            if retire.pensions.count < 10 {
                Button("Add pension or benefit", systemImage: "plus") {
                    retire.pensions.append(.init(label: "Pension", amount: 0, startMonth: nil, growthPct: nil))
                }
            }
        } header: { Text("Pensions and benefits") } footer: {
            Text("Per month, in today's money. With no start month, one starts when you retire. Up to 10.")
        }
        Section("Paying for it from investments") {
            ForecastChoiceRow(title: "Sell only what's needed", detail: "Investments cover what income doesn't.",
                              selected: retire.withdrawal == .coverShortfall) { retire.withdrawal = .coverShortfall }
            ForecastChoiceRow(title: "A fixed % a year",
                detail: "The 4% rule: a share of investments at retirement, growing with inflation.",
                              selected: isFixedPct) { retire.withdrawal = .fixedPct(pct: 4, growWithInflation: true) }
            if case .fixedPct(let pct, let grow) = retire.withdrawal {
                ForecastNumberRow(title: "Share", value: Binding { pct } set: { retire.withdrawal = .fixedPct(pct: $0,
                    growWithInflation: grow) },
                                  unit: "% a year")
            }
            ForecastChoiceRow(title: "A fixed amount every month", detail: "Your own amount, growing with inflation if you want.",
                              selected: isFixedAmount) { retire.withdrawal = .fixedAmount(amount: 2000, growWithInflation: true) }
            if case .fixedAmount(let amount, let grow) = retire.withdrawal {
                ForecastNumberRow(title: "Per month", value: Binding { amount } set: {
                    retire.withdrawal = .fixedAmount(amount: $0, growWithInflation: grow)
                }, currency: editor.currency)
                Toggle("Grows with inflation", isOn: Binding { grow } set: {
                    retire.withdrawal = .fixedAmount(amount: amount, growWithInflation: $0)
                })
                .tint(Theme.positiveBar)
            }
        }
        Section {
            ForecastLineChecklist(lines: editor.incomeLines, keys: $retire.stopIncomeLineKeys)
        } header: { Text("Income that stops") } footer: { Text("None ticked means all income stops.") }
    }

    private var isFixedPct: Bool { if case .fixedPct = retire.withdrawal { true } else { false } }
    private var isFixedAmount: Bool { if case .fixedAmount = retire.withdrawal { true } else { false } }

    private func pensionRow(_ pension: ForecastEvent.Pension) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(pension.label).foregroundStyle(Theme.text)
                Text(pensionDetail(pension)).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Text(ForecastText.money(pension.amount, editor.currency)).monospacedDigit().foregroundStyle(Theme.text)
        }
    }

    private func pensionDetail(_ pension: ForecastEvent.Pension) -> String {
        let start = pension.startMonth ?? editor.draft.month
        let age = editor.inputs?.birthYear.map { ", at \(ForecastText.year(start) - $0)" } ?? ""
        let growth = pension.growthPct.map { "\(ForecastText.number($0))% a year" } ?? "with inflation"
        return "From \(ForecastText.monthLong(start))\(age), \(growth)"
    }
}

/// One pension or benefit: name, amount, when it starts and how it grows.
struct ForecastPensionEditor: View {
    @Binding var pension: ForecastEvent.Pension
    let start: String
    let currency: String
    let birthYear: Int?
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                LabeledContent("Name") { TextField("Name", text: $pension.label).multilineTextAlignment(.trailing) }
                ForecastNumberRow(title: "Per month", value: $pension.amount, currency: currency)
                ForecastOptionalMonthField(title: "Starts", month: $pension.startMonth, start: start, empty: "When you retire")
                ForecastOptionalNumberRow(title: "Grows", value: $pension.growthPct, unit: "% a year", emptyText: "Inflation")
            } footer: {
                Text("In today's money when it grows with inflation. Leave Grows empty for inflation.")
            }
            Section {
                Button("Remove", role: .destructive) {
                    dismiss()
                    // After the page has gone, so its binding never reads a removed pension.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        remove()
                    }
                }
                .foregroundStyle(Theme.negative)
            }
        }
        .forecastSheetForm()
        .forecastSheetTitle(pension.label.isEmpty ? "Pension" : pension.label)
    }
}

import SwiftUI

/// The event sheet (ForecastEventOneOff, ForecastEventRetire and the other ForecastEvent boards): name and month, the
/// kind's own fields, Use this event and Delete. The bar at the bottom shows the result with the event as typed
/// against the forecast without it. Kind fields are in ForecastEventFields.swift.
struct ForecastEventEditor: View {
    let model: ForecastModel
    @State var draft: ForecastEvent
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var impact: Impact?
    #if os(iOS)
    @Environment(\.shellSizeClass) private var shellSizeClass
    @State private var detent = PresentationDetent.large
    #endif

    struct Impact: Equatable {
        var with: ForecastResult
        var without: ForecastResult
    }

    var inputs: ForecastInputs? { model.inputs }
    var start: String { inputs?.startMonth ?? "2026-01" }
    var currency: String { inputs?.currency ?? "USD" }

    /// Your loans and the loans other events add, by key.
    var loans: [(key: String, label: String)] {
        let real = (inputs?.loans ?? []).map { ("debt:\($0.accountId)", $0.label) }
        let added = (model.config?.events ?? []).compactMap { event -> (String, String)? in
            guard case .newLoan = event.params, event.id != draft.id else { return nil }
            return ("newloan:\(event.id)", event.label)
        }
        return (real + added).map { (key: $0.0, label: $0.1) }
    }

    var incomeLines: [ForecastLineDef] { (inputs?.lines ?? []).filter { $0.type == .income } }
    var expenseLines: [ForecastLineDef] { (inputs?.lines ?? []).filter { $0.type == .expense } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("Name", text: $draft.label).multilineTextAlignment(.trailing)
                    }
                    ForecastMonthField(title: "Month", month: $draft.month, start: start, note: ageNote)
                } footer: {
                    Text(ForecastText.kind(draft.kind).help)
                }
                kindFields
                Section {
                    Toggle("Use this event", isOn: $draft.enabled).tint(Theme.positiveBar)
                    if !isNew {
                        Button("Delete event", role: .destructive) {
                            model.removeEvent(draft.id)
                            dismiss()
                        }
                        .foregroundStyle(Theme.negative)
                    }
                } footer: {
                    Text("Turn it off to see the forecast without it. It stays in the list.")
                }
            }
            .forecastSheetForm()
            .forecastSheetTitle(draft.label.isEmpty ? ForecastText.kind(draft.kind).title : draft.label)
            .forecastSheetButtons(disabled: draft.label.trimmingCharacters(in: .whitespaces).isEmpty) { dismiss() } action: {
                model.upsert(draft)
                dismiss()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { impactBar }
            .task(id: draft) { await updateImpact() }
        }
        #if os(iOS)
        // An open iPhone Duo starts at half height: in tabletop the sheet fills the flat half and the forecast stays in
        // view above it. The form scrolls over the impact bar; drag up for the whole screen.
        .presentationDetents([.medium, .large], selection: $detent)
        .onAppear { if shellSizeClass == .regular && UIDevice.current.userInterfaceIdiom == .phone { detent = .medium } }
        #endif
    }

    private var ageNote: String? {
        guard let birthYear = inputs?.birthYear else { return nil }
        return "age \(ForecastText.year(draft.month) - birthYear)"
    }

    // MARK: Impact

    /// Re-runs with and without the event after a pause in typing. A fast engine waits briefly, a slow one longer, so
    /// typing stays smooth either way.
    private func updateImpact() async {
        guard var config = model.config else { return }
        let pause = model.lastRunSeconds > 0.1 ? 400 : 120
        try? await Task.sleep(for: .milliseconds(pause))
        guard !Task.isCancelled else { return }
        config.events.removeAll { $0.id == draft.id }
        var withEvent = config
        var shown = draft
        shown.enabled = true
        withEvent.events.append(shown)
        async let without = model.preview(config)
        async let with = model.preview(withEvent)
        guard let without = await without, let with = await with, !Task.isCancelled else { return }
        impact = Impact(with: with, without: without)
    }

    @ViewBuilder private var impactBar: some View {
        if let impact {
            let lines = Self.impactLines(draft, impact, real: model.real)
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: draft.kind == "retire" ? "clock" : "chart.line.uptrend.xyaxis",
                         tint: draft.kind == "retire" ? Theme.positive : Theme.accent,
                         background: draft.kind == "retire" ? Theme.positiveTint : Theme.accentTint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lines.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                    ForEach(lines.details, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.secondary) }
                }
                .monospacedDigit()
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.bar)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("forecastImpact")
        }
    }

    /// The bar's words: for a retirement how long money lasts, else the end net worth against the forecast without it.
    static func impactLines(_ event: ForecastEvent, _ impact: Impact, real: Bool) -> (title: String, details: [String]) {
        let result = impact.with
        let currency = result.currency
        let last = result.months.count - 1
        func end(_ result: ForecastResult) -> Double {
            let index = result.months.count - 1
            return real ? result.balances.netWorth[index] / result.deflator[index] : result.balances.netWorth[index]
        }
        let worth = "Net worth in \(ForecastText.monthLong(result.months[last]))"
        if case .retire = event.params, let plan = result.retirement {
            let answer = ForecastAnswers.retirement(result).value
            return ("\(answer.prefix(1).uppercased())\(answer.dropFirst())",
                    ["\(ForecastText.money(plan.investmentsAtRetirement, currency)) invested when you retire",
                     "\(worth): \(ForecastText.money(end(result), currency))"])
        }
        let diff = end(result) - end(impact.without)
        let change = abs(diff) < 0.5 ? "The same as without it"
            : "\(ForecastText.money(abs(diff), currency)) \(diff < 0 ? "less" : "more") than without it"
        let cash = ForecastAnswers.answers(result, real: real)[1]
        return ("\(worth): \(ForecastText.money(end(result), currency))", [change, "Lowest cash \(cash.value) \(cash.detail)"])
    }
}

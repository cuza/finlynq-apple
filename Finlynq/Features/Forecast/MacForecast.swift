#if os(macOS)
import SwiftUI

/// Forecast in a wide Mac window (MacForecast.dc.html): the toolbar has the scenario pop-up, Edited, length, money,
/// Freeze, Save and More; the page has the answers, the chart, notes, the comparison and the web's table; Your plan is
/// the inspector.
struct MacForecast: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let result = model.result {
                    ForecastFirstRunCard(model: model)
                    ForecastAnswers(model: model, result: result, tiles: true) { view.sheet = .retireAt }
                }
                ForecastChartCard(model: model, view: view, height: 220, periodPicker: true)
                ForecastNotesStrip(model: model)
                if let comparison = model.comparison, let result = model.result, let other = model.compareResult {
                    MacForecastCompare(model: model, view: view, comparison: comparison, result: result, other: other)
                }
                MacForecastTable(model: model)
            }
            .padding(20)
        }
        .toolbar { toolbar }
        .modifier(MacInspector { MacForecastPlan(model: model, view: view) })
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 10) {
                Menu(model.open?.name ?? "Baseline") {
                    Button("Baseline") { Task { await model.openScenario(nil) } }
                    ForEach(ForecastScenariosSheet.tree(model.scenarios), id: \.0.id) { item, depth in
                        Button(String(repeating: "    ", count: depth) + item.name) { Task { await model.openScenario(item.id) } }
                            .disabled(item.unreadable)
                    }
                    Divider()
                    Button("Save") { view.save(model) }.keyboardShortcut("s").disabled(!model.isDirty)
                    Button("Save As…") { view.sheet = .saveAs }.keyboardShortcut("s", modifiers: [.command, .shift])
                    if model.open?.id != nil { Button("Rename…") { view.rename(model) } }
                    Button("Scenarios and History…") { view.sheet = .scenarios }
                    if model.open?.kind == "variant" { Button("Detach") { Task { await model.detach() } } }
                    Button("Snapshots…") { view.sheet = .snapshots }
                }
                .frame(width: 160)
                if model.isDirty { Text("Edited").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.warning) }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Picker("How far ahead", selection: Binding { model.config?.horizonMonths ?? 60 } set: { model.config?.horizonMonths = $0 }) {
                ForEach(model.horizonOptions, id: \.months) { Text($0.label).tag($0.months) }
            }
            .fixedSize()
        }
        ToolbarItem(placement: .primaryAction) { ForecastMoneyPicker(model: model).fixedSize() }
        ToolbarItem(placement: .primaryAction) {
            Button("Freeze", systemImage: "camera") { view.sheet = .snapshots }.labelStyle(.titleAndIcon)
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Save") { view.save(model) }.buttonStyle(.borderedProminent).disabled(!model.isDirty || model.busy)
        }
        ToolbarItem(placement: .primaryAction) { ForecastMoreMenu(model: model, view: view) }
    }
}

/// Compare under the chart (MacForecastCompare.dc.html): the figures and the lists side by side.
private struct MacForecastCompare: View {
    let model: ForecastModel
    let view: ForecastView
    let comparison: ForecastCompare.Comparison
    let result: ForecastResult
    let other: ForecastResult

    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Compare").font(.headline)
                    Button(model.compareLabel ?? "Nothing") { view.sheet = .compareWith }
                    Button("Stop comparing") { model.compare = nil }.buttonStyle(.borderless)
                    Spacer()
                    Button("Open Compare") { view.page = .compare }.buttonStyle(.borderless)
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForecastCompareFigures(model: model, comparison: comparison, result: result, other: other)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 8) {
                        ForecastCompareLists(comparison: comparison, currency: result.currency,
                                             names: (model.open?.name ?? "Baseline", model.compareLabel ?? "Compared"))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

/// Your plan in the inspector: questions, events and layers with checkboxes, Add Event and Add Layer menus, and the
/// assumptions and birth year inline. Double-click an event or layer to edit it.
private struct MacForecastPlan: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        Form {
            Section {
                Button("Pay Off My Debt Faster…", systemImage: "chart.line.downtrend.xyaxis") { view.sheet = .debtPlan }
                    .disabled(model.result?.loans.isEmpty ?? true)
                Button("Can I Retire At…?", systemImage: "clock") { view.sheet = .retireAt }
                Button("Next 3 Months by Category", systemImage: "calendar") { model.applyThreeMonthPreset() }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your plan").font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                    Text("Every change updates the forecast at once. Save to keep it.").font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            Section {
                ForEach(model.config?.events ?? [], id: \.id) { event in
                    Toggle(isOn: Binding { event.enabled } set: { isOn in
                        var changed = event
                        changed.enabled = isOn
                        model.upsert(changed)
                    }) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(event.label)
                            Text(summary(event)).font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }
                    .onTapGesture(count: 2) { view.sheet = .event(event, isNew: false) }
                    .contextMenu {
                        Button("Edit…") { view.sheet = .event(event, isNew: false) }
                        Button("Delete", role: .destructive) { model.removeEvent(event.id) }
                    }
                }
            } header: {
                HStack {
                    Text("Events")
                    Spacer()
                    Menu("Add Event") {
                        ForEach(ForecastText.kinds, id: \.kind) { kind in
                            Button(kind.title) {
                                let loans = (model.inputs?.loans ?? []).map { "debt:\($0.accountId)" }
                                view.sheet = .event(ForecastText.newEvent(kind.kind, month: model.inputs?.startMonth ?? "2026-01",
                                    loans: loans),
                                                    isNew: true)
                            }
                        }
                    }
                    .fixedSize()
                }
            }
            Section {
                ForEach(model.config?.layers ?? [], id: \.id) { layer in
                    Toggle(isOn: Binding { layer.enabled } set: { isOn in
                        var changed = layer
                        changed.enabled = isOn
                        model.upsert(changed)
                    }) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(layer.label)
                            Text(ForecastText.describe(layer)).font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }
                    .onTapGesture(count: 2) { view.sheet = .layers }
                }
                .onMove { model.moveLayers(from: $0, to: $1) }
            } header: {
                HStack {
                    Text("Where amounts come from")
                    Spacer()
                    Button("Edit Layers…") { view.sheet = .layers }.fixedSize()
                }
            }
            ForecastAssumptionRows(model: model)
            Section {
                LabeledContent("Birth year") {
                    TextField("Year", value: Binding { model.inputs?.birthYear } set: { year in Task { await model.setBirthYear(year) } },
                              format: .number.grouping(.never))
                        .frame(width: 70)
                }
            } footer: {
                Text("Double-click an event or layer to edit it. Birth year is saved to your account, the year only.")
            }
        }
        .formStyle(.grouped)
    }

    private func summary(_ event: ForecastEvent) -> String {
        let loans = model.loanNames
        return ForecastText.summary(event, currency: model.inputs?.currency ?? "USD") { loans[$0] ?? "a loan" }
            + ", " + ForecastText.monthLong(event.month)
    }
}
#endif

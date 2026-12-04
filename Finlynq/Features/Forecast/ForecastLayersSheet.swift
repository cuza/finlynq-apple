import SwiftUI

/// Layers (ForecastLayers.dc.html): where amounts come from, applied top to bottom. On or off, drag to reorder in Edit,
/// swipe to remove, tap to edit, and the six kinds to add.
struct ForecastLayersSheet: View {
    let model: ForecastModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array((model.config?.layers ?? []).enumerated()), id: \.element.id) { index, layer in
                        NavigationLink { ForecastLayerEditor(model: model, draft: layer, isNew: false) } label: { row(index, layer) }
                    }
                    .onMove { model.moveLayers(from: $0, to: $1) }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { model.config?.layers[$0].id }
                        ids.forEach(model.removeLayer)
                    }
                } footer: {
                    Text("Applied top to bottom: a later layer changes what the ones above it give. "
                         + "Tap Edit to drag them into a new order. "
                         + "Loan payments always come from the loan schedule.")
                }
                Section("Add a layer") {
                    ForEach(ForecastText.layerKinds, id: \.kind) { kind in
                        NavigationLink {
                            ForecastLayerEditor(model: model, draft: ForecastText.newLayer(kind.kind), isNew: true)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(kind.title).foregroundStyle(Theme.text)
                                Text(kind.hint).font(.footnote).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                }
            }
            .forecastSheetForm()
            .forecastSheetTitle("Layers")
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                #endif
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func row(_ index: Int, _ layer: ForecastLayer) -> some View {
        HStack(spacing: 12) {
            ForecastMarkerBadge(number: index + 1, color: layer.enabled ? Theme.text : Theme.secondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(layer.label).font(.body.weight(.semibold))
                Text(ForecastText.describe(layer)).font(.footnote).foregroundStyle(Theme.secondary)
            }
            .foregroundStyle(layer.enabled ? Theme.text : Theme.secondary)
            Spacer()
            Toggle(layer.label, isOn: Binding { layer.enabled } set: { isOn in
                var changed = layer
                changed.enabled = isOn
                model.upsert(changed)
            })
            .labelsHidden().tint(Theme.positiveBar)
        }
    }
}

/// Edit layer (ForecastLayerEdit.dc.html): name, how it combines with the layers above, the kind's own rows, and which
/// lines and months it applies to.
struct ForecastLayerEditor: View {
    let model: ForecastModel
    @State var draft: ForecastLayer
    let isNew: Bool
    @Environment(\.dismiss) private var dismiss

    private enum Scope: String { case all, income, spending, chosen }

    var body: some View {
        Form {
            Section {
                LabeledContent("Name") { TextField("Name", text: $draft.label).multilineTextAlignment(.trailing) }
                Picker("With the layers above", selection: $draft.operation) {
                    ForEach(ForecastText.operations(draft.kind), id: \.self) { Text(ForecastText.operationNames[$0] ?? "").tag($0) }
                }
            } footer: { Text(ForecastText.layerHelp(draft.kind)) }
            kindRows
            Section {
                Picker("Applies to", selection: scope) {
                    Text("All").tag(Scope.all); Text("Income").tag(Scope.income); Text("Spending").tag(Scope.spending)
                    Text("Chosen").tag(Scope.chosen)
                }
                .pickerStyle(.segmented).labelsHidden()
                if scope.wrappedValue == .chosen {
                    ForecastLineChecklist(lines: (model.inputs?.lines ?? []).filter { $0.type != .debt },
                                          keys: Binding { draft.scope.lineKeys ?? [] } set: { draft.scope.lineKeys = $0 })
                }
                ForecastOptionalMonthField(title: "From", month: $draft.from, start: model.inputs?.startMonth ?? "2026-01", empty: "Start")
                ForecastOptionalMonthField(title: "To", month: $draft.toMonth, start: draft.from ?? model.inputs?.startMonth ?? "2026-01")
            } header: { Text("Applies to") } footer: { Text("Chosen lists your income and spending lines to tick.") }
            if !isNew {
                Section {
                    Button("Remove layer", role: .destructive) {
                        model.removeLayer(draft.id)
                        dismiss()
                    }
                    .foregroundStyle(Theme.negative)
                }
            }
        }
        .forecastSheetForm()
        .forecastSheetTitle(isNew ? "Add layer" : "Edit layer")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Add" : "Save") {
                    model.upsert(draft)
                    dismiss()
                }
            }
        }
    }

    private var scope: Binding<Scope> {
        Binding {
            if !(draft.scope.lineKeys ?? []).isEmpty { return .chosen }
            if draft.scope.lineTypes == [.income] { return .income }
            if draft.scope.lineTypes == [.expense] { return .spending }
            return .all
        } set: {
            switch $0 {
            case .all: draft.scope = ForecastLayerScope()
            case .income: draft.scope = ForecastLayerScope(lineTypes: [.income])
            case .spending: draft.scope = ForecastLayerScope(lineTypes: [.expense])
            case .chosen: draft.scope = ForecastLayerScope(lineKeys: model.inputs?.lines.first.map { [$0.key] } ?? [])
            }
        }
    }

    @ViewBuilder private var kindRows: some View {
        switch draft.params {
        case .history(let params): history(params)
        case .growth(let params): growth(params)
        case .manual(let params):
            Section("How") {
                ForecastNumberRow(title: draft.operation == .scale ? "Factor" : "Amount", value: Binding { params.amount } set: {
                    draft.params = .manual(.init(amount: $0))
                }, currency: draft.operation == .scale ? nil : model.inputs?.currency)
            }
        case .budgetRealism(let params):
            Section("How") {
                Picker("Months to look back", selection: Binding { params.lookbackMonths } set: {
                    draft.params = .budgetRealism(.init(lookbackMonths: $0, minMonths: params.minMonths))
                }) { ForEach([3, 6, 12], id: \.self) { Text("\($0)").tag($0) } }
                Stepper("Budgeted months needed: \(params.minMonths)", value: Binding { params.minMonths } set: {
                    draft.params = .budgetRealism(.init(lookbackMonths: params.lookbackMonths, minMonths: $0))
                }, in: 1...12)
            }
        case .budget(let params):
            Section {
                Toggle("Carry past the budget months", isOn: Binding { params.carryForwardBeyondHorizon } set: {
                    draft.params = .budget(.init(carryForwardBeyondHorizon: $0))
                })
                .tint(Theme.positiveBar)
            } footer: { Text("Keeps each line's last budget after the months your budget covers.") }
        case .scheduled: EmptyView()
        }
    }

    private func history(_ params: ForecastLayer.History) -> some View {
        Section {
            Picker("Months to look back", selection: Binding { params.lookbackMonths } set: {
                draft.params = .history(.init(lookbackMonths: $0, method: params.method, seasonal: params.seasonal))
            }) { ForEach([3, 6, 12, 24], id: \.self) { Text("\($0)").tag($0) } }
            .pickerStyle(.segmented)
            Picker("Use", selection: Binding { params.method } set: {
                draft.params = .history(.init(lookbackMonths: params.lookbackMonths, method: $0, seasonal: params.seasonal))
            }) { Text("Average").tag("average"); Text("Median").tag("median") }
            .pickerStyle(.segmented)
            Toggle("Seasonal", isOn: Binding { params.seasonal } set: {
                draft.params = .history(.init(lookbackMonths: params.lookbackMonths, method: params.method, seasonal: $0))
            })
            .tint(Theme.positiveBar)
        } header: { Text("How") } footer: {
            Text("Median ignores one-offs. Seasonal uses the same month last year, and needs 12 months or more.")
        }
    }

    private func growth(_ params: ForecastLayer.Growth) -> some View {
        Section("How") {
            ForecastOptionalNumberRow(title: "Rate", value: Binding { params.ratePct } set: {
                draft.params = .growth(.init(ratePct: $0, appliesTo: params.appliesTo))
            }, unit: "% a year", emptyText: "Inflation")
            Picker("Grows", selection: Binding { params.appliesTo } set: {
                draft.params = .growth(.init(ratePct: params.ratePct, appliesTo: $0))
            }) { Text("Every month").tag("all"); Text("Carried only").tag("carried") }
            .pickerStyle(.segmented)
        }
    }
}

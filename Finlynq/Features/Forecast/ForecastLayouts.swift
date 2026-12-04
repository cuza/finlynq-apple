import SwiftUI

extension MacDesignWidth {
    /// MacForecast.dc.html: four answer tiles and the year table with seven columns.
    static let forecast: CGFloat = 960
}

/// iPhone and iPad portrait (Forecast.dc.html): everything in one column.
struct ForecastStack: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let segment = view.segment { SegmentBar("Plan page", options: PlanSegment.options, selection: segment) }
            ForecastScenarioCard(model: model, view: view)
            top
            ForecastPlanSection(model: model, view: view)
            ForecastTableCard(model: model, view: view)
            ForecastFootnote(model: model)
        }
    }

    @ViewBuilder private var top: some View {
        if let result = model.result {
            ForecastFirstRunCard(model: model)
            ForecastAnswers(model: model, result: result) { view.sheet = .retireAt }
            if ForecastFirstRunCard.isShown(model) {
                Text("With most lines blank, income and spending are mostly $0, so these answers only show your loans and balances.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            } else {
                ForecastChartCard(model: model, view: view)
                ForecastNotesStrip(model: model)
                if model.compareResult != nil { ForecastCompareSummary(model: model, view: view) }
            }
        }
    }
}

/// iPhone Duo's open display: the chart and answers on the left, Your plan and the table on the right.
struct ForecastDuoLayout: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let segment = view.segment { SegmentBar("Plan page", options: PlanSegment.options, selection: segment) }
                ForecastScenarioCard(model: model, view: view)
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        if let result = model.result {
                            ForecastFirstRunCard(model: model)
                            ForecastAnswers(model: model, result: result) { view.sheet = .retireAt }
                        }
                        ForecastChartCard(model: model, view: view, height: 200)
                        ForecastNotesStrip(model: model)
                        if model.compareResult != nil { ForecastCompareSummary(model: model, view: view) }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 12) {
                        ForecastPlanSection(model: model, view: view)
                        ForecastTableCard(model: model, view: view)
                        ForecastFootnote(model: model)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
        }
        .refreshable { await model.load() }
        .safeAreaInset(edge: .bottom, spacing: 0) { ForecastSaveBar(model: model, view: view) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Forecast settings", systemImage: "slider.horizontal.3") { view.sheet = .settings }
            }
        }
    }
}

/// iPad landscape (iPadForecast.dc.html): the controls row, four answer tiles, then the chart, notes and table beside
/// Your plan in a rail.
struct ForecastRailLayout: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForecastControlsRow(model: model, view: view)
            if let result = model.result {
                ForecastFirstRunCard(model: model)
                ForecastAnswers(model: model, result: result, tiles: true) { view.sheet = .retireAt }
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    ForecastChartCard(model: model, view: view, height: 230, periodPicker: true)
                    ForecastNotesStrip(model: model)
                    if model.compareResult != nil { ForecastCompareSummary(model: model, view: view) }
                    ForecastTableCard(model: model, view: view)
                    ForecastFootnote(model: model)
                }
                .frame(maxWidth: .infinity)
                Card(padding: 16) { ForecastPlanSection(model: model, view: view, rail: true) }.frame(width: 300)
            }
        }
    }
}

/// iPad landscape's bar: the scenario, Save, Snapshots and the scenario commands.
struct ForecastWideToolbar: ToolbarContent {
    let model: ForecastModel
    let view: ForecastView

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { view.sheet = .scenarios } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.open?.name ?? "Baseline").font(.subheadline.weight(.semibold))
                    if model.isDirty { Text("Not saved").font(.caption2.weight(.semibold)).foregroundStyle(Theme.warning) }
                }
            }
            .accessibilityLabel("Scenario \(model.open?.name ?? "Baseline")\(model.isDirty ? ", not saved" : "")")
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Save") { view.save(model) }.buttonStyle(.borderedProminent).disabled(!model.isDirty || model.busy)
        }
        ToolbarItem(placement: .primaryAction) { Button("Snapshots", systemImage: "camera") { view.sheet = .snapshots } }
        ToolbarItem(placement: .primaryAction) { ForecastMoreMenu(model: model, view: view) }
    }
}

/// The scenario commands: Save As, Rename, History, Detach, Snapshots, Settings and Delete live in Scenarios; this
/// menu reaches them from the bar.
struct ForecastMoreMenu: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            Button("Scenarios…", systemImage: "list.bullet") { view.sheet = .scenarios }
            Button("Save as new scenario…", systemImage: "plus.square.on.square") { view.sheet = .saveAs }
            if model.open?.id != nil { Button("Rename…", systemImage: "pencil") { view.rename(model) } }
            Button("Compare with…", systemImage: "rectangle.split.2x1") { view.sheet = .compareWith }
            Button("Snapshots", systemImage: "camera") { view.sheet = .snapshots }
            Button("Forecast settings", systemImage: "slider.horizontal.3") { view.sheet = .settings }
            Button("Refresh data", systemImage: "arrow.clockwise") { Task { await model.load() } }
        }
    }
}

/// iPhone's Save (decision: a bottom bar, not the scenario card): shown while there are unsaved changes.
struct ForecastSaveBar: View {
    let model: ForecastModel
    let view: ForecastView

    var body: some View {
        if model.isDirty {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Not saved").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning)
                    Text(model.open?.id == nil ? "Save it as a new scenario to keep it" : "Changes to \(model.open?.name ?? "")")
                        .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer()
                Button(model.open?.id == nil ? "Save as…" : "Save") { view.save(model) }
                    .buttonStyle(PrimaryButtonStyle(height: 40)).frame(width: 120).disabled(model.busy)
                    .accessibilityIdentifier("forecastSave")
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(.bar)
        }
    }
}

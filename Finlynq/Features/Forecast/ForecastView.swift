import SwiftUI

/// Forecast (Forecast.dc.html, iPadForecast.dc.html, MacForecast.dc.html): the answers, the balances chart with the
/// events on it, notes, Your plan and the year or month table. iPhone shows it as Plan's fourth segment, iPad and Mac as
/// a Plan item in the sidebar. A narrow column (iPhone, iPad portrait) stacks it; iPhone Duo's open display puts the
/// chart and answers beside the plan and table; iPad landscape puts Your plan in a rail; a wide Mac window has its own
/// toolbar, table and inspector (MacForecast.swift).
struct ForecastView: View {
    var segment: Binding<PlanSegment>?
    @Environment(Session.self) private var session
    @Environment(\.layoutWidth) private var width
    @Environment(\.layoutColumn) private var column
    @State private var model: ForecastModel?
    @State var sheet: Sheet?
    @State var page: Page?
    @State var chartKind = ForecastChart.Kind.balances
    @State var showsAllPeriods = false
    @State private var renameText = ""
    @State private var renaming = false

    enum Sheet: Identifiable {
        case scenarios, saveAs, rename, settings, layers, snapshots, compareWith, picker, retireAt, debtPlan
        case event(ForecastEvent, isNew: Bool)
        case period(Int)

        var id: String {
            switch self {
            case .event(let event, let isNew): "event:\(event.id):\(isNew)"
            case .period(let index): "period:\(index)"
            default: "\(self)"
            }
        }
    }

    enum Page: Hashable { case compare, snapshot(Int) }

    var body: some View {
        Group {
            if let model, model.result != nil {
                layout(model)
            } else if let error = model?.loadError {
                ContentUnavailableView {
                    Label("We couldn't build your forecast", systemImage: "chart.line.uptrend.xyaxis")
                } description: { Text(error) } actions: { Button("Try again") { Task { await model?.load() } } }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.page)
        .navigationTitle(segment == nil ? "Forecast" : "Plan")
        #if os(iOS)
        .rootPageTitle()
        #endif
        .routeDestinations(segment == nil)
        .task(id: session.revision) {
            let model = model ?? ForecastModel.shared(api: session.api, account: "\(session.api.baseURL)|\(session.info?.username ?? "")")
            self.model = model
            await model.load()
            #if DEBUG
            await openDebugRoute(model)
            #endif
        }
        .modifier(ForecastPresenter(model: model, sheet: $sheet, page: $page, renaming: $renaming, renameText: $renameText))
    }

    @ViewBuilder
    private func layout(_ model: ForecastModel) -> some View {
        #if os(macOS)
        if LayoutWidth.fitsMacDesign(width, column: column, needs: MacDesignWidth.forecast) {
            MacForecast(model: model, view: self)
        } else {
            stacked(model)
        }
        #else
        if width == .wide {
            ScrollView { ForecastRailLayout(model: model, view: self).padding(.horizontal, 28).padding(.vertical, 8) }
                .toolbar { ForecastWideToolbar(model: model, view: self) }
        } else {
            ViewThatFits(in: .horizontal) {
                // iPhone Duo open, in portrait (669pt) and beside the sidebar in landscape (about 600pt). iPad portrait
                // beside its sidebar (about 540pt) keeps one column.
                ForecastDuoLayout(model: model, view: self).wideEnough(560)
                stacked(model)
            }
        }
        #endif
    }

    private func stacked(_ model: ForecastModel) -> some View {
        ScrollView {
            ForecastStack(model: model, view: self)
                .padding(.horizontal, width == .compact ? 20 : 28).padding(.top, 4).padding(.bottom, 24)
                .frame(maxWidth: width == .compact ? .infinity : 720)
                .frame(maxWidth: .infinity)
        }
        .refreshable { await model.load() }
        .safeAreaInset(edge: .bottom, spacing: 0) { ForecastSaveBar(model: model, view: self) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Forecast settings", systemImage: "slider.horizontal.3") { sheet = .settings }
            }
        }
    }

    /// Save, or Save As for the Baseline, which can't be saved into.
    func save(_ model: ForecastModel) {
        if model.open?.id == nil { sheet = .saveAs } else { Task { await model.save() } }
    }

    func rename(_ model: ForecastModel) {
        renameText = model.open?.name ?? ""
        renaming = true
    }

    #if DEBUG
    // The forecast debug routes open Retire at 60 (the boards' scenario), then a sheet or page.
    // swiftlint:disable:next cyclomatic_complexity
    private func openDebugRoute(_ model: ForecastModel) async {
        guard let name = DebugRoute.current?.name, name.hasPrefix("forecast"), sheet == nil, page == nil,
              model.open?.id == nil else { return }
        await model.openScenario(1)
        switch name {
        case "forecast-scenarios": sheet = .scenarios
        case "forecast-settings": sheet = .settings
        case "forecast-layers": sheet = .layers
        case "forecast-snapshots": sheet = .snapshots
        case "forecast-picker": sheet = .picker
        case "forecast-month": sheet = .period(0)
        case "forecast-retire-at": sheet = .retireAt
        case "forecast-event":
            if let event = model.config?.events.first(where: { $0.kind == "retire" }) ?? model.config?.events.first {
                sheet = .event(event, isNew: false)
            }
        case "forecast-compare":
            model.compare = .scenario(model.scenarios.first { $0.id != model.open?.id }?.id)
            #if os(iOS)
            page = .compare // The Mac shows the comparison under the chart.
            #endif
        case "forecast-snapshot": page = .snapshot(model.snapshots.first?.id ?? 1)
        case "forecast-conflict": model.conflict = true
        default: break
        }
    }
    #endif
}

/// The forecast's sheets, pushed pages and alerts, on every layout.
private struct ForecastPresenter: ViewModifier {
    let model: ForecastModel?
    @Binding var sheet: ForecastView.Sheet?
    @Binding var page: ForecastView.Page?
    @Binding var renaming: Bool
    @Binding var renameText: String

    func body(content: Content) -> some View {
        if let model {
            content
                .sheet(item: $sheet) { sheetView($0, model) }
                .navigationDestination(item: $page) { page in
                    switch page {
                    case .compare: ForecastComparePage(model: model, sheet: $sheet)
                    case .snapshot(let id): ForecastSnapshotPage(model: model,
                        id: id) { model.compare = .snapshot(id); self.page = .compare }
                    }
                }
                .alert("\(model.open?.name ?? "This scenario") changed somewhere else", isPresented: Binding {
                    model.conflict
                } set: { model.conflict = $0 }) {
                    Button("Save as new…") { sheet = .saveAs }
                    Button("Load the latest") { Task { await model.loadLatest() } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("A newer version was saved on another device or by your assistant after you opened it. "
                         + "Save your changes as a new scenario, or load the latest and drop them.")
                }
                .alert("Couldn't do that", isPresented: Binding { model.error != nil } set: { if !$0 { model.error = nil } }) {
                    Button("OK", role: .cancel) {}
                } message: { Text(model.error ?? "") }
                .alert("Rename scenario", isPresented: $renaming) {
                    TextField("Name", text: $renameText)
                    Button("Cancel", role: .cancel) {}
                    Button("Rename") { Task { await model.rename(renameText.trimmingCharacters(in: .whitespaces)) } }
                }
                .onChange(of: model.compare) { if model.compare == nil, page == .compare { page = nil } }
        } else {
            content
        }
    }

    @ViewBuilder
    // swiftlint:disable:next cyclomatic_complexity
    private func sheetView(_ sheet: ForecastView.Sheet, _ model: ForecastModel) -> some View {
        switch sheet {
        case .scenarios: ForecastScenariosSheet(model: model) { next in present(next) }
        case .saveAs: ForecastSaveAsSheet(model: model)
        case .rename: EmptyView()
        case .settings: ForecastSettingsSheet(model: model)
        case .layers: ForecastLayersSheet(model: model)
        case .snapshots: ForecastSnapshotsSheet(model: model) { id in present(nil); page = .snapshot(id) }
        case .compareWith: ForecastCompareWithSheet(model: model)
        case .picker: ForecastEventPicker(model: model) { event in present(.event(event, isNew: true)) }
        case .retireAt: ForecastRetireAtSheet(model: model)
        case .debtPlan: ForecastDebtPlanSheet(model: model)
        case .event(let event, let isNew): ForecastEventEditor(model: model, draft: event, isNew: isNew)
        case .period(let index): ForecastPeriodSheet(model: model, index: index)
        }
    }

    /// Swaps the open sheet for the next one (Scenarios to Save As, the picker to the event), or opens Rename.
    private func present(_ next: ForecastView.Sheet?) {
        if case .rename = next {
            self.sheet = nil
            renameText = model?.open?.name ?? ""
            renaming = true
            return
        }
        self.sheet = nil
        guard let next else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            self.sheet = next
        }
    }
}

import SwiftUI

/// Your plan: the three questions, the events, and (iPhone) where amounts come from, settings, compare and snapshots,
/// or (the iPad rail) the layers with their switches.
struct ForecastPlanSection: View {
    let model: ForecastModel
    let view: ForecastView
    var rail = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your plan").font(rail ? .title3.weight(.bold) : .title2.weight(.bold)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                Text("Every change updates the forecast at once.").font(.footnote).foregroundStyle(Theme.secondary)
            }
            .padding(.top, rail ? 0 : 12)
            if rail { railQuestions } else { questions }
            header("Events", action: "Add event") { view.sheet = .picker }
            events
            if rail {
                header("Where amounts come from", action: "Add") { view.sheet = .layers }
                railLayers
                Divider()
                link("Settings", ForecastText.horizon(model.config?.horizonMonths ?? 60),
                    symbol: "slider.horizontal.3") { view.sheet = .settings }
            } else {
                Text("Tap an event to edit or turn it off. Touch and hold for more.").font(.footnote).foregroundStyle(Theme.secondary)
                Card(padding: 0) { phoneLinks }
            }
        }
    }

    private func header(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
            Spacer()
            Button(action, systemImage: "plus", action: perform).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
        }
        .padding(.top, 6)
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Start from a question").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    question("Pay off my debt faster", "chart.line.downtrend.xyaxis", disabled: model.result?.loans.isEmpty ?? true) {
                        view.sheet = .debtPlan
                    }
                    Divider().padding(.leading, 62)
                    question("Can I retire at…?", "clock") { view.sheet = .retireAt }
                    Divider().padding(.leading, 62)
                    question("Next 3 months by category", "calendar") { model.applyThreeMonthPreset() }
                }
            }
        }
    }

    private func question(_ title: String, _ symbol: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(symbol: symbol, size: 34)
                Text(title).foregroundStyle(Theme.text)
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary.opacity(0.6))
            }
            .padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.45 : 1)
    }

    private var railQuestions: some View {
        HStack(spacing: 8) {
            railQuestion("Pay off debt faster", "chart.line.downtrend.xyaxis", disabled: model.result?.loans.isEmpty ?? true) {
                view.sheet = .debtPlan
            }
            railQuestion("Can I retire at…?", "clock") { view.sheet = .retireAt }
            railQuestion("Next 3 months", "calendar") { model.applyThreeMonthPreset() }
        }
    }

    private func railQuestion(_ title: String, _ symbol: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).foregroundStyle(Theme.accent)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
            }
            .padding(8).frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .background(Theme.page, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.45 : 1)
    }

    @ViewBuilder private var events: some View {
        // By month, as the chart numbers them.
        let events = stableSorted(model.config?.events ?? []) { $0.month < $1.month ? -1 : $0.month > $1.month ? 1 : 0 }
        if events.isEmpty {
            Text("No events yet. Add a raise, a home, a new loan or retiring to see what it changes.")
                .font(.footnote).foregroundStyle(Theme.secondary)
        } else if rail {
            VStack(spacing: 0) { ForEach(events, id: \.id) { eventRow($0); Divider() } }
        } else {
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                        if index > 0 { Divider().padding(.leading, 50) }
                        eventRow(event).padding(.horizontal, 14).padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func eventRow(_ event: ForecastEvent) -> some View {
        let currency = model.inputs?.currency ?? "USD"
        let loans = model.loanNames
        let summary = ForecastText.summary(event, currency: currency) { loans[$0] ?? "a loan" }
        return Button { view.sheet = .event(event, isNew: false) } label: {
            HStack(spacing: 12) {
                if let number = model.markerNumber(event) {
                    ForecastMarkerBadge(number: number, color: Theme.accent)
                } else {
                    Circle().strokeBorder(Theme.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 18,
                        height: 18)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(event.label).font(.body.weight(.semibold))
                        if !event.enabled { Text("Off").font(.footnote) }
                    }
                    Text(summary + (rail && !event.enabled ? " · off" : "")).font(.footnote).lineLimit(1)
                }
                .foregroundStyle(event.enabled ? Theme.text : Theme.secondary)
                Spacer()
                Text(ForecastText.monthLong(event.month)).font(.subheadline).foregroundStyle(Theme.secondary)
                if !rail { Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondary.opacity(0.6)) }
            }
            .padding(.vertical, rail ? 8 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(event.enabled ? "Turn off" : "Turn on", systemImage: event.enabled ? "eye.slash" : "eye") {
                var changed = event
                changed.enabled.toggle()
                model.upsert(changed)
            }
            Button("Remove", systemImage: "trash", role: .destructive) { model.removeEvent(event.id) }
        }
        .accessibilityAction(named: "Remove") { model.removeEvent(event.id) }
    }

    private var railLayers: some View {
        VStack(spacing: 0) {
            ForEach(model.config?.layers ?? [], id: \.id) { layer in
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(Theme.secondary.opacity(0.6)).accessibilityHidden(true)
                    Button { view.sheet = .layers } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(layer.label).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                            Text(ForecastText.describe(layer)).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    Toggle(layer.label, isOn: Binding { layer.enabled } set: { isOn in
                        var changed = layer
                        changed.enabled = isOn
                        model.upsert(changed)
                    })
                    .labelsHidden().tint(Theme.positiveBar)
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var phoneLinks: some View {
        let config = model.config
        let layers = (config?.layers ?? []).filter(\.enabled).map(\.label)
        let settings = [model.horizonLabel(config?.horizonMonths ?? 60),
                        "\(ForecastText.number(config?.assumptions.inflationPct ?? 0))% inflation",
                        "\(ForecastText.number(config?.assumptions.investmentReturnPct ?? 0))% return",
                        model.inputs?.birthYear.map { "born \($0)" }].compactMap { $0 }
        return VStack(spacing: 0) {
            link("Where amounts come from", layers.isEmpty ? "No layers on" : layers.joined(separator: ", then "),
                symbol: "square.3.layers.3d") {
                view.sheet = .layers
            }
            Divider().padding(.leading, 62)
            link("Settings", settings.joined(separator: ", "), symbol: "slider.horizontal.3") { view.sheet = .settings }
            Divider().padding(.leading, 62)
            link("Compare", model.compareLabel ?? "Nothing yet", symbol: "rectangle.split.2x1") {
                if model.compare == nil { view.sheet = .compareWith } else { view.page = .compare }
            }
            Divider().padding(.leading, 62)
            link("Snapshots", "\(model.snapshots.count) frozen forecast\(model.snapshots.count == 1 ? "" : "s")", symbol: "camera") {
                view.sheet = .snapshots
            }
        }
    }

    private func link(_ title: String, _ detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(symbol: symbol, size: rail ? 28 : 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.text)
                    if !rail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1) }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary.opacity(0.6))
            }
            .padding(.horizontal, rail ? 0 : 14).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

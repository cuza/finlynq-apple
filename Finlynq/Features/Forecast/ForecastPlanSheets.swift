import SwiftUI

/// What happens? (ForecastEventPicker.dc.html): the event kinds in three groups, and Retire on its own. With no loans,
/// Extra loan payment and Refinance are greyed out.
struct ForecastEventPicker: View {
    let model: ForecastModel
    let pick: (ForecastEvent) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ForEach(ForecastText.pickerGroups, id: \.0) { title, kinds in
                    Section {
                        ForEach(kinds, id: \.self) { row($0) }
                    } header: {
                        if title == ForecastText.pickerGroups[0].0 {
                            Text("Pick one. You set the month and amounts next.").textCase(nil).frame(maxWidth: .infinity)
                                .padding(.bottom, 8)
                        }
                        Text(title)
                    }
                }
                Section { row("retire") }
            }
            .forecastSheetForm()
            .forecastSheetTitle("What happens?")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    /// A retirement starts in the January you turn 65 when the birth year is known; anything else next month.
    private func month(_ kind: String) -> String {
        let start = model.inputs?.startMonth ?? "2026-01"
        guard kind == "retire", let birthYear = model.inputs?.birthYear else { return start }
        return max(start, "\(birthYear + 65)-01")
    }

    private func row(_ kind: String) -> some View {
        let info = ForecastText.kind(kind)
        let loans = (model.inputs?.loans ?? []).map { "debt:\($0.accountId)" }
        let needsLoan = kind == "extra_debt_payment" || kind == "refinance"
        return Button {
            pick(ForecastText.newEvent(kind, month: month(kind), loans: loans))
        } label: {
            HStack(spacing: 12) {
                IconTile(symbol: info.symbol, background: kind == "retire" ? Theme.card : Theme.accentTint, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    Text(info.hint).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary.opacity(0.6))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(needsLoan && loans.isEmpty)
        .opacity(needsLoan && loans.isEmpty ? 0.45 : 1)
        .listRowBackground(kind == "retire" ? Theme.accentTint : nil)
    }
}

/// Compare with (ForecastCompareWith.dc.html): nothing, a scenario run on today's data, or a frozen snapshot.
struct ForecastCompareWithSheet: View {
    let model: ForecastModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { row(nil, "Nothing", "Hide the comparison") }
                if let before = model.beforePreset {
                    Section { row(.before, "This scenario \(before.label)", "Your settings before the question you picked") }
                }
                Section {
                    if model.open?.id != nil { row(.scenario(nil), "Baseline", "Built in, run on today's data") }
                    ForEach(ForecastScenariosSheet.tree(model.scenarios).filter { $0.0.id != model.open?.id && !$0.0.unreadable },
                        id: \.0.id) {
                        row(.scenario($0.0.id), $0.0.name, kindText($0.0), depth: $0.1)
                    }
                } header: { Text("Scenarios") } footer: {
                    Text("Scenarios run on today's data, so the difference is only in their settings and events.")
                }
                if !model.snapshots.isEmpty {
                    Section {
                        ForEach(model.snapshots.filter { !$0.unreadable }) { snapshot in
                            row(.snapshot(snapshot.id), snapshot.name,
                                "Frozen \(ForecastText.stamp(snapshot.createdAt, time: false))"
                                + (snapshot.months.map { " · \(ForecastText.horizon($0))" } ?? ""))
                        }
                    } header: { Text("Snapshots") } footer: {
                        Text("A snapshot keeps the numbers it had when it was frozen. Compare one to see what changed since.")
                    }
                }
            }
            .forecastSheetForm()
            .forecastSheetTitle("Compare with")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func kindText(_ item: ForecastScenarioSummary) -> String {
        switch item.parent {
        case .builtin: "Variant of Baseline"
        case .scenario(let id): "Variant of \(model.scenarios.first { $0.id == id }?.name ?? "a scenario")"
        case nil: "Full copy"
        }
    }

    private func row(_ target: ForecastModel.CompareTarget?, _ title: String, _ detail: String, depth: Int = 0) -> some View {
        Button {
            model.compare = target
            dismiss()
        } label: {
            HStack(spacing: 6) {
                if depth > 0 { Image(systemName: "arrow.turn.down.right").font(.footnote).foregroundStyle(Theme.secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.text)
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer()
                if model.compare == target { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Snapshots (ForecastSnapshots.dc.html): freeze what is on screen, and the frozen forecasts to open or delete.
struct ForecastSnapshotsSheet: View {
    let model: ForecastModel
    let openSnapshot: (Int) -> Void
    @State private var name = ""
    @State private var frozen = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Name") { TextField("Name", text: $name).multilineTextAlignment(.trailing) }
                    Button {
                        Task { frozen = await model.freeze(name: name) }
                    } label: {
                        Label(frozen ? "Frozen" : "Freeze this forecast", systemImage: frozen ? "checkmark" : "camera")
                            .frame(maxWidth: .infinity).font(.body.weight(.semibold))
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || model.result == nil || frozen)
                } header: { Text("Freeze what you see now") } footer: {
                    Text("Keeps today's numbers as they are, so later you can compare them with an updated forecast "
                         + "or with what actually happened.")
                }
                Section {
                    ForEach(model.snapshots) { row($0) }
                } header: { Text("Frozen forecasts") } footer: {
                    Text("Tap one to open it read only, with plan vs actual. Swipe left to delete. You can keep up to 50.")
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .forecastSheetForm()
            .forecastSheetTitle("Snapshots")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { if name.isEmpty { name = model.snapshotName } }
            .onChange(of: name) { frozen = false }
        }
    }

    private func row(_ snapshot: ForecastSnapshotSummary) -> some View {
        Button {
            dismiss()
            openSnapshot(snapshot.id)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(snapshot.unreadable ? "Can't be read with your key" : snapshot.name)
                            .foregroundStyle(snapshot.unreadable ? Theme.secondary : Theme.text)
                        if snapshot.createdBy == "assistant" { Image(systemName: "sparkles").font(.caption)
                            .foregroundStyle(Theme.secondary) }
                    }
                    Text(detail(snapshot)).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer()
                if !snapshot.unreadable {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary.opacity(0.6))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(snapshot.unreadable)
        .swipeActions { Button("Delete", role: .destructive) { Task { await model.deleteSnapshot(snapshot.id) } } }
        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.deleteSnapshot(snapshot.id) } } }
    }

    private func detail(_ snapshot: ForecastSnapshotSummary) -> String {
        if snapshot.unreadable { return "Frozen \(ForecastText.stamp(snapshot.createdAt, time: false))" }
        let data = "data of \(ForecastText.stamp(snapshot.inputsAsOf, time: false))"
        let length = snapshot.months.map { " · \(ForecastText.horizon($0))" } ?? ""
        return "\(ForecastText.stamp(snapshot.createdAt, time: false)) · \(data)\(length)"
    }
}

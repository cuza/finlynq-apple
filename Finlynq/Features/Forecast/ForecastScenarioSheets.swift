import SwiftUI

/// Scenarios (ForecastScenarios.dc.html): the built-in Baseline and the saved scenarios with their variants under them,
/// then the open scenario's commands. Switching with unsaved changes asks first.
struct ForecastScenariosSheet: View {
    let model: ForecastModel
    /// Opens another sheet from here: Save As or Rename.
    let present: (ForecastView.Sheet) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var switchTo: Int??
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row(id: nil, name: "Baseline", detail: "Built in: your budgets and loans", depth: 0)
                    ForEach(ForecastScenariosSheet.tree(model.scenarios), id: \.0.id) { item, depth in
                        row(id: item.id, name: item.unreadable ? "Can't be read with your key" : item.name,
                            detail: detail(item), depth: depth, assistant: item.updatedBy == "assistant")
                            .disabled(item.unreadable)
                    }
                } footer: {
                    Text("Changes to a scenario flow into its variants."
                        + (model.isDirty ? " You have unsaved changes: switching asks first." : ""))
                }
                if let open = model.open { commands(open) }
            }
            .forecastSheetForm()
            .forecastSheetTitle("Scenarios")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Discard unsaved changes?", isPresented: Binding { switchTo != nil } set: { if !$0 { switchTo = nil } },
                                titleVisibility: .visible) {
                Button("Discard and switch", role: .destructive) { if let target = switchTo { switchScenario(target) } }
            } message: {
                Text("Your changes to \(model.open?.name ?? "this scenario") haven't been saved.")
            }
            .confirmationDialog("Delete \(model.open?.name ?? "")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete scenario", role: .destructive) { Task { if await model.deleteOpen() { dismiss() } } }
            } message: {
                Text("Its saved versions go too. Snapshots frozen from it stay.")
            }
        }
    }

    /// Scenarios in tree order: each full scenario, then its variants indented under it.
    static func tree(_ scenarios: [ForecastScenarioSummary]) -> [(ForecastScenarioSummary, Int)] {
        func walk(_ parent: ForecastScenarioParent?, _ depth: Int) -> [(ForecastScenarioSummary, Int)] {
            scenarios.filter { $0.parent == parent }.sorted { $0.name < $1.name }
                .flatMap { [($0, depth)] + walk(.scenario(id: $0.id), depth + 1) }
        }
        return walk(.builtin, 1) + walk(nil, 0)
    }

    private func detail(_ item: ForecastScenarioSummary) -> String {
        var parts: [String] = []
        switch item.parent {
        case .builtin: parts.append("Variant of Baseline")
        case .scenario(let id): parts.append("Variant of \(model.scenarios.first { $0.id == id }?.name ?? "a scenario")")
        case nil: parts.append("Full copy")
        }
        if item.updatedBy == "assistant" { parts.append("last changed by your assistant") }
        if item.id == model.open?.id, model.isDirty { parts.append("Not saved") }
        return parts.joined(separator: " · ")
    }

    private func row(id: Int?, name: String, detail: String, depth: Int, assistant: Bool = false) -> some View {
        Button {
            guard id != model.open?.id else { return }
            if model.isDirty { switchTo = .some(id) } else { switchScenario(id) }
        } label: {
            HStack(spacing: 6) {
                if depth > 0 { Image(systemName: "arrow.turn.down.right").font(.footnote).foregroundStyle(Theme.secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(name).font(.body.weight(id == model.open?.id ? .semibold : .regular)).foregroundStyle(Theme.text)
                        if assistant { Image(systemName: "sparkles").font(.caption).foregroundStyle(Theme.secondary) }
                    }
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer()
                if id == model.open?.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
            .padding(.leading, CGFloat(max(0, depth - 1)) * 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(id == model.open?.id ? .isSelected : [])
    }

    private func switchScenario(_ id: Int?) {
        switchTo = nil
        Task { await model.openScenario(id) }
    }

    @ViewBuilder
    private func commands(_ open: ForecastModel.Open) -> some View {
        let variants = model.variants(of: open.id)
        Section {
            if open.id != nil {
                Button("Save changes", systemImage: "square.and.arrow.down") { Task { await model.save() } }.disabled(!model.isDirty)
            }
            Button("Save as new scenario…", systemImage: "plus.square.on.square") { present(.saveAs) }
            if open.id != nil {
                Button("Rename…", systemImage: "pencil") { present(.rename) }
                NavigationLink { ForecastHistorySheet(model: model) } label: {
                    LabeledContent { Text("\(open.version) version\(open.version == 1 ? "" : "s")") } label: {
                        Label("History", systemImage: "clock.arrow.circlepath").foregroundStyle(Theme.accent)
                    }
                }
                if open.kind == "variant" {
                    Button("Detach from \(parentName(open))", systemImage: "arrow.triangle.branch") { Task { await model.detach() } }
                }
                Button("Delete scenario…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    .disabled(!variants.isEmpty)
            }
        } header: {
            Text(open.name)
        } footer: {
            if !variants.isEmpty {
                let names = variants.map(\.name).joined(separator: ", ")
                Text("\(open.name) has a variant, so delete or detach \(names) before you can delete it.")
            } else if open.id == nil {
                Text("The Baseline is built in and can't be renamed or deleted. Save it as a new scenario to keep your changes.")
            }
        }
    }

    private func parentName(_ open: ForecastModel.Open) -> String {
        switch open.parent {
        case .scenario(let id): model.scenarios.first { $0.id == id }?.name ?? "its parent"
        default: "Baseline"
        }
    }
}

/// Save as new scenario (ForecastSaveAs.dc.html): a name, and a variant of what is open or a full copy.
struct ForecastSaveAsSheet: View {
    let model: ForecastModel
    @State private var name = ""
    @State private var asVariant = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let parent = model.open?.name ?? "Baseline"
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: $name) }
                Section {
                    ForecastChoiceRow(title: "A variant of \(parent)",
                                      detail: "Stores only your changes, so later changes to \(parent) flow into it.",
                                      selected: asVariant) { asVariant = true }
                    ForecastChoiceRow(title: "A full copy", detail: "Stands on its own. Later changes to \(parent) don't reach it.",
                                      selected: !asVariant) { asVariant = false }
                } header: { Text("Save it as") } footer: {
                    Text("Your unsaved changes go into the new scenario. \(parent) stays as it was last saved.")
                }
            }
            .forecastSheetForm()
            .forecastSheetTitle("Save as new scenario")
            .forecastSheetButtons(disabled: name.trimmingCharacters(in: .whitespaces).isEmpty || model.busy) { dismiss() } action: {
                Task { if await model.saveAs(name: name.trimmingCharacters(in: .whitespaces), asVariant: asVariant) { dismiss() } }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }
}

/// History (ForecastHistory.dc.html): every kept version, newest first. Put back saves an old one as a new version.
struct ForecastHistorySheet: View {
    let model: ForecastModel
    @State private var revisions: [ForecastRevision]?

    var body: some View {
        Form {
            Section {
                if let revisions {
                    ForEach(revisions) { revision in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Version \(revision.version)\(revision.updatedBy == "assistant" ? " · your assistant" : "")")
                                    .font(.body.weight(.semibold))
                                Text([revision.summary, ForecastText.stamp(revision.createdAt)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            if revision.version == model.open?.version {
                                Text("Current").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
                            } else {
                                Button("Put back") {
                                    Task { if await model.revert(to: revision.version) { self.revisions = await model.revisions() } }
                                }
                                    .buttonStyle(.bordered).tint(Theme.accent)
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            } footer: {
                Text("Put back saves that version again as version \((model.open?.version ?? 0) + 1), so nothing in this list is lost. "
                     + "Finlynq keeps the newest 50 versions.")
            }
        }
        .forecastSheetForm()
        .forecastSheetTitle("History")
        .task { revisions = await model.revisions() }
    }
}

import SwiftUI

/// The notes strip: blank lines (with Fill blanks from my history and a link to next month's budget), warnings, and
/// lines left out, folded behind "N more notes". Dismissing hides it until a new note appears (this device only).
struct ForecastNotesStrip: View {
    let model: ForecastModel
    @State private var expanded = false

    struct Note: Hashable {
        let key: String
        let warn: Bool
        let text: String
    }

    struct Notes {
        var blank: [ForecastResult.BlankLine] = []
        var notes: [Note] = []
        var keys: [String] = []
    }

    static func notes(_ model: ForecastModel) -> Notes {
        guard let result = model.result, let config = model.config, let inputs = model.inputs else { return Notes() }
        let blank = config.layers.contains { $0.kind == "budget" && $0.enabled } ? result.blankLines : []
        let notes = result.warnings.map { Note(key: "warn:\($0.code):\($0.ref ?? ""):\($0.message)", warn: true, text: $0.message) }
            + inputs.leftOut.map { Note(key: "left:\($0.key):\($0.reason)", warn: false, text: "\($0.label): \($0.reason)") }
        return Notes(blank: blank, notes: notes, keys: ForecastBlankLines.noteKeys(blank: blank.map(\.key), notes: notes.map(\.key)))
    }

    var body: some View {
        let all = Self.notes(model)
        let (blank, notes, keys) = (all.blank, all.notes, all.keys)
        if ForecastBlankLines.areNotesDismissed(keys, dismissed: model.dismissedNotes) {
            let count = notes.count + (blank.isEmpty ? 0 : 1)
            HStack(spacing: 4) {
                Text("\(count) forecast \(count == 1 ? "note is" : "notes are") hidden.")
                Button("Show") { model.dismissedNotes = [] }.foregroundStyle(Theme.accent)
            }
            .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
        } else if !blank.isEmpty || !notes.isEmpty {
            strip(blank, notes, keys)
        }
    }

    private func strip(_ blank: [ForecastResult.BlankLine], _ notes: [Note], _ keys: [String]) -> some View {
        let warn = !blank.isEmpty || notes.contains(where: \.warn)
        let rest = blank.isEmpty ? Array(notes.dropFirst()) : notes
        let start = model.inputs?.startMonth ?? ""
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: warn ? "exclamationmark.triangle" : "info.circle")
                Group {
                    if blank.isEmpty {
                        Text(notes.first?.text ?? "")
                    } else {
                        Text("\(blank.count) \(blank.count == 1 ? "line has" : "lines have") nothing to forecast from "
                             + "\(ForecastText.monthLong(start)) on, so \(blank.count == 1 ? "it stays" : "they stay") blank: ")
                                 .fontWeight(.semibold)
                            + Text(Self.names(blank.map(\.label)) + ".")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Hide notes", systemImage: "xmark") { model.dismissedNotes = keys }.labelStyle(.iconOnly)
            }
            HStack(spacing: 12) {
                if !blank.isEmpty, let config = model.config, !ForecastQuickFill.hasHistoryFill(config) {
                    Button("Fill blanks from my history") { model.fillFromHistory() }
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                        .overlay(Capsule().strokeBorder(Theme.warning.opacity(0.4)))
                }
                if !blank.isEmpty {
                    NavigationLink(value: AppRoute.budget) { Text("Budget \(ForecastText.monthName(start)) onward").underline() }
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
                if !rest.isEmpty {
                    Button(expanded ? "Fewer notes" : "\(rest.count) more note\(rest.count == 1 ? "" : "s")") { expanded.toggle() }
                        .font(.subheadline)
                }
            }
            .buttonStyle(.plain)
            if expanded { ForEach(rest, id: \.self) { Text($0.text).font(.footnote) } }
        }
        .font(.subheadline)
        .foregroundStyle(warn ? Theme.warning : Theme.secondary)
        .padding(14)
        .background(warn ? Theme.warningTint : Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// "Gifts and Travel", "A, B, C and 2 more".
    static func names(_ names: [String], max: Int = 3) -> String {
        let shown = Array(names.prefix(max))
        if names.count > max { return "\(shown.joined(separator: ", ")) and \(names.count - max) more" }
        if shown.count <= 1 { return shown.joined() }
        return "\(shown.dropLast().joined(separator: ", ")) and \(shown[shown.count - 1])"
    }
}

/// The first visit with most lines blank (ForecastFirstRun.dc.html): use the last 12 months, set budgets first, or
/// leave the blanks.
struct ForecastFirstRunCard: View {
    let model: ForecastModel
    @State private var preview: ForecastQuickFill.Preview?

    static func isShown(_ model: ForecastModel) -> Bool {
        guard let inputs = model.inputs, let config = model.config, let result = model.result else { return false }
        return !model.firstRunDismissed && ForecastQuickFill.isMostlyBlank(inputs, config, result)
    }

    var body: some View {
        if Self.isShown(model), let result = model.result, let inputs = model.inputs {
            Card(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        Text("How should we fill in the months ahead?").font(.title3.weight(.bold))
                        Spacer()
                        Button("Close", systemImage: "xmark") { model.firstRunDismissed = true }.labelStyle(.iconOnly)
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.circle)
                    }
                    Text("The forecast starts from today's balances and your loans, but \(result.blankLines.count) of "
                         + "\(ForecastQuickFill.valueableLines(inputs).count) income and spending lines have no budget from "
                         + "\(ForecastText.monthLong(inputs.startMonth)) on, so they are blank.")
                        .foregroundStyle(Theme.secondary)
                    option("Use my last 12 months", "Each blank line gets its average from your transactions. Budgets you set still win.",
                           extra: preview.map { "Fills \($0.filled) lines, about "
                               + "\(ForecastText.money($0.monthlyIncome, inputs.currency)) in and "
                               + "\(ForecastText.money($0.monthlySpending, inputs.currency)) out a month" }, recommended: true) {
                        model.fillFromHistory()
                    }
                    NavigationLink(value: AppRoute.budget) {
                        optionLabel("Set budgets first",
                            "Plan each category from \(ForecastText.monthLong(inputs.startMonth)) on, then come back. "
                                    + "Best if your recent months were unusual.", extra: nil, recommended: false)
                    }
                    .buttonStyle(.plain)
                    option("Leave blanks as they are", "Only budgeted lines count. You can fill them any time in Settings.",
                           extra: nil, recommended: false) { model.firstRunDismissed = true }
                }
            }
            .task(id: model.config) {
                guard let config = model.config, let before = model.result,
                      let after = await model.preview(ForecastQuickFill.withHistoryFill(config)) else { return }
                preview = ForecastQuickFill.preview(before: before, after: after)
            }
        }
    }

    private func option(_ title: String, _ detail: String, extra: String?, recommended: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { optionLabel(title, detail, extra: extra, recommended: recommended) }.buttonStyle(.plain)
    }

    private func optionLabel(_ title: String, _ detail: String, extra: String?, recommended: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.body.weight(.bold)).foregroundStyle(Theme.text)
                Spacer()
                if recommended { Chip(text: "Recommended", tint: .white, background: Theme.accent) }
            }
            Text(detail).font(.subheadline).foregroundStyle(Theme.text)
            if let extra { Text(extra).font(.footnote).foregroundStyle(Theme.secondary) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(recommended ? Theme.accentTint : Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(recommended ? Theme.accent : Theme.fill,
                                                                                   lineWidth: recommended ? 1.5 : 1))
        .contentShape(Rectangle())
    }
}

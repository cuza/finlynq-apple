import SwiftUI

/// Setup's Categories step (SetupCategories.dc.html, MacSetup.dc.html): the web's starter categories with a switch, on
/// by default, then the first budget, a month.
struct SetupCategoriesStep: View {
    @Binding var model: SetupModel
    @Environment(Session.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Add starter categories", isOn: $model.addsStarterCategories)
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                Divider()
                starterGroup("Income", type: "I", tint: Theme.positive, background: Theme.positiveTint)
                starterGroup("Spending", type: "E", tint: Theme.text, background: Theme.fill.opacity(0.6))
            }
            .padding(16)
            .settingsCard()
            Text("A first budget, a month").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 4).padding(.top, 12)
            budgetCard
            Text("Amounts in \(session.currency). Set one to 0 to skip it. Fine-tune them any time in Plan.")
                .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
        }
    }

    private func starterGroup(_ title: String, type: String, tint: Color, background: Color) -> some View {
        let names = SetupModel.starterCategories.filter { $0.type == type }.map(\.name)
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(title) \u{00B7} \(names.count)").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
            FlowLayout(spacing: 6) {
                ForEach(names, id: \.self) { name in
                    Text(name).font(.footnote).foregroundStyle(tint)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(background, in: Capsule())
                }
            }
        }
        .opacity(model.addsStarterCategories ? 1 : 0.4)
        .accessibilityElement(children: .combine)
    }

    private var budgetCard: some View {
        VStack(spacing: 0) {
            ForEach(SetupModel.budgetPresets, id: \.name) { preset in
                HStack {
                    Text(preset.name).font(.subheadline.weight(.medium)).foregroundStyle(Theme.text)
                    Spacer()
                    TextField("0", value: Binding { model.budget[preset.name] ?? 0 } set: { model.budget[preset.name] = $0 },
                              format: .number.precision(.fractionLength(0...2)))
                        .multilineTextAlignment(.trailing).monospacedDigit()
                        .frame(width: 110)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                        .accessibilityLabel("\(preset.name) a month")
                }
                .frame(minHeight: 48)
                if preset.name != SetupModel.budgetPresets.last?.name { Divider() }
            }
        }
        .padding(.horizontal, 16)
        .settingsCard()
    }
}

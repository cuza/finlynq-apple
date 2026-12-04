import SwiftUI

/// Compare (ForecastCompare.dc.html, iPadForecastCompare.dc.html): this forecast and the compared one as column heads,
/// the answers side by side with the difference under them, the chart with the compared one dotted, when things
/// happen, and where the totals differ most. A compared snapshot adds plan vs actual beside it on iPad.
struct ForecastComparePage: View {
    let model: ForecastModel
    @Binding var sheet: ForecastView.Sheet?
    @Environment(\.layoutWidth) private var width

    var body: some View {
        ScrollView {
            if let comparison = model.comparison, let result = model.result, let other = model.compareResult {
                let main = VStack(alignment: .leading, spacing: 12) {
                    picker
                    heads
                    ForecastCompareFigures(model: model, comparison: comparison, result: result, other: other)
                    Card(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForecastChart(model: model, height: 220)
                            ForecastLegend(model: model)
                        }
                    }
                    ForecastCompareLists(comparison: comparison, currency: result.currency, names: names)
                }
                if width == .wide, let planActual = model.planActual {
                    HStack(alignment: .top, spacing: 16) {
                        main.frame(maxWidth: .infinity)
                        ForecastPlanActualCard(data: planActual, currency: result.currency).frame(width: 300)
                    }
                    .padding(.horizontal, 28).padding(.vertical, 8)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        main
                        if let planActual = model.planActual { ForecastPlanActualCard(data: planActual, currency: result.currency) }
                    }
                    .padding(.horizontal, width == .compact ? 20 : 28).padding(.bottom, 24)
                    .frame(maxWidth: width == .compact ? .infinity : 720).frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 12) {
                    picker
                    if model.compare != nil { ProgressView() } else {
                        Text("Pick a scenario or snapshot to compare with.").foregroundStyle(Theme.secondary)
                    }
                }
                .padding(20)
            }
        }
        .background(Theme.page)
        .pushedPageTitle("Compare")
    }

    private var names: (String, String) { (model.open?.name ?? "Baseline", model.compareLabel ?? "Compared") }

    private var picker: some View {
        Button { sheet = .compareWith } label: {
            Card(padding: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Compare with").font(.footnote).foregroundStyle(Theme.secondary)
                        Text(model.compareLabel ?? "Nothing").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").foregroundStyle(Theme.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var heads: some View {
        let frozen: Bool = if case .snapshot = model.compare { true } else { false }
        return HStack(spacing: 10) {
            head("This forecast", names.0, model.isDirty ? "with unsaved changes" : "today's data", color: Theme.accent, dashed: false,
                 warn: model.isDirty)
            head("Compared", names.1, frozen ? "frozen numbers" : "scenario, today's data", color: Theme.secondary, dashed: true,
                warn: false)
        }
    }

    // swiftlint:disable:next function_parameter_count
    private func head(_ title: String, _ name: String, _ detail: String, color: Color, dashed: Bool, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(Theme.secondary)
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Text(detail).font(.caption).foregroundStyle(warn ? Theme.warning : Theme.secondary).lineLimit(1)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .top) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(color, style: StrokeStyle(lineWidth: dashed ? 1.5 : 0, dash: dashed ? [4, 3] : []))
        }
        .overlay(alignment: .top) { if !dashed { Capsule().fill(color).frame(height: 3).padding(.horizontal, 10) } }
    }
}

/// The answers of both forecasts, each with the difference under it.
struct ForecastCompareFigures: View {
    let model: ForecastModel
    let comparison: ForecastCompare.Comparison
    let result: ForecastResult
    let other: ForecastResult

    var body: some View {
        let currency = result.currency
        let mine = ForecastAnswers.answers(result, real: model.real)
        let theirs = ForecastAnswers.answers(other, real: model.real)
        let diff = comparison.endNetWorth.diff ?? 0
        // Only news when this forecast doesn't go below zero in the same month.
        let mineNegative = result.milestones.first { $0.kind == .cashNegative }?.month
        let otherNegative = other.milestones.first { $0.kind == .cashNegative && $0.month != mineNegative }
        let runsOut = other.retirement?.runsOutMonth
        let end = comparison.endNetWorth
        Card(padding: 0) {
            VStack(spacing: 0) {
                figure("Net worth in \(end.month.map(ForecastText.monthLong) ?? "the end")",
                       end.valueA.map { ForecastText.money($0, currency) } ?? "\u{2013}",
                       end.valueB.map { ForecastText.money($0, currency) } ?? "\u{2013}",
                       note: abs(diff) < 0.5 ? "Same"
                            : "Compared has \(ForecastText.money(abs(diff), currency)) \(diff < 0 ? "less" : "more")",
                       bad: diff < 0)
                Divider().padding(.leading, 14)
                figure("Retirement", mine[3].value, theirs[3].value,
                       note: runsOut.map { "Investments run out in \(ForecastText.monthLong($0))" }
                           ?? (mine[3].value == theirs[3].value ? "Same" : theirs[3].detail),
                       bad: runsOut != nil ? true : nil)
                Divider().padding(.leading, 14)
                figure("Lowest cash", mine[1].value, theirs[1].value,
                       note: otherNegative.map { "Compared goes below zero from \(ForecastText.monthLong($0.month))" }
                           ?? (mine[1].value == theirs[1].value ? "Same" : theirs[1].detail),
                       bad: otherNegative != nil ? true : nil)
                Divider().padding(.leading, 14)
                figure("Loan interest", ForecastText.money(comparison.interest.valueA, currency),
                       ForecastText.money(comparison.interest.valueB, currency),
                       note: abs(comparison.interest.diff) < 0.5 ? "Same" : ForecastText.signed(comparison.interest.diff, currency),
                       bad: comparison.interest.diff > 0.5)
            }
        }
        if let first = comparison.months.first, let last = comparison.endNetWorth.month {
            Text("A difference is the compared forecast minus this one, over \(ForecastText.monthLong(first)) to "
                 + "\(ForecastText.monthLong(last)), the months both cover.")
                .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
        }
    }

    /// `bad` colors the note red or green; nil leaves a neutral note grey.
    private func figure(_ label: String, _ mine: String, _ theirs: String, note: String, bad: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(Theme.secondary)
            HStack {
                Text(mine).frame(maxWidth: .infinity, alignment: .leading)
                Text(theirs).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.title3.weight(.bold)).foregroundStyle(Theme.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(note).font(.footnote.weight(.semibold))
                .foregroundStyle(note == "Same" || bad == nil ? Theme.secondary : bad == true ? Theme.negative : Theme.positive)
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}

/// When things happen, and where the totals differ most.
struct ForecastCompareLists: View {
    let comparison: ForecastCompare.Comparison
    let currency: String
    let names: (String, String)

    var body: some View {
        if !comparison.milestones.isEmpty {
            Text("When things happen").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.horizontal, 4)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(comparison.milestones.enumerated()), id: \.offset) { index, milestone in
                        if index > 0 { Divider().padding(.leading, 14) }
                        let change = Self.shift(milestone)
                        pair(milestone.label, milestone.monthA.map(ForecastText.monthLong) ?? "\u{2013}",
                             milestone.monthB.map(ForecastText.monthLong) ?? "\u{2013}", change.text,
                             color: change.bad ? Theme.negative : Theme.text)
                    }
                }
            }
        }
        let lines = comparison.lines.filter { abs($0.diff ?? 0) >= 0.5 }.sorted { abs($0.diff ?? 0) > abs($1.diff ?? 0) }.prefix(6)
        if !lines.isEmpty {
            Text("Where the totals differ most").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.horizontal,
                4)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.key) { index, line in
                        if index > 0 { Divider().padding(.leading, 14) }
                        let diff = line.diff ?? 0
                        let better = line.type == .income ? diff > 0 : diff < 0
                        pair(line.label, line.totalA.map { ForecastText.money($0, currency) } ?? "\u{2013}",
                             line.totalB.map { ForecastText.money($0, currency) } ?? "\u{2013}", ForecastText.signed(diff, currency),
                             color: better ? Theme.positive : Theme.negative,
                             kind: line.type == .income ? "Income" : line.type == .debt ? "Debt" : "Spending")
                    }
                }
            }
            Text("Green is better for you in the compared forecast, red is worse.").font(.footnote).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 4)
        }
    }

    private func pair(_ label: String, _ mine: String, _ theirs: String, _ change: String, color: Color, kind: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                if let kind { Text(kind).font(.caption).foregroundStyle(Theme.secondary) }
                Spacer()
                Text(change).font(.subheadline.weight(.semibold)).foregroundStyle(color).monospacedDigit()
            }
            HStack {
                Text(mine).frame(maxWidth: .infinity, alignment: .leading)
                Text(theirs).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.subheadline).foregroundStyle(Theme.text).monospacedDigit()
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }

    /// "Same month", "3 years earlier", "Only in compared".
    static func shift(_ milestone: ForecastCompare.MilestoneShift) -> (text: String, bad: Bool) {
        guard let monthA = milestone.monthA else { return ("Only in compared", milestone.kind.isBad) }
        guard let monthB = milestone.monthB else { return ("Only in this one", !milestone.kind.isBad) }
        let months = ForecastLayers.monthsBetween(monthA, monthB)
        if months == 0 { return ("Same month", false) }
        let span = abs(months) % 12 == 0 ? "\(abs(months) / 12) year\(abs(months) == 12 ? "" : "s")"
            : "\(abs(months)) month\(abs(months) == 1 ? "" : "s")"
        let later = months > 0
        return ("\(span) \(later ? "later" : "earlier")", milestone.kind.isBad ? !later : later)
    }
}

extension ForecastMilestone.Kind {
    /// Cash going negative, investments running out and money running out are bad news; sooner is worse.
    var isBad: Bool { self == .cashNegative || self == .investmentsDepleted || self == .moneyRunsOut }
}

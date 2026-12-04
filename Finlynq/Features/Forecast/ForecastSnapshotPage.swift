import Charts
import SwiftUI

/// A frozen snapshot, read only (ForecastSnapshot.dc.html): its answers, the net worth it planned against what
/// happened, plan vs actual for its finished months, Compare with today's forecast, and Delete.
struct ForecastSnapshotPage: View {
    let model: ForecastModel
    let id: Int
    let compareWithToday: () -> Void
    @Environment(\.layoutWidth) private var width
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: ForecastSnapshotDetail?
    @State private var actual: [(month: String, value: Double)] = []
    @State private var failed: String?
    @State private var confirmingDelete = false

    var body: some View {
        ScrollView {
            if let snapshot, let result = snapshot.result {
                content(snapshot, result).padding(.horizontal, width == .compact ? 20 : 28).padding(.bottom, 24)
                    .frame(maxWidth: width == .compact ? .infinity : 720).frame(maxWidth: .infinity)
            } else if let failed {
                Text(failed).foregroundStyle(Theme.secondary).padding(20)
            } else {
                ProgressView().padding(40)
            }
        }
        .background(Theme.page)
        .pushedPageTitle(snapshot?.name ?? "Snapshot")
        .task { await load() }
        .confirmationDialog("Delete \(snapshot?.name ?? "this snapshot")?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete snapshot", role: .destructive) { Task { if await model.deleteSnapshot(id) { dismiss() } } }
        } message: { Text("A deleted snapshot can't be brought back.") }
    }

    private func load() async {
        do {
            let detail = try await model.api.forecastSnapshot(id: id)
            snapshot = detail
            if detail.result == nil { failed = "This snapshot can't be read with your current key." }
            guard let start = detail.result?.startMonth,
                  let history = try? await model.api.netWorthHistory(period: "all") else { return }
            var byMonth: [String: Double] = [:]
            for point in history.series where String(point.date.prefix(7)) >= start { byMonth[String(point.date.prefix(7))] = point.value }
            actual = byMonth.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        } catch {
            failed = error.localizedDescription
        }
    }

    private func content(_ snapshot: ForecastSnapshotDetail, _ result: ForecastResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Frozen \(ForecastText.stamp(snapshot.createdAt, time: false)) · "
                     + "data of \(ForecastText.stamp(snapshot.inputsAsOf, time: false))"
                     + " · \(ForecastText.horizon(result.months.count))")
            } icon: { Image(systemName: "lock") }
            .font(.footnote).foregroundStyle(Theme.secondary)
            Label("A snapshot keeps the numbers it had when you froze it. It never changes, so you can see how things turned out.",
                  systemImage: "info.circle")
                .font(.subheadline).foregroundStyle(Theme.accent)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            ForecastAnswers(model: model, result: result, live: false)
            chart(result)
            if let inputs = model.inputs {
                ForecastPlanActualCard(data: ForecastCompare.planVsActual(result, inputs), currency: result.currency)
            }
            Button(action: compareWithToday) {
                Label("Compare with today's forecast", systemImage: "rectangle.split.2x1").font(.body.weight(.semibold))
            }
            .buttonStyle(PrimaryButtonStyle())
            Button("Delete snapshot", role: .destructive) { confirmingDelete = true }
                .font(.body.weight(.semibold)).foregroundStyle(Theme.negative).frame(maxWidth: .infinity).padding(.vertical, 8)
        }
    }

    private func chart(_ result: ForecastResult) -> some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Net worth").font(.headline)
                Chart {
                    ForEach(result.months.indices, id: \.self) { index in
                        LineMark(x: .value("Month", ForecastChart.date(result.months[index])), y: .value("Planned",
                            result.balances.netWorth[index]),
                                 series: .value("Series", "Planned"))
                            .foregroundStyle(Theme.secondary).lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 4]))
                    }
                    ForEach(actual, id: \.month) { point in
                        LineMark(x: .value("Month", ForecastChart.date(point.month)), y: .value("Actual", point.value),
                                 series: .value("Series", "What happened"))
                            .foregroundStyle(Theme.accent).lineStyle(StrokeStyle(lineWidth: 2.5))
                    }
                }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(amount.compactMoney(result.currency)) } }
                } }
                .frame(height: 180)
                .accessibilityLabel("Net worth planned and what happened")
                HStack(spacing: 8) {
                    legend("Planned", Theme.secondary)
                    legend("What happened", Theme.accent)
                }
            }
        }
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 14, height: 2)
            Text(name).font(.footnote)
        }
        .padding(.horizontal, 10).padding(.vertical, 5).overlay(Capsule().strokeBorder(Theme.fill))
    }
}

/// Plan vs actual: what a snapshot planned for its finished months against what happened, biggest differences first.
struct ForecastPlanActualCard: View {
    let data: ForecastCompare.PlanVsActual
    let currency: String

    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Plan vs actual").font(.title3.weight(.bold))
                    Text(subtitle).font(.footnote).foregroundStyle(Theme.secondary)
                }
                if data.months.isEmpty {
                    Text("None of its months have finished yet. Come back next month.")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                } else {
                    HStack(spacing: 10) {
                        tile("Income", data.actualIncome, data.actualIncome - data.plannedIncome, higherIsGood: true)
                        tile("Spending", data.actualSpending, data.actualSpending - data.plannedSpending, higherIsGood: false)
                    }
                    table
                }
                if data.skipped > 0 {
                    Text("\(data.skipped) planned line\(data.skipped == 1 ? "" : "s") (debt payments and events) "
                         + "have no actual to compare with here.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    private var subtitle: String {
        guard let first = data.months.first, let last = data.months.last else { return "What it planned, against what happened" }
        return "What it planned for \(ForecastText.monthName(first)) to \(ForecastText.monthLong(last)), the months that have finished"
    }

    private func tile(_ title: String, _ value: Double, _ diff: Double, higherIsGood: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote).foregroundStyle(Theme.secondary)
            Text(ForecastText.money(value, currency)).font(.title3.weight(.bold)).monospacedDigit()
            Text("\(ForecastText.signed(diff, currency)) \(diff >= 0 ? "over" : "under") the plan").font(.caption).monospacedDigit()
                .foregroundStyle((diff >= 0) == higherIsGood ? Theme.positive : Theme.negative)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.page, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var table: some View {
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                Text("Line").gridColumnAlignment(.leading)
                Text("Planned")
                Text("Actual")
                Text("Difference")
            }
            .font(.footnote).foregroundStyle(Theme.secondary)
            ForEach(data.lines.prefix(8), id: \.key) { line in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    Text(line.label).font(.subheadline.weight(.semibold)).gridColumnAlignment(.leading)
                    Text(ForecastText.money(line.plannedTotal, currency)).foregroundStyle(Theme.secondary)
                    Text(ForecastText.money(line.actualTotal, currency))
                    Text(ForecastText.signed(line.diff, currency)).fontWeight(.semibold)
                        .foregroundStyle((line.diff >= 0) == (line.type == .income) ? Theme.positive : Theme.negative)
                }
                .font(.subheadline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

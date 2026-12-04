import SwiftUI

/// A month picked as month name and year (`YYYY-MM`), from `start` for `years` years.
struct ForecastMonthField: View {
    let title: String
    @Binding var month: String
    let start: String
    var years = 50
    /// Shown before the picker: "age 60".
    var note: String?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                if let note { Text(note).font(.footnote).foregroundStyle(Theme.secondary) }
                Picker(title + " month", selection: monthIndex) {
                    ForEach(0..<12, id: \.self) { Text(ForecastText.monthNames[$0]).tag($0) }
                }
                .labelsHidden().fixedSize()
                Picker(title + " year", selection: year) {
                    let first = ForecastText.year(start)
                    ForEach(first...(first + years), id: \.self) { Text(String($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
        }
    }

    private var monthIndex: Binding<Int> {
        Binding { (Int(month.dropFirst(5).prefix(2)) ?? 1) - 1 } set: { month = Self.key(ForecastText.year(month), $0 + 1) }
    }

    private var year: Binding<Int> {
        Binding { ForecastText.year(month) } set: { month = Self.key($0, (Int(month.dropFirst(5).prefix(2)) ?? 1)) }
    }

    static func key(_ year: Int, _ month: Int) -> String { String(format: "%04d-%02d", year, month) }
}

/// An optional last month: off is "to the end".
struct ForecastOptionalMonthField: View {
    let title: String
    @Binding var month: String?
    let start: String
    var empty = "End"

    var body: some View {
        if let value = month {
            ForecastMonthField(title: title, month: Binding { value } set: { month = $0 }, start: start)
            Button("No \(title.lowercased()) month", role: .destructive) { month = nil }.font(.subheadline)
        } else {
            LabeledContent(title) {
                Button(empty) { month = ForecastLayers.shiftMonth(start, 12) }.foregroundStyle(Theme.secondary)
            }
        }
    }
}

/// A number typed in a field on the right, with an optional unit after it ("% a year", "% of now").
struct ForecastNumberRow: View {
    let title: String
    @Binding var value: Double
    var unit: String?
    var currency: String?

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Group {
                    if let currency {
                        TextField(title, value: $value, format: .currency(code: currency).precision(.fractionLength(0...2)))
                    } else {
                        TextField(title, value: $value, format: .number.precision(.fractionLength(0...2)))
                    }
                }
                .multilineTextAlignment(.trailing).monospacedDigit()
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .frame(maxWidth: currency == nil ? 70 : 160)
                if let unit { Text(unit).foregroundStyle(Theme.secondary) }
            }
        }
    }
}

/// An optional number: nil is "use the default" (`emptyText`).
struct ForecastOptionalNumberRow: View {
    let title: String
    @Binding var value: Double?
    var unit: String?
    let emptyText: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(emptyText, value: $value, format: .number.precision(.fractionLength(0...2)))
                    .multilineTextAlignment(.trailing).monospacedDigit().frame(maxWidth: 110)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                if let unit { Text(unit).foregroundStyle(Theme.secondary) }
            }
        }
    }
}

/// Ticks lines from a list. None ticked means every line (`allText` explains it).
struct ForecastLineChecklist: View {
    let lines: [ForecastLineDef]
    @Binding var keys: [String]

    var body: some View {
        ForEach(lines, id: \.key) { line in
            Button {
                if keys.contains(line.key) { keys.removeAll { $0 == line.key } } else { keys.append(line.key) }
            } label: {
                HStack {
                    Text(line.label).foregroundStyle(Theme.text)
                    Text("· \(line.type == .income ? "Income" : line.group)").foregroundStyle(Theme.secondary)
                    Spacer()
                    Image(systemName: keys.contains(line.key) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(keys.contains(line.key) ? Theme.accent : Theme.secondary.opacity(0.5))
                        .font(.title3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(keys.contains(line.key) ? .isSelected : [])
        }
    }
}

/// One of a few choices as rows with a radio circle, a title and a line under it.
struct ForecastChoiceRow: View {
    let title: String
    var detail: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Theme.accent : Theme.secondary.opacity(0.5)).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension View {
    /// A forecast sheet's form: inset grouped on iOS, grouped on the Mac with room for its rows.
    func forecastSheetForm() -> some View {
        #if os(macOS)
        formStyle(.grouped).frame(minWidth: 520, idealWidth: 560, minHeight: 480, idealHeight: 640)
        #else
        scrollDismissesKeyboard(.interactively)
        #endif
    }

    /// Cancel and a confirming button, the way every forecast sheet has them.
    func forecastSheetButtons(_ confirm: String = "Save", disabled: Bool = false, cancel: @escaping () -> Void,
                              action: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
            ToolbarItem(placement: .confirmationAction) { Button(confirm, action: action).disabled(disabled) }
        }
    }

    /// A sheet's title, inline on iOS.
    func forecastSheetTitle(_ title: String) -> some View {
        #if os(iOS)
        navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        #else
        navigationTitle(title)
        #endif
    }
}

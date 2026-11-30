#if os(macOS)
import SwiftUI

/// Activity's calendar view on the Mac (MacCalendar.dc.html): a month grid across the content width with each day's
/// spending and the bills still due, then the picked day's transactions and the bills coming up. Picking a day selects
/// its first transaction, so the inspector beside it always shows one.
struct MacCalendar: View {
    @Environment(Session.self) private var session
    @Bindable var store: ActivityStore
    @State private var picked: Date?

    private let calendar = Calendar(identifier: .gregorian)

    var body: some View {
        let days = CalendarModel.days(month: store.month, rows: store.rows, subscriptions: store.bills, budget: store.budget,
                                      rates: store.rates)
        let current = picked ?? selectedDay(in: days) ?? days.first(where: \.isToday)?.date ?? days.first?.date
        ScrollView {
            VStack(spacing: 12) {
                grid(days, current: current)
                HStack(alignment: .top, spacing: 12) {
                    if let current { dayTable(current) }
                    comingUp(days).frame(width: 340)
                }
            }
            .padding(20)
        }
        .background(Theme.page)
        .onChange(of: store.month) { picked = nil }
    }

    /// The day of the inspector's transaction, when it is in this month.
    private func selectedDay(in days: [CalendarDay]) -> Date? {
        guard let row = store.rows.first(where: { $0.id == store.selected }) else { return nil }
        return days.first { APIDate.string($0.date) == row.date.prefix(10) }?.date
    }

    private func pick(_ day: Date) {
        picked = day
        if let first = transactions(on: day).first {
            store.selected = first.id
            store.selection = [first.id]
        }
    }

    private func transactions(on day: Date) -> [Transaction] {
        let key = APIDate.string(day)
        return store.rows.filter { $0.date.prefix(10) == key }
    }

    // MARK: Grid

    private func grid(_ days: [CalendarDay], current: Date?) -> some View {
        let blanks = CalendarModel.leadingBlanks(month: store.month)
        let cells: [CalendarDay?] = Array(repeating: nil, count: blanks) + days.map { $0 }
        let weeks = stride(from: 0, to: cells.count, by: 7).map { start in
            (0..<7).map { start + $0 < cells.count ? cells[start + $0] : nil }
        }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(calendar.shortWeekdaySymbols, id: \.self) { name in
                    Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 28)
            .accessibilityHidden(true)
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                Divider()
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { index, day in
                        if index > 0 { Divider() }
                        if let day {
                            MacCalendarCell(day: day, selected: day.date == current, currency: session.currency) { pick(day.date) }
                        } else {
                            Theme.fill.opacity(0.4)
                        }
                    }
                }
                .frame(height: MacCalendarCell.height)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    // MARK: Day and bills

    private func dayTable(_ day: Date) -> some View {
        let items = transactions(on: day)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).fontWeight(.bold)
                Spacer()
                if !items.isEmpty {
                    Text("\(items.count) transaction\(items.count == 1 ? "" : "s") \u{00B7} "
                         + ActivityBulkInspector.total(items, rates: store.rates, currency: session.currency).native)
                        .foregroundStyle(Theme.secondary).monospacedDigit()
                }
            }
            .padding(.horizontal, 16).frame(height: 40)
            if items.isEmpty {
                Text("Nothing on this day.").foregroundStyle(Theme.secondary).padding(.horizontal, 16).padding(.bottom, 14)
            } else {
                Table(items, selection: daySelection) {
                    TableColumn("Payee") { row in Text(row.title).fontWeight(.medium).lineLimit(1) }
                    TableColumn("Category") { row in CategoryPill(transaction: row) }
                    TableColumn("Account") { row in AccountCell(transaction: row) }
                    TableColumn("Amount") { row in
                        Text(MoneyText.format(row.amount, currency: row.currency)).fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(row.amount > 0 && !row.isTransfer ? AnyShapeStyle(Theme.positive) : AnyShapeStyle(.primary))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .alignment(.numeric)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .scrollDisabled(true)
                .scrollContentBackground(.hidden)
                .frame(height: CGFloat(items.count) * 30 + 36)
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private var daySelection: Binding<Int?> {
        Binding { store.selected } set: { id in
            guard let id else { return }
            store.selected = id
            store.selection = [id]
        }
    }

    /// Bills still due from today to the end of the month, soonest first.
    private func comingUp(_ days: [CalendarDay]) -> some View {
        let due = days.filter { $0.isToday || $0.isFuture }.flatMap { day in day.bills.map { (date: day.date, bill: $0) } }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Coming up").fontWeight(.bold)
                Spacer()
                Text("\(due.count) bill\(due.count == 1 ? "" : "s")").foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 16).frame(height: 40)
            if due.isEmpty {
                Text("No bills due for the rest of the month.").foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 14)
            }
            ForEach(Array(due.enumerated()), id: \.offset) { _, item in
                Divider()
                HStack(spacing: 12) {
                    VStack(spacing: 0) {
                        Text(item.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary)
                        Text(item.date.formatted(.dateTime.day())).font(.system(size: 15, weight: .bold))
                    }
                    .frame(width: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.bill.name).fontWeight(.semibold).lineLimit(1)
                        Text([item.bill.account, HomeModel.dueIn(item.date, today: Fixtures.today)].compactMap { $0 }
                            .joined(separator: " \u{00B7} "))
                            .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(MoneyText.format(item.bill.amount, currency: session.currency)).fontWeight(.semibold).monospacedDigit()
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 13))
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    /// "Spent ₹27,220 · Income ₹0 · Bills still due ₹3,427 · in INR", for the bar.
    static func summary(_ store: ActivityStore, session: Session) -> String {
        let days = CalendarModel.days(month: store.month, rows: store.rows, subscriptions: store.bills, budget: store.budget,
                                      rates: store.rates)
        let spent = days.reduce(0) { $0 + $1.spent }
        let income = days.reduce(0) { $0 + $1.income }
        let due = days.filter { $0.isToday || $0.isFuture }.flatMap(\.bills).reduce(0) { $0 + $1.amount }
        let currency = session.currency
        return "Spent \(spent.money(currency, cents: false)) \u{00B7} Income \(income.money(currency, cents: false)) \u{00B7} "
            + "Bills still due \(due.money(currency, cents: false)) \u{00B7} in \(currency)"
    }
}

/// One day of the Mac calendar grid: the day number, the bills still due, and the day's income and spending. A cell is
/// 92pt tall, so bills past what fits show as a count.
struct MacCalendarCell: View {
    static let height: CGFloat = 92

    let day: CalendarDay
    let selected: Bool
    let currency: String
    let pick: () -> Void

    private var hasMoney: Bool { day.income > 0 || day.spent > 0 }

    var body: some View {
        // Two chips fit above an empty money line, one above a line with figures.
        let chips = CalendarModel.chips(day.bills, room: hasMoney ? 1 : 2)
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 4) {
                number
                Spacer(minLength: 0)
                ForEach(chips.shown) { bill in billChip(bill) }
                if chips.more > 0 {
                    Text(chips.shown.isEmpty ? "\(chips.more) bills due" : "+\(chips.more) more")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.warning).lineLimit(1)
                }
                HStack {
                    Spacer()
                    if day.income > 0 {
                        Text("+" + day.income.money(currency, cents: false)).foregroundStyle(Theme.positive)
                    }
                    if day.spent > 0 { Text(day.spent.money(currency, cents: false)).foregroundStyle(Theme.text) }
                }
                .font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? Theme.accentTint : .clear)
            .overlay { if selected { Rectangle().strokeBorder(Theme.accent, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var number: some View {
        let text = Text("\(day.number)").font(.system(size: 13, weight: .semibold))
        if day.isToday {
            text.foregroundStyle(.white).frame(width: 22, height: 22).background(Theme.negative, in: Circle()).padding(.top, -3)
        } else {
            text.foregroundStyle(day.isFuture ? Theme.secondary : Theme.text)
        }
    }

    /// A bill still due: its name and amount in a dashed orange chip.
    private func billChip(_ bill: Bill) -> some View {
        HStack(spacing: 4) {
            Text(bill.name).lineLimit(1)
            Spacer(minLength: 2)
            Text(bill.amount.money(currency, cents: false)).fontWeight(.semibold).monospacedDigit().fixedSize()
        }
        .font(.system(size: 11)).foregroundStyle(Theme.warning)
        .padding(.horizontal, 5).frame(height: 18)
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.spendBar, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }

    private var accessibilityLabel: String {
        var parts = [day.date.formatted(.dateTime.month(.wide).day())]
        if day.spent > 0 { parts.append("spent " + MoneyText.format(day.spent, currency: currency)) }
        if day.income > 0 { parts.append("income " + MoneyText.format(day.income, currency: currency)) }
        for bill in day.bills { parts.append("bill due: \(bill.name) " + MoneyText.format(bill.amount, currency: currency)) }
        if day.isToday { parts.append("today") }
        return parts.joined(separator: ", ")
    }
}
#endif

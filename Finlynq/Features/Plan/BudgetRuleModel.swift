import Foundation

/// Budget rules as the server applies them (src/lib/budgets/rules.ts), for the words and previews the rule screens
/// show. The server stores every month's budget; nothing here is saved. Months are `YYYY-MM` keys.
nonisolated enum BudgetRuleModel {
    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
                             "November", "December"]

    // MARK: Months

    private static func parts(_ month: String) -> (year: Int, number: Int) {
        let numbers = month.split(separator: "-").compactMap { Int($0) }
        return (numbers.first ?? 2000, numbers.count > 1 ? numbers[1] : 1)
    }

    /// `month` moved by `count` months.
    static func shift(_ month: String, by count: Int) -> String {
        let (year, number) = parts(month)
        let total = year * 12 + number - 1 + count
        return String(format: "%04d-%02d", total / 12, total % 12 + 1)
    }

    /// How many months `to` is after `from`; negative when before.
    static func monthsAfter(_ from: String, _ until: String) -> Int {
        let start = parts(from), end = parts(until)
        return (end.year - start.year) * 12 + end.number - start.number
    }

    /// "January".
    static func name(_ month: String) -> String { monthNames[parts(month).number - 1] }
    /// "Jan 2026".
    static func short(_ month: String) -> String { "\(name(month).prefix(3)) \(parts(month).year)" }
    /// "January 2026".
    static func long(_ month: String) -> String { "\(name(month)) \(parts(month).year)" }

    // MARK: Amounts

    static func isActive(_ rule: BudgetRuleInput, in month: String) -> Bool {
        month >= rule.startMonth && (rule.endMonth.map { month <= $0 } ?? true)
    }

    /// How many increases a rule has had by `month`. A rule never steps in its own start month: every month, one per
    /// month since the start; every year, once each time the step month comes round after the start.
    static func steps(_ rule: BudgetRuleInput, in month: String) -> Int {
        guard let increase = rule.increase, increase.value != 0 else { return 0 }
        let count = monthsAfter(rule.startMonth, month)
        guard count > 0 else { return 0 }
        if increase.every == "month" { return count }
        let first = (increase.stepMonth ?? 1) - parts(rule.startMonth).number
        let untilFirst = first > 0 ? first : first + 12
        return count < untilFirst ? 0 : 1 + (count - untilFirst) / 12
    }

    /// The rule's amount in `month`, nil when it isn't active then. Rounded to cents and never below 0, as the server.
    static func amount(_ rule: BudgetRuleInput, in month: String) -> Double? {
        guard isActive(rule, in: month) else { return nil }
        let count = Double(steps(rule, in: month))
        guard count > 0, let increase = rule.increase else { return rule.amount }
        let raw = increase.mode == "percent" ? rule.amount * pow(1 + increase.value / 100, count) : rule.amount + increase.value * count
        return (max(0, raw) * 100).rounded() / 100
    }

    // MARK: Words

    /// "+3% every January", "−$25 every month", or "" without an increase.
    static func increaseText(_ increase: BudgetRuleIncrease?, money: (Double) -> String) -> String {
        guard let increase, increase.value != 0 else { return "" }
        let when = increase.every == "month" ? "month" : monthNames[(increase.stepMonth ?? 1) - 1]
        return "\(stepText(increase, money: money)) every \(when)"
    }

    /// "+3%" or "−$25".
    static func stepText(_ increase: BudgetRuleIncrease, money: (Double) -> String) -> String {
        let size = increase.mode == "percent" ? "\(abs(increase.value).formatted(.number.grouping(.never)))%" : money(abs(increase.value))
        return (increase.value > 0 ? "+" : "\u{2212}") + size
    }

    /// "$400 a month, +3% every January", or "$400 a month".
    static func summary(_ rule: BudgetRuleInput, money: (Double) -> String) -> String {
        let increase = increaseText(rule.increase, money: money)
        return "\(money(rule.amount)) a month" + (increase.isEmpty ? "" : ", \(increase)")
    }

    /// "From Jan 2026 · no end", "Dec 2026 only" or "Jan 2025 to Dec 2025".
    static func range(_ rule: BudgetRuleInput) -> String {
        guard let end = rule.endMonth else { return "From \(short(rule.startMonth)) \u{00B7} no end" }
        return end == rule.startMonth ? "\(short(end)) only" : "\(short(rule.startMonth)) to \(short(end))"
    }

    /// "from Jan 2026" or "Jan 2025 to Dec 2025", for the Mac rule list.
    static func listRange(_ rule: BudgetRuleInput) -> String {
        rule.endMonth.map { "\(short(rule.startMonth)) to \(short($0))" } ?? "from \(short(rule.startMonth))"
    }

    /// A rule has ended when its last month is before `current`.
    static func hasEnded(_ rule: BudgetRuleInput, current: String) -> Bool { rule.endMonth.map { $0 < current } ?? false }

    /// "$412 now, $424 from January 2027." for the rule editor: the amount in `current` (or when it starts) and its
    /// next change within three years.
    static func preview(_ rule: BudgetRuleInput, current: String, money: (Double) -> String) -> String {
        var parts: [String] = []
        if let now = amount(rule, in: current) {
            parts.append("\(money(now)) now")
        } else if rule.startMonth > current {
            parts.append("starts \(long(rule.startMonth))")
        } else if let end = rule.endMonth {
            parts.append("ended \(long(end))")
        }
        if let change = nextChange(rule, current: current) { parts.append("\(money(change.amount)) from \(long(change.month))") }
        let text = parts.joined(separator: ", ")
        return text.isEmpty ? "" : text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    /// "Nov 2026: $412. Next January: $424." for the Mac rule editor (MacBudgetRules board). A change more than a
    /// year away names its year: "January 2028: $437."
    static func macPreview(_ rule: BudgetRuleInput, current: String, money: (Double) -> String) -> String {
        var parts: [String] = []
        if let now = amount(rule, in: current) {
            parts.append("\(short(current)): \(money(now))")
        } else if rule.startMonth > current {
            parts.append("Starts \(long(rule.startMonth))")
        } else if let end = rule.endMonth {
            parts.append("Ended \(long(end))")
        }
        if let change = nextChange(rule, current: current) {
            let soon = change.month <= shift(current, by: 12)
            parts.append("\(soon ? "Next \(name(change.month))" : long(change.month)): \(money(change.amount))")
        }
        return parts.map { $0 + "." }.joined(separator: " ")
    }

    /// The first month within three years of `current` (or the rule's start) where the rule's amount changes.
    private static func nextChange(_ rule: BudgetRuleInput, current: String) -> (month: String, amount: Double)? {
        let start = max(current, rule.startMonth)
        let change = (1...36).lazy.map { shift(start, by: $0) }.first { month in
            guard let here = amount(rule, in: month), let before = amount(rule, in: shift(month, by: -1)) else { return false }
            return here != before
        }
        return change.flatMap { month in amount(rule, in: month).map { (month, $0) } }
    }

    /// "+3%" on a month where a rule steps up, for the 12-month grid; nil otherwise.
    static func stepTag(_ rules: [BudgetRuleInput], month: String, money: (Double) -> String) -> String? {
        let before = shift(month, by: -1)
        let rule = rules.first { isActive($0, in: before) && isActive($0, in: month) && steps($0, in: month) > steps($0, in: before) }
        return rule?.increase.map { stepText($0, money: money) }
    }

    /// Ending a rule from `current` on: a rule that started earlier ends the month before, so the months that have
    /// ended keep it; one that starts now or later is deleted.
    static func endMonth(_ rule: BudgetRuleInput, current: String) -> String? {
        rule.startMonth < current ? shift(current, by: -1) : nil
    }

    /// The months a rule editor offers: two years back to three years ahead, plus `keeping` when outside that.
    static func monthOptions(current: String, keeping: [String?]) -> [String] {
        Set((-24...36).map { shift(current, by: $0) } + keeping.compactMap { $0 }).sorted()
    }

    /// A typed amount that may have a sign: "+20", "-20" or "−20". Nil for text that isn't a number.
    static func signed(_ text: String, locale: Locale = .current) -> Double? {
        var body = text.trimmingCharacters(in: .whitespaces)
        let negative = body.hasPrefix("-") || body.hasPrefix("\u{2212}")
        if negative || body.hasPrefix("+") { body.removeFirst() }
        guard let value = BudgetModel.amount(body, locale: locale), value >= 0 else { return nil }
        return negative ? -value : value
    }
}

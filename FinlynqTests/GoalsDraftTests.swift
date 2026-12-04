import Foundation
import Testing
@testable import Finlynq

/// What the goal editor, Mark complete and Link an account send, and the Mac Goals totals and rows.
struct GoalsDraftTests {
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 9))! }

    /// `extra` holds the goal's other JSON fields.
    private func goal(_ id: Int, _ name: String?, target: Double, current: Double = 0, status: String = "active",
                      _ extra: String = "") throws -> Goal {
        let named = name.map { #","name":"\#($0)""# } ?? ""
        return try JSONDecoder().decode(Goal.self, from: Data("""
        {"id":\(id)\(named),"type":"savings","currency":"USD","status":"\(status)","targetAmount":\(target),\
        "currentAmount":\(current)\(extra.isEmpty ? "" : "," + extra)}
        """.utf8))
    }

    private func json(_ value: some Encodable) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] ?? [:]
    }

    @Test func aNewBalanceGoalSendsOnlyTheFieldsSet() throws {
        var draft = GoalDraft(goal: nil, today: today)
        #expect(draft.type == "savings" && draft.mode == "balance" && !draft.hasDeadline && !draft.canSave)
        #expect(APIDate.string(draft.deadline) == "2027-11-09" && draft.startDate == today)
        draft.name = "  Emergency fund "
        draft.target = "0"
        #expect(draft.input(accounts: []) == nil)
        draft.target = "12000"
        draft.accountIds = [9001, 4102, 4100]
        let body = try json(try #require(draft.input(accounts: [4100, 4101, 4102])))
        #expect(body["name"] as? String == "Emergency fund" && body["targetAmount"] as? Double == 12000)
        // In the account list's order, so the first sets the currency, with ids it doesn't have kept last.
        #expect(body["accountIds"] as? [Int] == [4100, 4102, 9001])
        #expect(body.keys.sorted() == ["accountIds", "accountLinks", "name", "targetAmount", "type"])
        // Each account counts in full until the form sets an amount or a percent.
        #expect((body["accountLinks"] as? [[String: Any]])?.map { $0.keys.sorted() } == [["accountId"], ["accountId"], ["accountId"]])
    }

    @Test func aNewGrowthGoalCarriesItsModeStartDateAndTargetDate() throws {
        var draft = GoalDraft(goal: nil, today: today)
        draft.name = "Grow investments"
        draft.target = "5000"
        draft.mode = "growth"
        draft.startDate = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        draft.hasDeadline = true
        draft.note = "Index funds"
        draft.accountIds = [4102]
        let body = try json(try #require(draft.input(accounts: [4102])))
        #expect(body["progressMode"] as? String == "growth" && body["startDate"] as? String == "2026-01-01")
        #expect(body["deadline"] as? String == "2027-11-09" && body["note"] as? String == "Index funds")
    }

    @Test func anEditSendsEveryFieldAndClearsWhatWasTurnedOff() throws {
        let saved = try goal(7, "Grow", target: 5000, #"""
        "deadline":"2027-06-01","accountIds":[4102],"note":"Index","progressMode":"growth","startDate":"2026-01-01"
        """#)
        var draft = GoalDraft(goal: saved, today: today)
        #expect(draft.growth && draft.hasDeadline && draft.target == BudgetModel.draft(5000) && draft.accountIds == [4102])
        #expect(APIDate.string(draft.startDate) == "2026-01-01" && APIDate.string(draft.deadline) == "2027-06-01")
        let same = try json(try #require(draft.update(id: 7, accounts: [4102])))
        #expect(same["id"] as? Int == 7 && same["progressMode"] as? String == "growth" && same["startDate"] as? String == "2026-01-01")
        #expect(same["deadline"] as? String == "2027-06-01" && same["note"] as? String == "Index")
        draft.hasDeadline = false
        draft.mode = "balance"
        draft.accountIds = []
        draft.note = ""
        let cleared = try json(try #require(draft.update(id: 7, accounts: [4102])))
        // An empty deadline clears the date and an empty list unlinks every account; a balance goal has no start date.
        #expect(cleared["deadline"] as? String == "" && cleared["accountIds"] as? [Int] == [] && cleared["note"] as? String == "")
        #expect(cleared["progressMode"] as? String == "balance" && cleared["startDate"] == nil)
        draft.name = " "
        #expect(draft.update(id: 7, accounts: []) == nil)
    }

    /// The server sends a note it can't decrypt as stored, and encrypts whatever note an edit sends.
    @MainActor
    @Test func anEncryptedNoteIsHiddenAndLeftOutOfAnEdit() async throws {
        let server = FixtureServer(set: "1")
        let api = APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: server)
        let saved = try goal(7, "Trip", target: 5000, #""note":"v1:p2qNPC2iEYB5:sZPM1EvSTA==:aV8Sl7DFR""#)
        var draft = GoalDraft(goal: saved, today: today)
        #expect(draft.note == "")
        draft.target = "6000"
        try await api.updateGoal(try #require(draft.update(id: 7, accounts: [])))
        let write = try #require(server.writes.last)
        #expect(write.method == "PUT" && write.path == "/api/goals")
        #expect(!write.body.contains("v1:") && !write.body.contains("\"note\""), "\(write.body)")
        draft.note = "Lisbon"
        #expect(draft.update(id: 7, accounts: [])?.note == "Lisbon", "a typed note replaces the hidden one")
    }

    @Test func markCompleteAndLinkAnAccountSendOnlyTheirField() throws {
        let open = try goal(7, "Open", target: 5000)
        let done = try goal(8, "Done", target: 5000, status: "completed")
        #expect(try json(GoalModel.toggleCompleted(open)).keys.sorted() == ["id", "status"])
        #expect(GoalModel.toggleCompleted(open).status == "completed" && GoalModel.toggleCompleted(done).status == "active")
        let link = GoalModel.link(open, linked: [4100], account: 4102)
        #expect(link.accountIds == [4100, 4102])
        #expect(try json(link).keys.sorted() == ["accountIds", "accountLinks", "id"])
    }

    /// One linked account's `accountLinks` entry as the server sends it.
    private func link(_ account: Int, _ kind: String? = nil, _ value: Double? = nil, counted: Double = 0, over: Bool? = false) -> String {
        let allocation = kind.map { #""allocationKind":"\#($0)","allocationValue":\#(value ?? 0),"allocationApplied":true"# }
            ?? #""allocationKind":null,"allocationValue":null,"allocationApplied":false"#
        let claims = over.map { #"{"claimed":0,"unallocated":0,"percentClaimed":0,"overAllocated":\#($0),"goalCount":2}"# } ?? "null"
        return #"{"accountId":\#(account),\#(allocation),"countedAmount":\#(counted),"claims":\#(claims)}"#
    }

    /// A goal linked to `accounts`, with their `accountLinks` entries.
    private func linked(_ id: Int, target: Double = 10000, current: Double = 0, _ accounts: [Int], _ entries: String...) throws -> Goal {
        let ids = accounts.map(String.init).joined(separator: ",")
        return try goal(id, "Goal \(id)", target: target, current: current,
                        #""accountIds":[\#(ids)],"accountLinks":[\#(entries.joined(separator: ","))]"#)
    }

    /// Each entry of a request's `accountLinks`.
    private func sentLinks(_ body: some Encodable) throws -> [[String: Any]] {
        try json(body)["accountLinks"] as? [[String: Any]] ?? []
    }

    @Test func anEditKeepsWhatEachLinkedAccountCounts() throws {
        let saved = try linked(7, [4101, 4102], link(4101, "percent", 40), link(4102))
        var draft = GoalDraft(goal: saved, today: today)
        draft.target = "6000"
        draft.accountIds.insert(4100)
        let update = try #require(draft.update(id: 7, accounts: [4100, 4101, 4102]))
        #expect(update.accountIds == [4100, 4101, 4102], "older servers read the ids")
        let sent = try sentLinks(update)
        #expect(sent.map { $0["accountId"] as? Int } == [4100, 4101, 4102])
        #expect(sent[1]["allocationKind"] as? String == "percent" && sent[1]["allocationValue"] as? Double == 40)
        // A new link and a whole-account link send only the account, which counts it in full.
        #expect(sent[0].keys.sorted() == ["accountId"] && sent[2].keys.sorted() == ["accountId"])
        draft.accountIds = [4102]
        #expect(try sentLinks(try #require(draft.update(id: 7, accounts: []))).map { $0.keys.sorted() } == [["accountId"]])
    }

    @Test func linkAnAccountKeepsTheOtherLinksAllocations() throws {
        let saved = try linked(7, [4101], link(4101, "amount", 1500))
        let sent = try sentLinks(GoalModel.link(saved, linked: [4101], account: 4102))
        #expect(sent.count == 2 && sent[0]["allocationKind"] as? String == "amount" && sent[0]["allocationValue"] as? Double == 1500)
        #expect(sent[1].keys.sorted() == ["accountId"] && sent[1]["accountId"] as? Int == 4102)
    }

    @Test func goalsThatSplitAnAccountAddTheirParts() throws {
        // A $5,000 account split 60/40 between two goals.
        let fund = try linked(1, current: 3000, [4101], link(4101, "percent", 60, counted: 3000))
        let trip = try linked(2, current: 2000, [4101], link(4101, "percent", 40, counted: 2000))
        #expect(GoalModel.totals([fund, trip], today: today).saved == 5000)
        #expect(!GoalModel.countsSame(fund, trip))
        #expect(GoalModel.partLink(fund, account: 4101)?.allocationValue == 60)
        // Both counting the whole account: the server flags it, and the balance counts once.
        let wholeFund = try linked(1, current: 5000, [4101], link(4101, counted: 5000, over: true))
        let wholeTrip = try linked(2, current: 5000, [4101], link(4101, counted: 5000, over: true))
        #expect(GoalModel.totals([wholeFund, wholeTrip], today: today).saved == 5000)
        #expect(GoalModel.countsSame(wholeFund, wholeTrip) && GoalModel.partLink(wholeFund, account: 4101) == nil)
        // One goal counts all of it, the other 40%: the 40% is inside the whole.
        #expect(GoalModel.totals([wholeFund, trip], today: today).saved == 5000 && GoalModel.countsSame(wholeFund, trip))
        // Two $3,000 amounts on the $5,000 account claim more than it holds; each counts $3,000 of the same money.
        let first = try linked(1, current: 3000, [4101], link(4101, "amount", 3000, counted: 3000, over: true))
        let second = try linked(2, current: 3000, [4101], link(4101, "amount", 3000, counted: 3000, over: true))
        #expect(GoalModel.totals([first, second], today: today).saved == 3000 && GoalModel.countsSame(first, second))
        // A goal with a second, unshared account adds it in full.
        let both = try linked(3, current: 3800, [4101, 4100], link(4101, "percent", 60, counted: 3000), link(4100, counted: 800))
        #expect(GoalModel.totals([both, trip], today: today).saved == 5800)
    }

    @Test func aPartLinkCountsItsShareOfABalance() throws {
        let fund = try linked(1, [4101, 4102], link(4101, "percent", 60), link(4102, "amount", 1500))
        let percent = try #require(GoalModel.partLink(fund, account: 4101))
        let amount = try #require(GoalModel.partLink(fund, account: 4102))
        #expect(GoalModel.counted(5000, percent, goal: fund) == 3000)
        #expect(GoalModel.counted(5000, amount, goal: fund) == 1500 && GoalModel.counted(900, amount, goal: fund) == 900)
        #expect(GoalModel.counted(-200, amount, goal: fund) == 0, "an amount never counts below 0")
    }

    @Test func macTotalsCountSharedAccountsOnce() throws {
        let house = try goal(1, "House", target: 10000, current: 3000,
                             #""accountIds":[4102,4100],"accounts":["Savings","Chequing"],"deadline":"2027-11-09""#)
        let trip = try goal(2, "Trip", target: 5000, current: 3000, #""accountIds":[4100,4102],"accounts":["Chequing","Savings"]"#)
        let gift = try goal(3, "Gift", target: 1000, current: 500, #""deadline":"2026-11-30""#)
        let totals = GoalModel.totals([house, trip, gift], today: today)
        // House and Trip count the same two accounts' $3,000; Gift has no account and counts its own.
        #expect(totals.saved == 3500)
        #expect(totals.toSave == 7000 + 2000 + 500)
        // House needs $7,000 over 12 months; Gift is due this month, so all of its $500.
        #expect(abs(totals.needed - (7000.0 / 12 + 500)) < 0.001)
        #expect(totals.neededDetail == "For 2 goals with a date" && totals.accounts == ["Chequing", "Savings"])
        #expect(GoalModel.totals([trip], today: today).neededDetail == "No goal has a target date")
        #expect(GoalModel.totals([gift], today: today).neededDetail == "For Gift")
    }

    @Test func macRowsSayWhatEachGoalNeeds() throws {
        let house = try goal(1, "House", target: 12000, current: 3000, #""accounts":["Savings"],"deadline":"2027-11-09""#)
        let trip = try goal(2, nil, target: 5000, current: 6000)
        let done = try goal(3, "Car", target: 1000, current: 1000, status: "completed", #""deadline":"2026-01-01""#)
        let rows = GoalModel.tableRows([house, trip, done], today: today)
        #expect(rows[0].needed == 750 && rows[0].neededText == "\(750.0.wholeMoney("USD")) a month" && rows[0].progress == 0.25)
        #expect(rows[0].account == "Savings" && APIDate.string(rows[0].deadline) == "2027-11-09")
        // No target date sorts last and reads No date; a name the key can't read still has one.
        #expect(rows[1].needed == -1 && rows[1].neededText == "No date" && rows[1].deadline == .distantFuture)
        #expect(rows[1].name == "Goal 2" && rows[1].progress == 1.2)
        #expect(rows[2].neededText == "Completed")
    }

    // MARK: Part of an account

    @Test func theEditorSendsWhatEachAccountCounts() throws {
        var draft = GoalDraft(goal: nil, today: today)
        (draft.name, draft.target, draft.accountIds) = ("Trip", "5000", [4100, 4101])
        draft.allocations[4101] = GoalAllocation(kind: .percent, value: "60")
        var links = try sentLinks(try #require(draft.input(accounts: [4100, 4101])))
        #expect(links[0].keys.sorted() == ["accountId"])
        #expect(links[1]["allocationKind"] as? String == "percent" && links[1]["allocationValue"] as? Double == 60)
        draft.allocations[4100] = GoalAllocation(kind: .amount, value: "1500")
        links = try sentLinks(try #require(draft.input(accounts: [4100, 4101])))
        #expect(links[0]["allocationKind"] as? String == "amount" && links[0]["allocationValue"] as? Double == 1500)
        // A value the server refuses stops Save, with a message under the account.
        draft.allocations[4101]?.value = "120"
        #expect(!draft.canSave && draft.allocations[4101]?.problem == "Enter a percent above 0, up to 100.")
        // Not once the account is unlinked; and Whole sends only the account, whatever was typed before.
        draft.accountIds.remove(4101)
        draft.allocations[4100]?.kind = .whole
        #expect(draft.canSave)
        #expect(try sentLinks(try #require(draft.update(id: 9, accounts: [4100, 4101]))).map { $0.keys.sorted() } == [["accountId"]])
        // An edit opens with what each account counts.
        let saved = try linked(7, [4101], link(4101, "amount", 1500))
        #expect(GoalDraft(goal: saved, today: today).allocations[4101] == GoalAllocation(kind: .amount, value: "1500"))
    }

    /// The editor's draft for a balance goal counting `allocation` of account 4101.
    private func counting(_ allocation: GoalAllocation?) -> GoalDraft {
        var draft = GoalDraft(goal: nil, today: today)
        draft.accountIds = [4101]
        draft.allocations[4101] = allocation
        return draft
    }

    @Test func theOverClaimCheckAddsUpEveryGoalsShare() throws {
        // Trip to Japan counts 70% of a $5,000 account, so 50% more is 120%: a warning, never a refusal.
        let trip = try linked(2, [4101], link(4101, "percent", 70, counted: 3500))
        var claim = GoalModel.claim(account: 4101, balance: 5000, draft: counting(GoalAllocation(kind: .percent, value: "50")),
                                    editing: 1, goals: [trip])
        #expect(claim.percent == 120 && claim.claimed == 6000 && claim.goals == 2 && claim.over)
        claim = GoalModel.claim(account: 4101, balance: 5000, draft: counting(GoalAllocation(kind: .percent, value: "30")),
                                editing: 1, goals: [trip])
        #expect(!claim.over && claim.unclaimed == 0)
        // Two goals counting the whole account claim 200%.
        let whole = try linked(3, [4101], link(4101, counted: 5000))
        claim = GoalModel.claim(account: 4101, balance: 5000, draft: counting(nil), editing: nil, goals: [whole])
        #expect(claim.percent == 200 && claim.over)
        // The goal being edited counts its new value only, and completed goals claim nothing.
        let doneLink = link(4101, counted: 5000)
        let done = try goal(4, "Done", target: 1, status: "completed", #""accountIds":[4101],"accountLinks":[\#(doneLink)]"#)
        claim = GoalModel.claim(account: 4101, balance: 5000, draft: counting(GoalAllocation(kind: .amount, value: "1500")),
                                editing: 2, goals: [trip, done])
        #expect(claim.claimed == 1500 && claim.percent == 0 && claim.goals == 1 && claim.unclaimed == 3500 && !claim.over)
    }

    @MainActor
    @Test func goalsSayWhatTheyCountAndHowFarFromTheTargetTheyAre() throws {
        let fund = try goal(1, "Emergency fund", target: 939200, current: 292775, #"""
        "accountIds":[4101,4100],"accountLinks":[{"accountId":4101,"accountName":"Savings","allocationKind":"amount",\#
        "allocationValue":250000,"allocationApplied":true,"countedAmount":250000,"accountBalance":310400,"accountCurrency":"USD"},\#
        {"accountId":4100,"accountName":"Chequing","allocationKind":"percent","allocationValue":50,"allocationApplied":true,\#
        "countedAmount":42775,"accountBalance":85550,"accountCurrency":"USD",\#
        "claims":{"overAllocated":true,"claimed":102660,"percentClaimed":120}}]
        """#)
        #expect(GoalModel.countsText(fund) == "\(250000.0.wholeMoney("USD")) of Savings, 50% of Chequing")
        #expect(GoalDetailView.partLine(fund, account: 4100) == "50% of \(85550.0.money("USD"))")
        let trip = try linked(3, [4100], link(4100, "percent", 70))
        #expect(GoalDetailView.overClaimNotes(fund, sharing: [trip]) == [
            "Goals count 120% of Chequing. Goal 3 counts 70% of it, so lower one of them to stop counting the same money twice."
        ])
        #expect(GoalModel.completeMessage(fund) == "It's at 31%, \(292775.0.wholeMoney("USD")) of \(939200.0.wholeMoney("USD")), "
            + "so it's short of its target. It moves to completed goals, and you can mark it active again any time.")
        let reached = try goal(2, "Car", target: 1000, current: 1200)
        #expect(GoalModel.completeMessage(reached) == "It moves to completed goals, and you can mark it active again any time.")
    }
}

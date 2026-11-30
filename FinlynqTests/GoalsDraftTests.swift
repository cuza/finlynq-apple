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
        #expect(body.keys.sorted() == ["accountIds", "name", "targetAmount", "type"])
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
        #expect(try json(link).keys.sorted() == ["accountIds", "id"])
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
}

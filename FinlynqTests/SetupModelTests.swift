import Testing
@testable import Finlynq

struct SetupModelTests {
    @Test func stepsAdvanceAndSkip() {
        var model = SetupModel()
        #expect(model.step == .currency)
        #expect(model.previous == nil)
        #expect(model.progress == "Step 1 of 4")

        model.advance()
        #expect(model.step == .accounts)
        #expect(model.previous == .currency)

        // Skip moves on the same way, without saving the step.
        model.advance()
        #expect(model.step == .categories)
        model.back()
        #expect(model.step == .accounts)

        model.advance()
        model.advance()
        #expect(model.step == .importData, "import comes last")
        #expect(model.progress == "Step 4 of 4")
        #expect(!model.isFinished)

        model.advance()
        #expect(model.isFinished)
        #expect(model.step == .importData, "the last step stays put once the flow is finished")
    }

    @Test func backStopsAtTheFirstStep() {
        var model = SetupModel()
        model.back()
        #expect(model.step == .currency)
    }

    @Test func budgetSeedsKeepPresetOrderAndSkipZero() {
        var model = SetupModel()
        #expect(model.budgetSeeds.map(\.name) == SetupModel.budgetPresets.map(\.name))
        model.budget["Groceries"] = 0
        model.budget["Utilities"] = 99.5
        let seeds = model.budgetSeeds
        #expect(!seeds.map(\.name).contains("Groceries"))
        #expect(seeds.last?.name == "Utilities")
        #expect(seeds.last?.amount == 99.5)
    }

    @Test func theStarterCategoriesAreTheWebs() {
        let starters = SetupModel.starterCategories
        #expect(starters.count == 16)
        #expect(starters.filter { $0.type == "I" }.map(\.name) == ["Salary", "Interest", "Dividends", "Other income"])
        #expect(starters.allSatisfy { $0.id == nil && !$0.group.isEmpty })
        // Every budget preset names a starter category, so the budget attaches to it.
        #expect(SetupModel.budgetPresets.allSatisfy { preset in starters.contains { $0.name == preset.name && $0.type == "E" } })
        #expect(SetupModel().addsStarterCategories)
    }
}

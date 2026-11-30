#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import Finlynq

/// macOS builds table cells outside the view tree (for accessibility and offscreen rows), where the environment has
/// no `Session`. A cell that requires one crashes the app (the Mac calendar did). These views draw without one.
@MainActor
struct TableCellTests {
    private let row: Finlynq.Transaction = {
        let json = """
        {"id":1,"date":"2026-11-01","accountId":7,"accountName":"Chequing","currency":"CAD","amount":-5,\
        "categoryName":"Dining","categoryType":"E"}
        """
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Finlynq.Transaction.self, from: Data(json.utf8))
    }()

    private func draw(_ view: some View) {
        let host = NSHostingView(rootView: view.frame(width: 200, height: 30))
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 30)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width > 0)
    }

    @Test func cellsDrawWithoutASession() {
        draw(AccountCell(transaction: row))
        draw(AccountLogo(id: 7, name: "Chequing", size: 16))
        draw(CategoryPill(transaction: row))
    }
}
#endif

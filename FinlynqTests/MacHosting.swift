#if os(macOS)
import AppKit
import SwiftUI
@testable import Finlynq

/// Hosts a Mac page as the app's detail column does, in an offscreen window, so a unit test can check its layout and
/// that it draws. Works with the screen locked.
///
///     let session = await MacHosting.session("heavy")
///     let report = await MacHosting.host(BillsView(), session: session)
///     #expect(!report.overflows, "\(report)")
///
/// A crash while drawing (such as a table cell that requires `Session`, which AppKit builds outside the view tree)
/// stops the test run, so the run fails rather than this test.
@MainActor
enum MacHosting {
    /// What the hosted page needed against the window it was given.
    struct Report: CustomStringConvertible {
        let window: CGSize
        /// The page's minimum size, which the app's window can't go below (`.contentMinSize`): a page taller than its
        /// window makes the window grow past the screen.
        let fitting: CGSize

        /// The page asks for more height than the window has: it sizes itself to its rows instead of scrolling.
        var overflows: Bool { fitting.height > window.height + 1 }
        var description: String {
            "needs at least \(Int(fitting.width))x\(Int(fitting.height)) in \(Int(window.width))x\(Int(window.height))"
        }
    }

    /// A signed-in session that answers from a fixture set ("1", "heavy" or "empty"), with its accounts, categories and
    /// rates loaded. Its writes are in `session.api.fixtures?.writes`.
    static func session(_ set: String = "heavy") async -> Session {
        let api = APIClient(baseURL: URL(string: "https://fixtures.invalid")!, fixtures: FixtureServer(set: set))
        let session = Session(api: api)
        await session.start(requireBiometrics: false)
        return session
    }

    /// Shows `view` in a navigation stack in an offscreen window of `size`, with the session and the shell's stores in
    /// its environment, lets its loads finish for `settle`, then lays it out, draws it, and reads its minimum size.
    /// `then` runs after that (a click's state change, such as picking a row), and the page settles and draws again.
    /// Each draw also walks the accessibility tree, which makes AppKit build table cells as VoiceOver would.
    /// The window has no sidebar: pass the detail column's size (the Mac sidebar is 220pt wide).
    static func host(
        _ view: some View, session: Session, size: CGSize = CGSize(width: 1440, height: 900),
        activity: ActivityStore = ActivityStore(), settle: Duration = .seconds(1), then: (() -> Void)? = nil
    ) async -> Report {
        let root = NavigationStack { view }
            .measuresLayoutWidth()
            .environment(session)
            .environment(ReviewStatus())
            .environment(activity)
        let host = NSHostingView(rootView: root)
        // As in the app's window: the page's minimum size becomes the window's.
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        await draw(host, for: settle)
        if let then {
            then()
            await draw(host, for: settle)
        }
        return Report(window: size, fitting: window.contentMinSize)
    }

    private static func draw(_ host: NSView, for settle: Duration) async {
        let end = ContinuousClock.now + settle
        while ContinuousClock.now < end {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(50))
        }
        host.layoutSubtreeIfNeeded()
        // Drawing makes AppKit build the visible table cells, and reading the accessibility tree builds the rest.
        if let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: image) }
        walk(host, depth: 0)
    }

    private static func walk(_ element: Any, depth: Int) {
        guard depth < 30, let element = element as? NSAccessibilityElementProtocol else { return }
        for child in (element as AnyObject).accessibilityChildren?() ?? [] { walk(child, depth: depth + 1) }
    }
}
#endif

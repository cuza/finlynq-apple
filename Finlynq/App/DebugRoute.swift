#if DEBUG
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// DEBUG-only launch options for screenshotting one screen. Release builds compile none of this.
///
/// - `FINLYNQ_ROUTE`: the screen to open.
///   - Tab and sidebar roots: home, activity, budget, bills, goals, accounts, investments, debts, insights.
///     activity-new is Activity's New list and activity-days its By day view (the Mac's; iPhone and iPad show the list).
///     calendar is Activity with its calendar mode on, and calendar:<YYYY-MM-DD> opens it on that day's month with the
///     day's first transaction selected, which picks the day on the Mac. iPhone and iPad open the month only.
///   - Pushed screens: review (on Activity), statement, netWorth, tax (on Insights), transaction:<id>,
///     loan:<id>, loan-edit:<id> (with Edit loan open), account:<id>, account-edit:<id> (with Edit account open),
///     goal:<id>, goal-edit:<id> (with Edit goal open), goal-complete:<id> (asking to mark it complete), category:<id>,
///     holding:<symbol>, applepay (the Apple Pay setup screen),
///     categories (Settings > Categories), categories:<id> (that list with the category's editor open) and
///     categories-refused:<id> (the editor showing a refused delete). On the Mac, settings-categories[:<id>] also opens
///     the Settings window on its Categories tab, and settings-general, -data, -payees, -import and -security on that tab.
///     payees is Settings > Payees & tags, rules Settings > Auto-categorize rules. attention is Home's "Show all" list
///     of what needs attention.
///   - Forecast: forecast, and forecast-scenarios, -settings, -layers, -snapshots, -picker, -month, -retire-at, -event (the
///     retirement event's sheet), -compare (compared with another scenario), -snapshot (the first snapshot's page) and
///     -conflict (a save that met a newer version), each the forecast with that sheet, page or alert open.
///   - Sheets: add, add-invest, import (the statement import sheet, on Activity), import-mapping (that sheet with its
///     column editor open), loan-new (New loan over Debts). settings opens the Settings sheet
///     on iPhone and the Settings sidebar item on iPad and Mac.
///   - Whole-window screens: signin (the sign-in form, even when signed in), setup (first-run setup on its
///     Accounts step) and setup-categories (on its Categories step).
///   - Unknown values log a line and open Home.
///
///   Once the screen is up (after any push or sheet) the app writes `FINLYNQ_READY <route>` to stderr.
/// - `FINLYNQ_THEN`: routes to pick after that, a second apart, as a tap in the sidebar (iPad, Mac) or on a tab bar
///   (iPhone) would: comma-separated, such as `account:4100,account:4101`. `account:<id>` is that account's own
///   sidebar item. After the last pick the app writes `FINLYNQ_READY <route>` again with that route.
/// - `FINLYNQ_APPEARANCE`: `light` or `dark` forces the color scheme.
/// - `FINLYNQ_WINDOW` (Mac): a window size such as `1440x900`.
/// - `FINLYNQ_SNAPSHOT` (Mac): set to anything; once ready the app draws its window into a PNG and logs it as
///   `FINLYNQ_SNAPSHOT <base64>`. It also writes `FINLYNQ_OVERFLOW <route> <fitting size> > <window size>` when the
///   window's content needs more room than the window has, the sign of a page that sizes itself to its rows instead
///   of scrolling.
struct DebugRoute {
    enum Sheet: Equatable { case add(AddModel.Kind), settings, importStatement }

    let name: String
    var tab = RootView.Tab.home
    var sidebar = RootView.SidebarItem.route(.home)
    var pushed: AppRoute?
    var sheet: Sheet?
    /// The category whose editor opens over the categories list: `categories:<id>`, `categories-refused:<id>`
    /// (with the server's delete refusal shown) or, in the Mac Settings window, `settings-categories:<id>`.
    var editCategory: Int? { name.contains("categories") ? name.split(separator: ":").last.flatMap { Int($0) } : nil }
    var showsRefusal: Bool { name.hasPrefix("categories-refused:") }
    /// The day `calendar:<YYYY-MM-DD>` picks.
    var calendarDay: Date? { name.hasPrefix("calendar:") ? APIDate.parse(String(name.dropFirst(9))) : nil }
    /// The sidebar item a `FINLYNQ_THEN` pick selects: an account's own item for `account:<id>`, else the route's root.
    var sidebarPick: RootView.SidebarItem {
        if name.hasPrefix("account:"), let id = Int(name.dropFirst(8)) { return .account(id) }
        return sidebar
    }
    /// Sign-in and setup replace the whole window, so FinlynqApp draws them instead of RootView.
    var isStandalone: Bool { ["signin", "setup", "setup-categories"].contains(name) }
    /// Activity's view for the route: the calendar, the New list or the Mac's By day.
    var activityMode: ActivityStore.Mode {
        calendarDay != nil ? .calendar : ["calendar": .calendar, "activity-new": .new, "activity-days": .days][name] ?? .list
    }
    /// On iPhone, Investments and Debts are pushed from the Wealth tab; iPad and Mac have sidebar items for them.
    var phonePush: AppRoute? { ["investments": AppRoute.investments, "debts": .debts, "loan-new": .debts][name] }

    private static let env = ProcessInfo.processInfo.environment

    /// The route from `FINLYNQ_ROUTE`, or nil when it is unset.
    static let current: DebugRoute? = env["FINLYNQ_ROUTE"].map { DebugRoute($0) }
    /// The picks from `FINLYNQ_THEN`, in order.
    static let then: [DebugRoute] = (env["FINLYNQ_THEN"] ?? "").split(separator: ",").map { DebugRoute(String($0)) }
    /// Posted on the main thread for each `FINLYNQ_THEN` pick, with the route as the object. RootView applies it.
    static let pick = Notification.Name("FinlynqDebugPick")

    static var colorScheme: ColorScheme? {
        switch env["FINLYNQ_APPEARANCE"] {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    private static var isReady = false

    /// Tells a screenshot script that the route's screen is on screen, then makes the `FINLYNQ_THEN` picks. Writes once
    /// per launch, and once more after the last pick.
    static func markReady() {
        guard let current, !isReady else { return }
        isReady = true
        log("FINLYNQ_READY \(current.name)")
        guard let last = then.last else { return settle(current.name) }
        Task {
            for route in then {
                try? await Task.sleep(for: .seconds(1))
                NotificationCenter.default.post(name: pick, object: route)
            }
            try? await Task.sleep(for: .seconds(1))
            log("FINLYNQ_READY \(last.name)")
            settle(last.name)
        }
    }

    private static func log(_ line: String) { FileHandle.standardError.write(Data("\(line)\n".utf8)) }

    private static func settle(_ route: String) {
        #if os(macOS)
        if env["FINLYNQ_SNAPSHOT"] != nil {
            // Draws the window into a PNG from inside the app, so a capture works without Screen Recording and
            // while the screen is locked. Waits for data and animations to settle first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { snapshot(route: route) }
        }
        #endif
    }

    #if os(macOS)
    private static func snapshot(route: String) {
        // The Settings window for the settings routes, else the main window (the widest).
        let visible = NSApp.windows.filter(\.isVisible)
        let settings = current?.name.hasPrefix("settings-") == true
        let main = settings ? visible.min { $0.frame.width < $1.frame.width } : visible.max { $0.frame.width < $1.frame.width }
        // A sheet is its own window, so a route that opens one (add, budget-rules) captures the sheet.
        let window = main?.attachedSheet ?? main
        if let content = window?.contentView {
            let fit = content.fittingSize, room = content.bounds.size
            if fit.height > room.height + 1 || fit.width > room.width + 1 {
                log("FINLYNQ_OVERFLOW \(route) \(Int(fit.width))x\(Int(fit.height)) > \(Int(room.width))x\(Int(room.height))")
            }
        }
        guard let view = window?.contentView?.superview ?? window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // The PNG goes out on stderr as base64: the sandbox keeps files inside the container, and macOS stops other
        // apps from reading the container.
        guard let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("FINLYNQ_SNAPSHOT failed\n".utf8))
            return
        }
        FileHandle.standardError.write(Data("FINLYNQ_SNAPSHOT \(png.base64EncodedString())\n".utf8))
    }
    #endif

    /// A category's spending this month so far, as Insights' Month period opens it.
    private static func spending(_ id: Int) -> AppRoute {
        .categorySpending(id, start: BudgetModel.monthKey(Fixtures.today) + "-01", end: APIDate.string(Fixtures.today))
    }

    /// account-edit, loan-edit and goal-edit are the page with its editor open, and goal-complete the goal asking to be
    /// marked complete; budget-line, budget-rules and budget-rule are the category with a sheet open.
    private static func detailKey(_ key: String) -> String {
        if ["account-edit", "loan-edit", "goal-edit", "goal-complete"].contains(key) { return String(key.prefix { $0 != "-" }) }
        return key.hasPrefix("budget-") ? "category" : key
    }

    init(_ value: String) {
        name = value
        let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
        // forecast-<sheet> is Forecast with that sheet or page open (ForecastView.openDebugRoute).
        let key = parts.first.map { $0.hasPrefix("forecast-") ? "forecast" : $0 } ?? ""
        let arg = parts.count == 2 ? parts[1] : nil
        let roots: [String: (RootView.Tab, AppRoute)] = [
            "home": (.home, .home), "activity": (.activity, .activity), "calendar": (.activity, .activity), "forecast": (.plan, .forecast),
            "budget": (.plan, .budget), "bills": (.plan, .bills), "goals": (.plan, .goals), "activity-new": (.activity, .activity),
            "accounts": (.wealth, .accounts), "investments": (.wealth, .investments), "debts": (.wealth, .debts),
            "loan-new": (.wealth, .debts), "insights": (.insights, .insights), "activity-days": (.activity, .activity)
        ]
        // Pushed screens and the root they are pushed from.
        let pushes: [String: (String, AppRoute)] = [
            "review": ("activity", .review), "payees": ("home", .payeesTags), "attention": ("home", .attention), "rules": ("home", .rules),
            "statement": ("insights", .statement), "netWorth": ("insights", .netWorth), "tax": ("insights", .tax),
            "applepay": ("home", .applePay), "categories": ("home", .categories), "settings-categories": ("home", .categories)
        ]
        let details: [String: (String, (Int) -> AppRoute)] = [
            "transaction": ("activity", AppRoute.transaction), "loan": ("debts", AppRoute.loan),
            "account": ("accounts", AppRoute.account), "goal": ("goals", AppRoute.goal), "category": ("budget", AppRoute.category),
            "categories": ("home", { _ in .categories }), "categories-refused": ("home", { _ in .categories }),
            "settings-categories": ("home", { _ in .categories }),
            "spending": ("insights", Self.spending)
        ]
        var root = "home"
        if roots[key] != nil, arg == nil || calendarDay != nil {
            root = key
        } else if let push = pushes[key], arg == nil {
            root = push.0
            pushed = push.1
        } else if let detail = details[Self.detailKey(key)], let id = arg.flatMap({ Int($0) }) {
            // budget-line, budget-rules and budget-rule:<id> are the category with its Budget sheet (Mac: popover),
            // rules page or rule editor open (CategoryDetailView).
            root = detail.0
            pushed = detail.1(id)
        } else if key == "holding", let arg, !arg.isEmpty {
            root = "investments"
            pushed = .holding(arg)
        } else if value == "add" || value == "add-invest" {
            sheet = .add(value == "add" ? .expense : .invest)
        } else if value == "import" || value == "import-mapping" {
            root = "activity"
            sheet = .importStatement
        } else if value == "settings" {
            sheet = .settings
        } else if isStandalone || ["general", "data", "payees", "import", "security"].map({ "settings-" + $0 }).contains(value) {
            // The Mac Settings tabs open in their own window over Home (DebugOpenSettings).
            root = "home"
        } else {
            FileHandle.standardError.write(Data("FINLYNQ_ROUTE \(value) is unknown, opening Home\n".utf8))
        }
        if let entry = roots[root] {
            tab = entry.0
            sidebar = sheet == .settings ? .settings : .route(entry.1)
        }
        // Apple Pay and Categories open from Settings, but a debug push lands on Home's stack: the iPad Settings
        // detail drops a debug push, which left the applepay route on Settings.
    }
}

extension View {
    /// Pushes the debug route's screen onto a navigation stack and reports when the route is ready.
    /// `tab` is the stack's iPhone tab, or nil for the iPad and Mac detail stack. `path` is the stack's bound path: the
    /// push goes through it, as a tap on a row does.
    func debugStack(tab: RootView.Tab?, path: Binding<NavigationPath>) -> some View {
        modifier(DebugStack(tab: tab, path: path))
    }

    /// `calendar:<YYYY-MM-DD>`: selects the day's first transaction once the month loads, which picks the day in the
    /// Mac calendar (its day table follows the inspector's row).
    func debugCalendarDay(_ store: ActivityStore) -> some View {
        onChange(of: store.rows) {
            guard let day = DebugRoute.current?.calendarDay,
                  let row = store.rows.first(where: { $0.date.prefix(10) == APIDate.string(day) }) else { return }
            store.selected = row.id
            store.selection = [row.id]
        }
    }

    /// Presents the debug route's add sheet.
    func debugSheet() -> some View { modifier(DebugSheet()) }

    /// Applies `FINLYNQ_APPEARANCE` and, on the Mac, `FINLYNQ_WINDOW`.
    func debugWindow() -> some View {
        preferredColorScheme(DebugRoute.colorScheme)
        #if os(macOS)
            .modifier(DebugOpenSettings())
            .task {
                let size = ProcessInfo.processInfo.environment["FINLYNQ_WINDOW"]?.split(separator: "x").compactMap { Double($0) }
                guard let size, size.count == 2 else { return }
                // AppKit shrinks a window to fit above the Dock. Turn that off so the window gets the exact size.
                if let method = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.constrainFrameRect(_:to:))) {
                    let keep: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, rect, _ in rect }
                    method_setImplementation(method, imp_implementationWithBlock(keep))
                }
                // SwiftUI may still place or restore the window after launch, so hold the frame for a few seconds.
                let frame = NSRect(x: 0, y: 0, width: size[0], height: size[1])
                for _ in 0..<20 {
                    if let window = NSApp.windows.first(where: { $0.isVisible }), window.frame != frame {
                        window.setFrame(frame, display: true)
                    }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        #endif
    }
}

#if os(macOS)
/// Opens the Settings window for the `settings-…` routes.
private struct DebugOpenSettings: ViewModifier {
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.task { if DebugRoute.current?.name.hasPrefix("settings-") == true { openSettings() } }
    }
}
#endif

private struct DebugStack: ViewModifier {
    let tab: RootView.Tab?
    @Binding var path: NavigationPath
    @State private var pushed = false

    func body(content: Content) -> some View {
        if let route = DebugRoute.current, tab == nil || tab == route.tab {
            let push = route.pushed ?? (tab == nil ? nil : route.phonePush)
            // On iPad and Mac the settings route is a sidebar item, so the detail stack is the screen.
            let isScreen = route.sheet == nil || (tab == nil && route.sheet == .settings)
            content
                .onAppear {
                    // Pushing during the first layout pass loops in NavigationState updates and leaves a blank
                    // window, so push once the root is on screen. Once: popping back shows the root.
                    // The root screen's own destination shows the page, and `RouteDestination` reports ready.
                    if let push, !pushed {
                        pushed = true
                        DispatchQueue.main.async { path.append(push) }
                    } else if push == nil, isScreen {
                        DebugRoute.markReady()
                    }
                }
        } else {
            content
        }
    }
}

private struct DebugSheet: ViewModifier {
    @State private var kind: AddModel.Kind?
    @State private var importing = false

    /// Fixtures/import-preview.json's rows as "Date,Description,Amount,Balance" with US dates and a running balance.
    private static var sampleCSV: Data {
        let preview = Fixtures.data(for: "/api/import/preview").flatMap { try? JSONDecoder().decode(ImportPreview.self, from: $0) }
        var balance = -9057.95
        let rows = ((preview?.valid ?? []) + (preview?.duplicates ?? [])).sorted { $0.date > $1.date }.map { row in
            defer { balance -= row.amount }
            let parts = row.date.split(separator: "-")
            let date = parts.count == 3 ? "\(parts[1])/\(parts[2])/\(parts[0])" : row.date
            return "\(date),\"\(row.payee)\",\(String(format: "%.2f", row.amount)),\(String(format: "%.2f", balance))"
        }
        return Data((["Date,Description,Amount,Balance"] + rows).joined(separator: "\n").utf8)
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $kind) { AddSheet(kind: $0).onAppear { DebugRoute.markReady() } }
            .sheet(isPresented: $importing) {
                // Fixture mode answers the preview with Fixtures/import-preview.json, whatever the file holds. The file is
                // that preview as a bank would write it, so the column editor has cells to read.
                ImportSheet(sample: UploadFile(filename: "chequing-nov.csv", data: Self.sampleCSV),
                            startEditing: DebugRoute.current?.name == "import-mapping")
                    .onAppear { DebugRoute.markReady() }
            }
            .onAppear {
                if case .add(let kind) = DebugRoute.current?.sheet { self.kind = kind }
                importing = DebugRoute.current?.sheet == .importStatement
            }
    }
}
extension ShellPlace {
    /// A `FINLYNQ_THEN` pick: the route's tab and push with tabs (iPhone), else its sidebar item and push.
    mutating func debugPick(_ object: Any?, tab: Binding<RootView.Tab>, tabs: Bool) {
        guard let route = object as? DebugRoute else { return }
        if tabs {
            tab.wrappedValue = route.tab
            if let push = route.pushed ?? route.phonePush { tabPaths[route.tab, default: NavigationPath()].append(push) }
            return
        }
        sidebar = route.sidebarPick
        detailPath = NavigationPath()
        debtsLoan = nil
        if route.sidebarPick == route.sidebar, let push = route.pushed { detailPath.append(push) }
    }
}

/// The last write fixture mode answered, as a hidden text element (`fixtureLastWrite`) UI tests read to check what a
/// save sent. "none" before the first write. UI tests find it through accessibility, so it stays there, but VoiceOver
/// never lands on it.
struct FixtureLastWrite: View {
    @Environment(Session.self) private var session
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        if let fixtures = session.api.fixtures {
            Text(fixtures.writes.last?.line ?? "none")
                .font(.system(size: 1)).opacity(0.01).frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(voiceOver)
                .accessibilityIdentifier("fixtureLastWrite")
        }
    }
}
#endif

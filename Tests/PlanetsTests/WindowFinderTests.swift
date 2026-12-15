import AppKit
import Testing
import PlanetsCore
@testable import Planets

@Suite struct WindowFinderTests {
    let screens = [CGRect(x: 0, y: 30, width: 1000, height: 570), CGRect(x: -800, y: -60, width: 800, height: 660)]

    @Test func searchMatchesWholeTitlesAppsAndWorkspaceState() {
        let first = WindowFinder.Entry(id: 1, pid: 10, app: "Browser", title: String(repeating: "📄", count: 80) + " Café", workspace: "2", state: .minimized)
        let second = WindowFinder.Entry(id: 2, pid: 10, app: "Browser", title: "New Tab", workspace: "3")
        let third = WindowFinder.Entry(id: nil, pid: 20, app: "Editor", title: "", state: .hidden)
        let all = [first, second, third]
        #expect(WindowFinder.filter(all, query: "  \t ") == all)
        #expect(WindowFinder.filter(all, query: "BROW") == [first, second])
        #expect(WindowFinder.filter(all, query: "cafe  bro") == [first])
        #expect(WindowFinder.filter(all, query: "minim 2") == [first])
        #expect(WindowFinder.filter(all, query: "workspace 3") == [second])
        #expect(WindowFinder.filter(all, query: "hidden ed") == [third])
        #expect(WindowFinder.filter(all, query: "editor tab").isEmpty)
    }

    @Test func displayPreservesProfilesAndOriginalTitleForSearchAndAccessibility() {
        var entry = WindowFinder.Entry(id: 1, pid: 10, app: "Browser", title: "Docs - Browser - Work", workspace: "1")
        #expect(entry.displayTitle == "Docs - Work")
        #expect(entry.description.contains(entry.title))
        entry.title = "Docs - Browser (Private)"
        #expect(entry.displayTitle == "Docs (Private)")
        entry.title = "Docs — Browser"
        #expect(entry.displayTitle == "Docs")
        entry.title = "Docs — Browser tools"
        #expect(entry.displayTitle == entry.title)
        entry.title = ""
        #expect(entry.displayTitle == "Browser")
    }

    @Test func everyWindowStaysDirectlyAccessibleInLargeLists() {
        let browser = (1...120).map { index in
            WindowFinder.Entry(id: UInt32(index), pid: 10, app: "Browser", title: "Tab \(index)", workspace: String(index % 4))
        }
        let editor = WindowFinder.Entry(id: 999, pid: 20, app: "Editor", title: "Docs", workspace: "2")
        let all = browser + [editor]
        #expect(WindowFinder.filter(all, query: "") == all)
        #expect(WindowFinder.filter(all, query: "browser") == browser)
        #expect(WindowFinder.filter(all, query: "docs") == [editor])
    }

    @Test func appSearchKeepsMenuOrderAndPutsUnknownLocationsLast() {
        let entries = ["", "2", "10", "Design", "1", "2"].enumerated().map { index, workspace in
            WindowFinder.Entry(id: UInt32(index), pid: 10, app: "Browser", title: "Tab \(index)", workspace: workspace,
                               state: index == 5 ? .minimized : .normal)
        }
        let ordered = WindowFinder.ordered(entries, workspaces: ["Design", "1", "2"])
        #expect(WindowFinder.filter(ordered, query: "Browser").map(\.id) == [3, 4, 5, 1, 2, 0])
    }

    @MainActor @Test func workspaceLocationsStayVisibleWhileFiltering() throws {
        let entries = ["1", "1", "2", "3"].enumerated().map { index, workspace in
            WindowFinder.Entry(id: UInt32(index), pid: -1, app: index == 3 ? "Editor" : "Browser", title: "Tab \(index)", workspace: workspace)
        }
        let controller = WindowSearch(entries: entries, current: "2") { _ in }
        let view = controller.view
        let field = controller.searchField
        let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        field.stringValue = "Browser"
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        let scope = try #require(view.subviews.flatMap(\.subviews).compactMap { $0 as? NSPopUpButton }.first)
        #expect(scope.itemArray.map { $0.badge?.stringValue } == ["0", "3", "2", "1", "0"])
        scope.selectItem(withTitle: "Space 2")
        let action = try #require(scope.action)
        #expect(NSApp.sendAction(action, to: scope.target, from: scope))
        #expect(table.numberOfRows == 1)
        let cell = try #require(controller.tableView(table, viewFor: nil, row: 0))
        #expect(cell.accessibilityLabel() == "Current workspace 2, Browser — Tab 2")
    }

    @Test func exactTitlesRankAheadOfSubstrings() {
        let tabs = (1...4).map { WindowFinder.Entry(id: UInt32($0), pid: 1, app: "Browser", title: "Tab \($0)0") }
        let last = WindowFinder.Entry(id: 10, pid: 2, app: "Editor", title: "Tab 1")
        #expect(WindowFinder.filter(tabs + [last], query: "tab 1") == [last, tabs[0]])
    }

    @MainActor @Test func findWindowKeepsItsSizeAndSelectionWhenResultsChange() throws {
        let windows = (1...7).map { WindowFinder.Entry(id: UInt32($0), pid: 1, app: "Browser", title: "Tab \($0)", state: .minimized) }
        var opened: [WindowFinder.Entry] = []
        let controller = WindowSearch(entries: windows) { opened.append($0) }
        let view = controller.view
        let field = controller.searchField
        let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        let editor = NSTextView()
        let size = controller.preferredContentSize
        func command(_ selector: Selector) {
            let handled = controller.control(field, textView: editor, doCommandBy: selector)
            #expect(handled)
        }
        func search(_ text: String) {
            field.stringValue = text
            controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            #expect(controller.preferredContentSize == size)
        }
        #expect(table.numberOfRows == windows.count)
        command(#selector(NSResponder.moveDown(_:)))
        #expect(table.selectedRow == 1)
        search("Tab")
        command(#selector(NSResponder.moveDown(_:)))
        controller.finishDiscovery([.init(id: 32, pid: 1, app: "Browser", title: "Tab", state: .minimized)])
        #expect(table.selectedRow == 2)
        command(#selector(NSResponder.insertNewline(_:)))
        #expect(opened == [windows[1]])
        search("no results")
        #expect(table.numberOfRows == 0)
        command(#selector(NSResponder.insertNewline(_:)))
        #expect(opened.count == 1)
        command(#selector(NSResponder.cancelOperation(_:)))
        #expect(field.stringValue.isEmpty)
        #expect(table.numberOfRows == 8)
        search("Tab 7")
        command(#selector(NSResponder.insertNewline(_:)))
        #expect(opened == [windows[1], windows[6]])
    }

    @Test func coverageUsesOnlyTheUnionOfWindowsInFront() {
        let frame = CGRect(x: 0, y: 40, width: 500, height: 400)
        let target = WindowVisibility.Layer(id: 1, frame: frame)
        func blocker(_ id: WindowID, _ x: CGFloat, _ width: CGFloat, _ height: CGFloat = 400) -> WindowVisibility.Layer {
            .init(id: id, frame: CGRect(x: x, y: 40, width: width, height: height))
        }
        func state(_ layers: [WindowVisibility.Layer]) -> WindowFinder.State {
            WindowVisibility(screens: screens, frontToBack: layers).state(of: target.id)
        }
        #expect(state([target, blocker(2, 0, 500)]) == .normal)
        #expect(state([blocker(2, 0, 500), target]) == .covered)
        #expect(state([blocker(2, 0, 200), blocker(3, 200, 200), target]) == .covered)
        #expect(state([blocker(2, 0, 200), blocker(3, 50, 200), target]) == .normal)
        #expect(state([blocker(2, 0, 500, 200), target]) == .covered)
        #expect(state([blocker(2, 0, 500, 40), target]) == .normal)
    }

    @Test func coveredFloatsOnVisibleSpacesAreDistinctFromParkedWindows() throws {
        let frame = screens[0]
        var world = World(workspaceNames: ["1", "2"])
        world.setMonitors([Monitor(id: 1, name: "Main", frame: frame, visibleFrame: frame, isMain: true)])
        world.addWindow(WindowCandidate(id: 1, pid: 10, bundleID: nil, appName: "Editor", title: "Notes",
                                        frame: frame, prefersFloating: true), workspace: "1")
        let visibility = WindowVisibility(screens: screens, frontToBack: [.init(id: 2, frame: frame), .init(id: 1, frame: frame)])
        let window = try #require(world.windows[1])
        #expect(visibility.state(of: window, in: world, parked: false) == .covered)
        #expect(visibility.state(of: window, in: world, parked: true) == .normal)
        world.switchWorkspace(.named("2"))
        #expect(visibility.state(of: window, in: world, parked: false) == .normal)
        _ = world.moveToScratchpad(1)
        let pad = try #require(world.windows[1])
        #expect(visibility.state(of: pad, in: world, parked: true) == .scratchpad)
    }

    @Test func visibilityUsesOnScreenPortionsAcrossDisplaysAndHandlesMissingFrames() {
        let frame = CGRect(x: -200, y: 40, width: 400, height: 400)
        let left = WindowVisibility.Layer(id: 1, frame: screens[1])
        let target = WindowVisibility.Layer(id: 2, frame: frame)
        let both = WindowVisibility(screens: screens, frontToBack: [left, target])
        #expect(both.state(of: 2) == .normal)
        #expect(WindowVisibility(screens: [screens[1]], frontToBack: [left, target]).state(of: 2) == .covered)
        #expect(both.state(of: 3) == .normal)
        let lost = frame.offsetBy(dx: 2000, dy: 0)
        #expect(both.state(of: 3, fallback: lost) == .offscreen)
        #expect(both.state(of: 2, fallback: lost) == .normal)
        #expect(WindowVisibility(screens: [], frontToBack: []).state(of: 3, fallback: lost) == .normal)
    }

    @MainActor @Test func opensOnOutOfSightWindowsAndTypingReachesEverySpace() throws {
        let states: [WindowFinder.State] = [.normal, .covered, .minimized, .hidden, .offscreen, .shelved, .scratchpad, .fullScreen]
        let windows = states.enumerated().map { index, state in
            WindowFinder.Entry(id: UInt32(index), pid: -1, app: "Browser", title: "Tab \(index)",
                               workspace: index == 0 ? "2" : "1", state: state)
        }
        var opened: [WindowFinder.Entry] = []
        let controller = WindowSearch(entries: windows, current: "1") { opened.append($0) }
        let view = controller.view
        let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        let scope = try #require(view.subviews.flatMap(\.subviews).compactMap { $0 as? NSPopUpButton }.first)
        let field = controller.searchField
        let editor = NSTextView()
        func search(_ text: String) {
            field.stringValue = text
            controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }
        #expect(scope.title == "Out of sight")
        #expect(table.numberOfRows == 6)
        #expect(controller.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(opened == [windows[1]])
        search("Tab 0")
        #expect(scope.title == "All windows")
        #expect(table.numberOfRows == 1)
        #expect(controller.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(opened.last == windows[0])
        search("minimized")
        #expect(table.numberOfRows == 1)
        search("")
        #expect(table.numberOfRows == 6)
        scope.selectItem(withTitle: "All windows")
        let action = try #require(scope.action)
        #expect(NSApp.sendAction(action, to: scope.target, from: scope))
        #expect(table.numberOfRows == windows.count)
    }

    @MainActor @Test func emptyRecoveryListOffersAllWindows() throws {
        let controller = WindowSearch(entries: [.init(id: 1, pid: -1, app: "Editor", title: "Notes")]) { _ in }
        let view = controller.view
        controller.finishDiscovery([])
        let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        #expect(table.numberOfRows == 0)
        let button = try #require(view.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }.first { $0.title == "Show All Windows" })
        #expect(!button.isHidden)
        let action = try #require(button.action)
        #expect(NSApp.sendAction(action, to: button.target, from: button))
        #expect(table.numberOfRows == 1)
        #expect(button.isHidden)
    }

    @Test func titleBarMustBeReachableEvenIfTheBodyIsVisible() {
        #expect(!WindowFinder.reachable(CGRect(x: 300, y: -200, width: 360, height: 500), on: screens))
        #expect(!WindowFinder.reachable(CGRect(x: 999, y: 599, width: 360, height: 500), on: screens))
    }

    @Test func aWindowOnAnotherDisplayIsReachable() {
        #expect(WindowFinder.reachable(CGRect(x: -600, y: -30, width: 360, height: 500), on: screens))
        #expect(WindowFinder.reachable(CGRect(x: 100, y: 40, width: 1400, height: 800), on: screens))
    }
}

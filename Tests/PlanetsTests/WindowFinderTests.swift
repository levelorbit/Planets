import CoreGraphics
import Testing
@testable import Planets

@Suite struct WindowFinderTests {
    let screens = [CGRect(x: 0, y: 30, width: 1000, height: 570), CGRect(x: -800, y: -60, width: 800, height: 660)]

    @Test func searchMatchesWholeTitlesAppsAndWorkspaceState() {
        let first = WindowFinder.Entry(id: 1, pid: 10, app: "Browser", title: String(repeating: "📄", count: 80) + " Café", workspace: "2", state: "Minimised")
        let second = WindowFinder.Entry(id: 2, pid: 10, app: "Browser", title: "New Tab", workspace: "3")
        let third = WindowFinder.Entry(id: nil, pid: 20, app: "Editor", title: "", state: "Hidden")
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

    @Test func largeListsGroupAppsButSearchAndSingleWindowsRemainDirect() {
        let browser = (1...120).map { index in
            WindowFinder.Entry(id: UInt32(index), pid: 10, app: "Browser", title: "Tab \(index)", workspace: String(index % 4))
        }
        let editor = WindowFinder.Entry(id: 999, pid: 20, app: "Editor", title: "Docs", workspace: "2")
        let all = browser + [editor]
        let overview = WindowFinder.rows(all, query: "")
        #expect(overview == [.group(app: "Browser", pid: 10, count: 120), .window(editor)])
        #expect(WindowFinder.rows(all, query: " ", workspace: "2") == [.group(app: "Browser", pid: 10, count: 30), .window(editor)])
        #expect(WindowFinder.rows(all, query: "browser") == browser.map(WindowFinder.Row.window))
        #expect(WindowFinder.rows(all, query: "docs") == [.window(editor)])
        #expect(WindowFinder.rows(all, query: "", app: "Browser") == browser.map(WindowFinder.Row.window))
        #expect(WindowFinder.rows(all, query: "docs", app: "Browser").isEmpty)
        #expect(WindowFinder.rows(all, query: "", app: "Browser", workspace: "1").count == 30)
        #expect(WindowFinder.rows(browser, query: "") == browser.map(WindowFinder.Row.window))
    }

    @Test func smallListsStayFlatAndExactTitlesRankAheadOfSubstrings() {
        let tabs = (1...4).map { WindowFinder.Entry(id: UInt32($0), pid: 1, app: "Browser", title: "Tab \($0)0") }
        let last = WindowFinder.Entry(id: 10, pid: 2, app: "Editor", title: "Tab 1")
        let all = tabs + [last]
        #expect(WindowFinder.rows(all, query: "") == all.map(WindowFinder.Row.window))
        #expect(WindowFinder.rows(all + [WindowFinder.Entry(id: 11, pid: 1, app: "Browser", title: "Docs")], query: "").count == 2)
        #expect(WindowFinder.rows(all, query: "tab 1") == [.window(last), .window(tabs[0])])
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

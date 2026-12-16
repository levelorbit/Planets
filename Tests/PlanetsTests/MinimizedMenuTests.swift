import AppKit
import PlanetsCore
import Testing
@testable import Planets

@MainActor @Suite struct MinimizedMenuTests {
    private let start = ContinuousClock.now

    private func window(_ id: Int, on space: String = "1") -> WindowManager.AwayWindow {
        .init(pid: -1, workspace: space, appName: "Browser", title: "Tab \(id) — Browser",
              reason: .minimized, since: start + .seconds(id))
    }

    @Test func sameAppWindowsRestoreIndividuallyFromTheMainMenu() throws {
        let windows = Dictionary(uniqueKeysWithValues: (1...4).map { (WindowID($0), window($0)) })
        var restored: [WindowID] = []
        let section = MinimizedMenu(windows, current: "1") { id, pid in
            #expect(pid == -1)
            restored.append(id)
        }
        let items = section.items
        #expect(items.count == 6)
        #expect(items.first?.isSeparatorItem == true)
        #expect(items[1].title == "Minimised · Space 1")
        #expect(items.dropFirst(2).map(\.title) == ["Tab 4", "Tab 3", "Tab 2", "Tab 1"])
        for item in items.dropFirst(2) {
            #expect(item.image?.size == NSSize(width: 16, height: 16))
            #expect(item.badge == nil && item.submenu == nil)
            #expect(item.action == #selector(MenuTarget.run(_:)))
            MenuTarget.shared.run(item)
        }
        #expect(restored == [4, 3, 2, 1])
        let change = try #require(WorkspaceReorder(from: "1", to: "2", in: ["1", "2"]))
        section.reorder(change)
        #expect(items[1].title == "Minimised · Space 2")
        #expect(items[2].toolTip?.contains("Workspace 2") == true)
    }

    @Test func currentSpaceComesFirstAndOverflowRemainsReachableAfterReordering() throws {
        let windows = Dictionary(uniqueKeysWithValues: (1...60).map { (WindowID($0), window($0, on: $0 < 3 ? "2" : "1")) })
        var restored: [WindowID] = []
        let section = MinimizedMenu(windows, current: "2") { id, _ in restored.append(id) }
        let items = section.items
        #expect(items.count == 7)
        #expect(items[1].title == "Minimised")
        #expect(items[2...5].map(\.title) == ["Tab 2", "Tab 1", "Tab 60", "Tab 59"])
        #expect(items[2].badge?.stringValue == "Space 2")
        let more = try #require(items.last?.submenu as? DeferredMenu)
        #expect(more.items.isEmpty)
        let change = try #require(WorkspaceReorder(from: "1", to: "2", in: ["1", "2"]))
        section.reorder(change)
        #expect(items[2].badge?.stringValue == "Space 1")
        more.menuNeedsUpdate(more)
        more.menuNeedsUpdate(more)
        #expect(more.items.count == 56)
        #expect(more.items.first?.badge?.stringValue == "Space 2")
        for item in Array(items[2...5]) + more.items { MenuTarget.shared.run(item) }
        #expect(restored.count == 60 && Set(restored) == Set(windows.keys))
    }

    @Test func onlyMinimizedWindowsGetDirectRowsAndFullTitlesRemainAvailable() throws {
        var hidden = window(1)
        hidden.reason = .hidden
        let empty = MinimizedMenu([1: hidden], current: nil) { _, _ in Issue.record("Unexpected restore") }
        #expect(empty.items.isEmpty)
        var long = window(2)
        long.title = String(repeating: "🌍", count: 100)
        let section = MinimizedMenu([1: hidden, 2: long], current: nil) { _, _ in }
        let items = section.items
        #expect(items.count == 3)
        let item = try #require(items.last)
        #expect(item.title.hasSuffix("…"))
        #expect(item.toolTip?.contains(long.title) == true)
        #expect(item.accessibilityLabel()?.contains(long.title) == true)
    }
}

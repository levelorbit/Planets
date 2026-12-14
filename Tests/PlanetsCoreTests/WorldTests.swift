import CoreGraphics
import Foundation
import Testing
@testable import PlanetsCore

private let left = Monitor(id: 1, name: "Left", frame: CGRect(x: 0, y: 0, width: 1000, height: 600), visibleFrame: CGRect(x: 0, y: 30, width: 1000, height: 570), isMain: true)
private let right = Monitor(id: 2, name: "Right", frame: CGRect(x: 1000, y: 0, width: 800, height: 600), visibleFrame: CGRect(x: 1000, y: 0, width: 800, height: 600), isMain: false)

private func candidate(_ id: WindowID, floating: Bool = false) -> WindowCandidate {
    WindowCandidate(id: id, pid: 100 + Int32(id), bundleID: "test.app\(id)", appName: "App \(id)", title: "Window \(id)", frame: CGRect(x: 100, y: 100, width: 400, height: 300), prefersFloating: floating)
}

private func world(monitors: [Monitor] = [left]) -> World {
    var settings = LayoutSettings()
    settings.innerGap = 0
    settings.outerGap = 0
    var world = World(workspaceNames: ["1", "2", "3"], settings: settings)
    world.setMonitors(monitors)
    return world
}

private func placed(_ w: World) -> [WindowID: Placement] {
    var copy = w
    return copy.placements()
}

@Suite struct WorldTests {
    @Test func monitorsGetDistinctWorkspaces() {
        let w = world(monitors: [right, left])
        #expect(w.visible[1] == "1")
        #expect(w.visible[2] == "2")
        #expect(w.focusedMonitor == 1)
    }

    @Test func swappingWholeWorkspacesPreservesTilesFocusAndHistory() throws {
        var w = world()
        for id: WindowID in 1...12 {
            w.addWindow(candidate(id))
            w.noteFocus(id)
        }
        w.addWindow(candidate(13, floating: true))
        w.addWindow(candidate(14), workspace: "2")
        w.noteFocus(14)
        w.noteFocus(12)
        let original = w
        let reorder = try #require(WorkspaceReorder(from: "1", to: "2", in: ["1", "2", "3"]))
        w.reorderWorkspaces(reorder)
        #expect(w.focusedWorkspaceName == "2")
        #expect(w.previousWorkspace == "1")
        #expect(w.focusedWindow == 12)
        #expect(w.workspaceOrder == original.workspaceOrder)
        #expect(w.workspaces["2"]?.arrangement == original.workspaces["1"]?.arrangement)
        #expect(w.workspaces["2"]?.shelved.isEmpty == false)
        #expect(w.workspaces["2"]?.floating == [13])
        #expect(w.workspaces["2"]?.name == "2")
        #expect(w.windows[14]?.workspace == "1")
        #expect(w.windows[13]?.workspace == "2")
        #expect(placed(w) == placed(original))
        w.reorderWorkspaces(reorder)
        #expect(w.workspaces == original.workspaces)
        #expect(w.windows == original.windows)
        #expect(w.visible == original.visible)
        #expect(w.previousWorkspace == original.previousWorkspace)
    }

    @Test func swappingScreensKeepsEachLayoutOnItsDisplayUnlessPinned() throws {
        var w = world(monitors: [left, right])
        w.addWindow(candidate(1), workspace: "1")
        w.addWindow(candidate(2), workspace: "2")
        let reorder = try #require(WorkspaceReorder(from: "1", to: "2", in: ["1", "2", "3"]))
        let frames = placed(w)
        w.reorderWorkspaces(reorder)
        #expect(placed(w) == frames)
        #expect(w.visible == [1: "2", 2: "1"])
        w.pinnedMonitors = ["1": "Right", "2": "Left"]
        w.reorderWorkspaces(reorder)
        #expect(w.visible == [1: "2", 2: "1"])
        #expect(placed(w)[1] == frames[2])
        #expect(placed(w)[2] == frames[1])
    }

    @Test func swappingHiddenWorkspacesDoesNotSwitchAndExchangesMissingEntries() throws {
        var w = world()
        w.addWindow(candidate(2), workspace: "2")
        let reorder = try #require(WorkspaceReorder(from: "2", to: "3", in: ["1", "2", "3"]))
        w.reorderWorkspaces(reorder)
        #expect(w.focusedWorkspaceName == "1")
        #expect(w.windows[2]?.workspace == "3")
        var saved = ["2": 9, "1": 1]
        reorder.remap(&saved)
        #expect(saved == ["3": 9, "1": 1])
        #expect(WorkspaceReorder(from: "1", to: "1", in: ["1", "2", "3"]) == nil)
        #expect(WorkspaceReorder(from: "2", to: World.scratchpad, in: ["1", "2", "3"]) == nil)
    }

    @Test func movingAcrossSeveralWorkspacesShiftsOnlyTheInterveningRows() throws {
        var w = world()
        for id: WindowID in 1...4 { w.addWindow(candidate(id), workspace: String(id)) }
        w.noteFocus(3)
        w.noteFocus(1)
        let original = w
        let move = try #require(WorkspaceReorder(from: "1", to: "4", in: ["1", "3", "4"]))
        w.reorderWorkspaces(move)
        #expect(w.focusedWorkspaceName == "4")
        #expect(w.previousWorkspace == "1")
        #expect(w.focusedWindow == 1)
        #expect(w.workspace(of: 2) == "2")
        #expect(w.workspace(of: 3) == "1")
        #expect(w.workspace(of: 4) == "3")
        #expect(placed(w) == placed(original))
        var memory = ["1": "A", "2": "B", "4": "D"]
        move.remap(&memory)
        #expect(memory == ["2": "B", "3": "D", "4": "A"])
        w.reorderWorkspaces(move.reversed)
        #expect(w.workspaces == original.workspaces)
        #expect(w.windows == original.windows)
        #expect(w.visible == original.visible)
        #expect(w.previousWorkspace == original.previousWorkspace)
    }

    @Test func swapWindowsTradesTiles() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        w.addWindow(candidate(3, floating: true))
        w.addWindow(candidate(4), workspace: "2")
        w.swapWindows(1, 2)
        #expect(placed(w)[2] == .frame(CGRect(x: 0, y: 30, width: 500, height: 570)))
        #expect(placed(w)[1] == .frame(CGRect(x: 500, y: 30, width: 500, height: 570)))
        let before = w.workspaces["1"]!.tiled
        w.swapWindows(1, 3)
        w.swapWindows(1, 4)
        #expect(w.workspaces["1"]!.tiled == before)
        #expect(w.windows[4]?.workspace == "2")
    }

    @Test func newWindowsTileOnFocusedWorkspace() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        let placed = placed(w)
        #expect(placed[1] == .frame(CGRect(x: 0, y: 30, width: 500, height: 570)))
        #expect(placed[2] == .frame(CGRect(x: 500, y: 30, width: 500, height: 570)))
    }

    @Test func switchingHidesTheOldWorkspace() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        let r1 = w.switchWorkspace(.named("2"))
        #expect(r1)
        #expect(placed(w)[1] == .hidden)
        #expect(w.previousWorkspace == "1")
        let r2 = w.switchWorkspace(.back)
        #expect(r2)
        #expect(w.focusedWorkspaceName == "1")
        let r3 = w.switchWorkspace(.named("1"))
        #expect(!r3)
    }

    @Test func switchingToAWorkspaceOnAnotherMonitorMovesFocusThere() {
        var w = world(monitors: [left, right])
        w.switchWorkspace(.named("2"))
        #expect(w.focusedMonitor == 2)
        #expect(w.visible[1] == "1")
    }

    @Test func focusOnHiddenWindowRevealsItsWorkspace() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.switchWorkspace(.named("2"))
        let r4 = w.noteFocus(1)
        #expect(r4 == .revealedWorkspace("1"))
        #expect(w.focusedWorkspaceName == "1")
    }

    @Test func movingAWindowAwayHandsFocusToTheNextOne() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        let next = w.moveWindow(2, to: .named("3"), follow: false)
        #expect(next == 1)
        #expect(w.windows[2]?.workspace == "3")
        #expect(placed(w)[2] == .hidden)
        #expect(placed(w)[1] == .frame(CGRect(x: 0, y: 30, width: 1000, height: 570)))
    }

    @Test func closingTheFocusedWindowNamesASuccessor() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        let r5 = w.removeWindow(2)
        #expect(r5 == 1)
        let r6 = w.removeWindow(1)
        #expect(r6 == nil)
    }

    @Test func directionalFocusAndSwap() {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        let r7 = w.focus(.up)
        #expect(r7 == .window(2))
        let r8 = w.focus(.left)
        #expect(r8 == .window(1))
        let r9 = w.focus(.right)
        #expect(r9 == .window(2))
        let r10 = w.move(.left)
        #expect(r10 == .window(2))
        #expect(w.workspaces["1"]?.tiled == [2, 1, 3])
    }

    @Test func focusCrossesMonitorsAtTheEdge() {
        var w = world(monitors: [left, right])
        w.addWindow(candidate(1)); w.noteFocus(1)
        let r11 = w.focus(.right)
        #expect(r11 == .emptyMonitor(2))
        #expect(w.focusedWorkspaceName == "2")
        w.addWindow(candidate(2)); w.noteFocus(2)
        let r12 = w.focus(.left)
        #expect(r12 == .window(1))
    }

    @Test func movingAtTheEdgeCarriesTheWindowToTheNextMonitor() {
        var w = world(monitors: [left, right])
        w.addWindow(candidate(1)); w.noteFocus(1)
        let r13 = w.move(.right)
        #expect(r13 == .window(1))
        #expect(w.windows[1]?.workspace == "2")
        #expect(w.focusedMonitor == 2)
    }

    @Test func floatingWindowsKeepTheirFrame() {
        var w = world()
        w.addWindow(candidate(1, floating: true)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        let placed = placed(w)
        #expect(placed[1] == .frame(CGRect(x: 100, y: 100, width: 400, height: 300)))
        #expect(placed[2] == .frame(CGRect(x: 0, y: 30, width: 1000, height: 570)))
    }

    @Test func toggleFloatingRoundTrip() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        w.setFloating(2, .toggle)
        #expect(w.windows[2]?.isFloating == true)
        #expect(w.workspaces["1"]?.tiled == [1])
        w.setFloating(2, .toggle)
        #expect(w.workspaces["1"]?.tiled == [1, 2])
    }

    @Test func adHocWorkspacesDisappearWhenLeftEmpty() {
        var w = world()
        w.switchWorkspace(.named("scratch"))
        #expect(w.workspaces["scratch"] != nil)
        w.switchWorkspace(.named("1"))
        #expect(w.workspaces["scratch"] == nil)
    }

    @Test func nextAndPreviousCycle() {
        var w = world()
        w.switchWorkspace(.next)
        #expect(w.focusedWorkspaceName == "2")
        w.switchWorkspace(.previous)
        w.switchWorkspace(.previous)
        #expect(w.focusedWorkspaceName == "3")
    }

    @Test func droppingOntoAnotherWindowSwaps() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        w.dropWindow(1, at: CGPoint(x: 800, y: 300))
        #expect(w.workspaces["1"]?.tiled == [2, 1])
    }

    @Test func unpluggingAMonitorKeepsItsWorkspace() {
        var w = world(monitors: [left, right])
        w.switchWorkspace(.named("2"))
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.setMonitors([left])
        #expect(w.focusedMonitor == 1)
        #expect(placed(w)[1] == .hidden)
        w.setMonitors([left, right])
        #expect(w.visible[2] == "2")
    }

    @Test func parkingAvoidsNeighbouringDisplays() {
        let w = world(monitors: [left, right])
        let origin = w.parkingOrigin(for: CGSize(width: 400, height: 300), on: 1)
        #expect(origin == CGPoint(x: -399, y: 599))
        let other = w.parkingOrigin(for: CGSize(width: 400, height: 300), on: 2)
        #expect(other == CGPoint(x: 1799, y: 599))
    }

    @Test func scratchpadSummonsAndTucksAway() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        let next = w.moveToScratchpad(2)
        #expect(next == 1)
        #expect(w.windows[2]?.isFloating == true)
        #expect(placed(w)[2] == .hidden)
        #expect(!w.workspaceOrder.contains(World.scratchpad))
        let shown = w.setScratchpad(.toggle)
        #expect(shown == 2)
        #expect(w.focusedWindow == 2)
        guard case .frame? = placed(w)[2] else { Issue.record("scratchpad window should be on screen"); return }
        let outcome = w.noteFocus(1)
        #expect(outcome == .hidScratchpad)
        #expect(placed(w)[2] == .hidden)
        #expect(w.focusedWindow == 1)
    }

    @Test func focusingAScratchpadWindowShowsIt() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        _ = w.moveToScratchpad(1)
        let outcome = w.noteFocus(1)
        #expect(outcome == .revealedScratchpad)
        #expect(w.scratchpadMonitor == 1)
        let hidden = w.setScratchpad(.off)
        #expect(hidden == nil)
        #expect(w.scratchpadMonitor == nil)
    }

    @Test func pinnedWorkspacesOpenOnTheirDisplay() {
        var settings = LayoutSettings()
        settings.innerGap = 0
        var w = World(workspaceNames: ["1", "2", "3", "4"], settings: settings)
        w.pinnedMonitors = ["2": "secondary", "4": "Right"]
        w.setMonitors([left, right])
        #expect(w.visible[2] == "2")
        #expect(w.visible[1] == "1")
        w.switchWorkspace(.named("4"))
        #expect(w.visible[2] == "4")
        #expect(w.focusedMonitor == 2)
        #expect(w.visible[1] == "1")
        w.switchWorkspace(.named("3"))
        #expect(w.visible[2] == "3")
    }

    @Test func pinsToMissingDisplaysAreIgnored() {
        var w = World(workspaceNames: ["1", "2"])
        w.pinnedMonitors = ["2": "secondary"]
        w.setMonitors([left])
        w.switchWorkspace(.named("2"))
        #expect(w.visible[1] == "2")
    }

    @Test func aTabTakesOverItsSiblingsTile() {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        let before = placed(w)
        var tab = candidate(9)
        tab.pid = w.windows[2]!.pid
        w.replaceWindow(2, with: tab)
        let after = placed(w)
        #expect(after[9] == before[2])
        #expect(after[2] == nil)
        #expect(w.workspaces["1"]?.tiled == [1, 9, 3])
        #expect(w.workspaces["1"]?.tree?.leaves == [1, 9, 3])
    }

    @Test func windowsRestoredIntoTheScratchpadFloat() {
        var w = world()
        w.addWindow(candidate(1), workspace: World.scratchpad, floating: false)
        #expect(w.windows[1]?.isFloating == true)
        #expect(w.workspaces[World.scratchpad]?.floating == [1])
    }

    @Test func sizeCappedWindowsSitCentredInTheirTile() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.limitSize(1, to: CGSize(width: 600, height: 400))
        #expect(placed(w)[1] == .frame(CGRect(x: 200, y: 115, width: 600, height: 400)))
        w.limitSize(1, to: nil)
        #expect(placed(w)[1] == .frame(CGRect(x: 0, y: 30, width: 1000, height: 570)))
        w.limitSize(1, to: CGSize(width: 300, height: 300))
        w.removeWindow(1)
        #expect(w.maxSizes[1] == nil)
    }

    @Test func anAutomaticSplitTurnsWhenOnlyTheOtherWayFits() {
        var w = world()
        for id: WindowID in [1, 2] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.noteMinimumSize(1, CGSize(width: 600, height: 0))
        w.noteMinimumSize(2, CGSize(width: 600, height: 0))
        #expect(placed(w)[1] == .frame(CGRect(x: 0, y: 30, width: 1000, height: 285)))
        #expect(w.cramped(on: "1").isEmpty)
    }

    @Test func splitsMoveToGiveAWindowItsMinimum() {
        var w = world()
        w.addWindow(candidate(1)); w.noteFocus(1)
        w.addWindow(candidate(2)); w.noteFocus(2)
        w.noteMinimumSize(1, CGSize(width: 700, height: 0))
        #expect(placed(w)[1] == .frame(CGRect(x: 0, y: 30, width: 700, height: 570)))
        #expect(placed(w)[2] == .frame(CGRect(x: 700, y: 30, width: 300, height: 570)))
        #expect(w.cramped(on: "1").isEmpty)
    }

    @Test func severalMinimumsShareTheScreenWithoutOverlapping() {
        var w = world()
        for id: WindowID in [1, 2, 3, 4] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.noteMinimumSize(1, CGSize(width: 450, height: 0))
        w.noteMinimumSize(3, CGSize(width: 0, height: 380))
        w.noteMinimumSize(4, CGSize(width: 300, height: 0))
        #expect(w.makeRoom(on: "1").isEmpty)
        #expect(w.cramped(on: "1").isEmpty)
        let frames = placed(w).compactMapValues { placement -> CGRect? in
            if case .frame(let rect) = placement { return rect } else { return nil }
        }
        #expect(frames.count == 4)
        for (id, frame) in frames {
            let minimum = w.minSizes[id] ?? .zero
            #expect(frame.width >= minimum.width && frame.height >= minimum.height)
        }
        let rects = Array(frames.values)
        for i in rects.indices {
            for j in rects.indices where j > i {
                let overlap = rects[i].intersection(rects[j])
                #expect(overlap.isNull || overlap.width * overlap.height == 0)
            }
        }
        #expect(abs(rects.reduce(0) { $0 + $1.width * $1.height } - 1000 * 570) < 1)
    }

    @Test func theNewestArrivalFloatsWhenThereIsNoRoom() {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.noteMinimumSize(1, CGSize(width: 600, height: 400))
        w.noteMinimumSize(2, CGSize(width: 600, height: 400))
        let floated = w.makeRoom(on: "1")
        #expect(floated == [2])
        #expect(w.windows[1]?.isFloating == false)
        #expect(w.windows[3]?.isFloating == false)
        #expect(w.autoFloated == [2])
    }

    @Test func autoFloatedWindowsTileAgainWhenRoomFreesUp() {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.noteMinimumSize(3, CGSize(width: 600, height: 400))
        w.noteMinimumSize(1, CGSize(width: 600, height: 400))
        w.makeRoom(on: "1")
        #expect(w.windows[3]?.isFloating == true)
        w.removeWindow(1)
        #expect(w.windows[3]?.isFloating == false)
        #expect(w.autoFloated.isEmpty)
        #expect(w.cramped(on: "1").isEmpty)
    }

    @Test func floatingByHandIsNeverUndone() {
        var w = world()
        for id: WindowID in [1, 2] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.setFloating(2, .on)
        w.removeWindow(1)
        #expect(w.windows[2]?.isFloating == true)
    }

    @Test func makingRoomLeavesFocusAlone() {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.noteFocus(1)
        w.noteMinimumSize(1, CGSize(width: 600, height: 400))
        w.noteMinimumSize(2, CGSize(width: 600, height: 400))
        w.makeRoom(on: "1")
        #expect(w.focusedWindow == 1)
        w.removeWindow(3)
        #expect(w.focusedWindow == 1)
    }

    @Test func aWindowTooBigForTheScreenFloatsItself() {
        var w = world()
        for id: WindowID in [1, 2] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.noteMinimumSize(1, CGSize(width: 1200, height: 0))
        #expect(w.makeRoom(on: "1") == [1])
        #expect(w.windows[2]?.isFloating == false)
    }

    @Test func scratchpadWindowsNeverTile() {
        var w = world()
        w.addWindow(candidate(1), workspace: World.scratchpad, floating: true)
        w.setFloating(1, .off)
        #expect(w.windows[1]?.isFloating == true)
    }

    @Test func pointerMovesOnlyTheGrabbedEdgesAndPreservesGrabOffset() throws {
        var w = world()
        for id: WindowID in [1, 2] { w.addWindow(candidate(id)) }
        let frame = CGRect(x: 500, y: 30, width: 500, height: 570)
        let drag = try #require(w.beginResize(2, from: frame))
        let edge = CGPoint(x: 497, y: 200)
        #expect(drag.frame(from: edge, to: CGPoint(x: 397, y: 350)) == CGRect(x: 400, y: 30, width: 600, height: 570))
        #expect(drag.frame(from: edge, to: edge) == frame)
        #expect(drag.frame(from: CGPoint(x: 998, y: 599), to: CGPoint(x: 948, y: 559)) == CGRect(x: 500, y: 30, width: 450, height: 530))
        #expect(drag.frame(from: frame.center, to: edge) == nil)
        #expect(drag.frame(from: edge, to: CGPoint(x: 1010, y: 200)) == nil)
    }

    @Test func draggingPastALimitAndBackDoesNotMoveTheSplit() throws {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        let before = placed(w)
        let tree = w.focusedWorkspace?.tree
        guard case .frame(let frame) = before[1] else { Issue.record("Missing left tile"); return }
        let drag = try #require(w.beginResize(1, from: frame))
        var target = frame
        target.size.width = 40
        w.resize(drag, to: target)
        target.size.width = 350
        w.resize(drag, to: target)
        #expect(placed(w)[1] == .frame(target))
        #expect(placed(w)[2] == .frame(CGRect(x: 350, y: 30, width: 650, height: 285)))
        w.resize(drag, to: frame)
        #expect(placed(w) == before)
        #expect(w.focusedWorkspace?.tree == tree)
    }

    @Test func cornerDragResizesTwoSharedEdgesFromTheOriginalFrame() throws {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        guard case .frame(let frame) = placed(w)[3] else { Issue.record("Missing corner tile"); return }
        let drag = try #require(w.beginResize(3, from: frame))
        let target = CGRect(x: 420, y: 255, width: 580, height: 345)
        for _ in 0..<10 { w.resize(drag, to: target) }
        #expect(placed(w)[3] == .frame(target))
        #expect(placed(w)[1] == .frame(CGRect(x: 0, y: 30, width: 420, height: 570)))
        #expect(placed(w)[2] == .frame(CGRect(x: 420, y: 30, width: 580, height: 225)))
        w.removeWindow(2)
        let afterClose = placed(w)
        w.resize(drag, to: frame)
        #expect(placed(w) == afterClose)
    }

    @Test func draggingBeginsAtTheVisibleMinimumNotTheUnconstrainedRatio() throws {
        var w = world()
        for id: WindowID in [1, 2] { w.addWindow(candidate(id)) }
        w.noteMinimumSize(1, CGSize(width: 630, height: 0))
        guard case .frame(let frame) = placed(w)[1] else { Issue.record("Missing constrained tile"); return }
        let drag = try #require(w.beginResize(1, from: frame))
        var target = frame
        target.size.width += 12
        w.resize(drag, to: target)
        #expect(placed(w)[1] == .frame(target))
    }

    @Test func aWindowPutBackTakesTheSameSideAndSize() {
        var w = world()
        for id: WindowID in [1, 2] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.resize(1, .width, by: 180, edge: .right)
        let before = placed(w)[1]
        let slot = w.slot(of: 1)
        w.removeWindow(1)
        w.noteFocus(2)
        w.addWindow(candidate(3), slot: slot)
        #expect(placed(w)[3] == before)
        #expect(w.workspaces["1"]?.tiled == [3, 2])
    }

    @Test func aSavedSlotPutsAWindowBackAfterARestart() throws {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        w.resize(3, .height, by: 120, edge: .up)
        let before = placed(w)[3]
        let saved = try JSONDecoder().decode(TileSlot.self, from: JSONEncoder().encode(w.slot(of: 3)))
        w.removeWindow(3)
        w.addWindow(candidate(3), workspace: "1", slot: saved)
        #expect(placed(w)[3] == before)
    }

    @Test func aSlotWhoseNeighboursChangedFallsBackToANeighbour() {
        var w = world()
        for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
        let slot = w.slot(of: 1)
        w.removeWindow(1)
        w.removeWindow(3)
        w.addWindow(candidate(4), slot: slot)
        #expect(w.workspaces["1"]?.tiled == [4, 2])
    }

    @Test func restartRebuildsTheArrangementWhateverOrderWindowsReturnIn() throws {
        let tree = DwindleNode.split(axis: nil, ratio: 0.35,
                                     first: .split(axis: .vertical, ratio: 0.6, first: .leaf(4), second: .leaf(1)),
                                     second: .split(axis: nil, ratio: 0.7, first: .leaf(2), second: .leaf(3)))
        let arrangement = Workspace.Arrangement(tree: tree)
        let saved = try JSONDecoder().decode(Workspace.Arrangement.self, from: JSONEncoder().encode(arrangement))
        for order in permutations([1, 2, 3, 4]) {
            var w = world()
            for id in order {
                w.addWindow(candidate(id), workspace: "1", slot: saved.slot(of: id, among: w.workspaces["1"]?.tiled ?? [], workspace: "1"))
            }
            #expect(w.workspaces["1"]?.tree == tree, "returning in the order \(order)")
        }
    }

    @Test func aRestartedAppGetsItsTilesBackUnderNewNumbers() {
        for order: [WindowID] in [[11, 12], [12, 11]] {
            var w = world()
            for id: WindowID in [1, 2, 3] { w.addWindow(candidate(id)); w.noteFocus(id) }
            w.resize(1, .width, by: 150, edge: .right)
            w.resize(3, .height, by: -80, edge: .up)
            let before = placed(w)
            let saved = w.workspaces["1"]!.arrangement
            w.removeWindow(1)
            w.removeWindow(3)
            var numbers: [WindowID: WindowID] = [:]
            for id in order {
                let old: WindowID = id == 11 ? 1 : 3
                w.addWindow(candidate(id), workspace: "1", slot: saved.slot(of: old, among: w.workspaces["1"]?.tiled ?? [], workspace: "1", renumbered: numbers))
                numbers[old] = id
            }
            #expect(placed(w)[11] == before[1], "returning in the order \(order)")
            #expect(placed(w)[12] == before[3], "returning in the order \(order)")
            #expect(placed(w)[2] == before[2], "returning in the order \(order)")
        }
    }
}

private func permutations(_ ids: [WindowID]) -> [[WindowID]] {
    guard ids.count > 1 else { return [ids] }
    return ids.indices.flatMap { i in
        permutations(Array(ids[..<i] + ids[(i + 1)...])).map { [ids[i]] + $0 }
    }
}

@Suite struct DwindleLayoutTests {
    private func display(_ width: Int, _ height: Int) -> Monitor {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        return Monitor(id: 1, name: "Main", frame: rect, visibleFrame: rect, isMain: true)
    }

    private func open(_ count: WindowID, width: Int = 1440, height: Int = 900) -> World {
        var w = World(workspaceNames: ["1"])
        w.setMonitors([display(width, height)])
        for id in 1...count { w.addWindow(candidate(id)); w.noteFocus(id) }
        return w
    }

    @Test func localFoldsBorrowSpaceAndUndoInReverseOrder() {
        var w = open(5)
        var previous = [Workspace.Arrangement]()
        let five = placed(w)
        for id: WindowID in [6, 7, 8] {
            previous.append(w.focusedWorkspace!.arrangement)
            w.addWindow(candidate(id))
            w.noteFocus(id)
            let frames = placed(w)
            #expect(frames[1] == five[1])
            #expect(frames.count == Int(id))
            for value in frames.values {
                guard case .frame(let frame) = value else { Issue.record("Missing tile"); continue }
                #expect(frame.width >= 320 && frame.height >= 200)
            }
        }
        #expect(placed(w)[2] == .frame(CGRect(x: 725, y: 10, width: 705, height: 250)))
        #expect(placed(w)[8] == .frame(CGRect(x: 1083, y: 690, width: 347, height: 200)))
        for id: WindowID in [8, 7, 6] {
            w.removeWindow(id)
            #expect(w.focusedWorkspace?.arrangement == previous.removeLast())
        }
        #expect(placed(w) == five)
    }

    @Test func closingAnOlderCornerKeepsTheOtherColumnStill() {
        var w = open(8)
        w.removeWindow(8)
        w.removeWindow(7)
        let six = placed(w)
        w.removeWindow(3)
        #expect(w.focusedWorkspace?.tiled == [1, 2, 5, 4, 6])
        for id: WindowID in [1, 2, 4, 6] { #expect(placed(w)[id] == six[id]) }
        #expect(placed(w)[5] == .frame(CGRect(x: 725, y: 455, width: 348, height: 435)))
        w.removeWindow(6)
        w.removeWindow(5)
        #expect(placed(w)[1] == .frame(CGRect(x: 10, y: 10, width: 830, height: 880)))
        #expect(placed(w)[4] == .frame(CGRect(x: 850, y: 455, width: 580, height: 435)))
        w.removeWindow(4)
        #expect(placed(w) == placed(open(2)))
    }

    @Test func closingRespectsManualDividersAndLearnedMinimums() {
        var w = open(6)
        w.resize(1, .width, by: -35)
        let before = placed(w)[1]
        for id: WindowID in [3, 6, 5, 4] { w.removeWindow(id) }
        #expect(placed(w)[1] == before)

        w = open(6)
        w.resize(3, .width, by: 12)
        w.removeWindow(3)
        #expect(placed(w)[4] == .frame(CGRect(x: 725, y: 455, width: 705, height: 213)))

        w = open(6)
        w.noteMinimumSize(2, CGSize(width: 700, height: 200))
        for id: WindowID in [3, 6, 5] { w.removeWindow(id) }
        #expect(placed(w)[2] == .frame(CGRect(x: 730, y: 10, width: 700, height: 435)))
    }

    @Test func overflowCanBeFocusedAndRefillsVacancies() {
        var w = open(8, width: 1280, height: 800)
        let frames = placed(w)
        #expect(frames[6] == .hidden && frames[7] == .hidden)
        #expect(w.focusedWorkspace?.windows.count == 8)
        w.noteFocus(6)
        #expect(placed(w)[6] == frames[8])
        #expect(placed(w)[8] == .hidden)
        w.removeWindow(3)
        #expect(placed(w)[8] == frames[3])
        #expect(w.focusCycle(forward: true) == .window(7))
        #expect(placed(w)[7] == frames[8])
        w.removeWindow(6)
        w.removeWindow(7)
        #expect(w.focusedWorkspace?.shelved.isEmpty == true)
        #expect(Set(w.focusedWorkspace!.tiled) == Set(w.windows.keys))
    }

    @Test func resizingTheDisplayKeepsFocusAndBringsBackHiddenTiles() {
        var w = open(6)
        w.setMonitors([display(640, 390)])
        #expect(w.focusedWorkspace?.tiled == [6])
        #expect(w.focusedWindow == 6)
        w.setMonitors([display(2560, 1600)])
        #expect(w.focusedWorkspace?.shelved.isEmpty == true)
        #expect(Set(w.focusedWorkspace!.tiled) == Set(w.windows.keys))
        w = open(2)
        w.setMonitors([display(900, 1440)])
        #expect(placed(w)[1] == .frame(CGRect(x: 10, y: 10, width: 880, height: 705)))
    }

    @Test func closingAfterATabReplacementNeverRestoresTheOldID() {
        var w = open(6)
        w.replaceWindow(3, with: candidate(9))
        w.removeWindow(6)
        #expect(Set(w.focusedWorkspace!.tiled) == [1, 2, 4, 5, 9])
        #expect(placed(w)[3] == nil)
    }

    @Test func savedTilesAndShelfSurviveOutOfOrderRestoration() throws {
        let original = open(8, width: 1280, height: 800)
        let data = try JSONEncoder().encode(original.focusedWorkspace!.arrangement)
        let saved = try JSONDecoder().decode(Workspace.Arrangement.self, from: data)
        for order: [WindowID] in [[6, 7, 8, 5, 1, 2, 3, 4], [4, 2, 1, 3, 7, 5, 8, 6]] {
            var w = World(workspaceNames: ["1"])
            w.setMonitors([display(1280, 800)])
            for id in order {
                let slot = saved.slot(of: id, among: w.focusedWorkspace!.tiled, workspace: "1")
                w.addWindow(candidate(id), slot: slot)
            }
            #expect(w.focusedWorkspace?.arrangement == saved)
            #expect(placed(w) == placed(original))
        }
    }

    @Test func anOlderAutomaticArrangementCanFoldOnTheNextOpen() {
        var w = World(workspaceNames: ["1"])
        w.setMonitors([display(1440, 900)])
        let saved = Workspace.Arrangement(tree: DwindleNode(windows: [1, 2, 3, 4, 5]))
        for id: WindowID in [1, 2, 3, 4, 5] {
            let slot = saved.slot(of: id, among: w.focusedWorkspace!.tiled, workspace: "1")
            w.addWindow(candidate(id), slot: slot)
        }
        w.noteFocus(5)
        w.addWindow(candidate(6))
        #expect(placed(w) == placed(open(6)))
    }
}

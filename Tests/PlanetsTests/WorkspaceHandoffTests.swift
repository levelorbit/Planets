import CoreGraphics
import Testing
import PlanetsCore
@testable import Planets

@Suite struct WorkspaceHandoffTests {
    let main = CGRect(x: 10, y: 40, width: 1701, height: 1030)
    let side = CGRect(x: 1721, y: 40, width: 189, height: 1030)
    let old = CGRect(x: 965, y: 40, width: 900, height: 1030)

    @Test func missingRexTileDoesNotHoldTheVisibleWindowUntilTimeout() {
        var arrival = WorkspaceHandoff(incoming: [1, 2], placed: [1: main, 2: side])
        let actual: [WindowID: CGRect] = [1: main, 2: old]
        var scans = 0
        func visible(_ ids: Set<WindowID>) -> [WindowID: CGRect] {
            scans += 1
            return [1: main]
        }
        let readyAt = stride(from: 0, through: 350, by: 4).first { ms in
            arrival.ready(elapsed: .milliseconds(ms), applied: ms >= 8, bounds: { actual[$0] }, visible: visible)
        }
        #expect(readyAt == 20)
        #expect(scans == 1)
        #expect(arrival.missing == [2])
    }

    @Test func noScanOrDelayForExactArrivalsAndParkingOnlyPasses() {
        for incoming: [WindowID] in [[1], []] {
            var arrival = WorkspaceHandoff(incoming: incoming, placed: [1: main, 2: side])
            let ready = arrival.ready(elapsed: .zero, applied: false, bounds: { _ in main }, visible: { _ in
                Issue.record("Unexpected visibility scan")
                return [:]
            })
            #expect(ready)
            #expect(arrival.missing.isEmpty)
        }
    }

    @Test func anotherPassPreservesOnlyOutstandingTargets() {
        let previous = WorkspaceHandoff(incoming: [1, 2], placed: [1: main, 2: side])
        let next = WorkspaceHandoff(previous: previous, incoming: [3], placed: [2: side, 3: main, 4: old])
        #expect(next.targets == [2: side, 3: main])
    }

    @Test func reversingASwitchDoesNotMistakePreParkBoundsForAnArrival() {
        var arrival = WorkspaceHandoff(incoming: [1], placed: [1: main])
        let offscreen = CGRect(x: 1919, y: 1048, width: main.width, height: main.height)
        func ready(_ ms: Int, _ frame: CGRect, parking: [WindowID: Int]) -> Bool {
            arrival.ready(elapsed: .milliseconds(ms), applied: ms >= 24, parking: parking,
                          bounds: { _ in frame }, visible: { _ in [1: frame] })
        }
        #expect(!ready(0, main, parking: [1: 3]))
        #expect(!ready(24, main, parking: [1: 3]))
        #expect(!ready(28, offscreen, parking: [:]))
        #expect(ready(32, main, parking: [2: 4]))
    }

    @Test(arguments: 0...3)
    func aNewSwitchStopsObsoleteFocusWork(after step: Int) {
        let request = FocusRequest()
        var actions: [String] = []
        if step == 0 { request.cancel() }
        let result = request.perform(makeMain: {
            actions.append("main")
            if step == 1 { request.cancel() }
            return .success
        }, activate: {
            actions.append("activate")
            if step == 2 { request.cancel() }
        }, raise: {
            actions.append("raise")
            return .success
        })
        #expect(actions == Array(["main", "activate", "raise"].prefix(step)))
        #expect((result != nil) == (step == 3))
    }

    @Test func genuinelyLateWindowsKeepTheOutgoingWorkspaceVisible() {
        var arrival = WorkspaceHandoff(incoming: [2], placed: [2: side])
        let parked = CGRect(x: 1919, y: 1038, width: 900, height: 1030)
        let applying = arrival.ready(elapsed: .milliseconds(24), applied: false, bounds: { _ in old }, visible: { _ in [2: side] })
        #expect(!applying)
        let unavailable = arrival.ready(elapsed: .milliseconds(28), applied: true, bounds: { _ in nil }, visible: { _ in [:] })
        #expect(!unavailable)
        let moving = arrival.ready(elapsed: .milliseconds(80), applied: true, bounds: { _ in parked }, visible: { _ in [2: parked] })
        #expect(!moving)
        let settled = arrival.ready(elapsed: .milliseconds(84), applied: true, bounds: { _ in side }, visible: { _ in [:] })
        #expect(settled)
    }

    @Test func correctOriginDoesNotHideAnUnfinishedResize() {
        var arrival = WorkspaceHandoff(incoming: [1], placed: [1: main])
        func ready(_ ms: Int, _ width: CGFloat) -> Bool {
            let frame = CGRect(origin: main.origin, size: CGSize(width: width, height: main.height))
            return arrival.ready(elapsed: .milliseconds(ms), applied: true, bounds: { _ in frame }, visible: { _ in [1: frame] })
        }
        #expect(!ready(20, 1200))
        #expect(!ready(70, 1500))
        #expect(ready(74, main.width))
    }

    @Test func stableSizeCapsDoNotWaitForTheSwitchTimeout() {
        var arrival = WorkspaceHandoff(incoming: [1], placed: [1: main])
        let capped = CGRect(x: main.minX, y: main.minY, width: 800, height: 600)
        let first = arrival.ready(elapsed: .milliseconds(20), applied: true, bounds: { _ in capped }, visible: { _ in [1: capped] })
        let second = arrival.ready(elapsed: .milliseconds(70), applied: true, bounds: { _ in capped }, visible: { _ in [1: capped] })
        #expect(!first)
        #expect(second)
    }

    @Test func aMinimumSizeCanPreventAnExactMatch() {
        var arrival = WorkspaceHandoff(incoming: [1], placed: [1: side])
        let constrained = CGRect(x: 1010, y: 40, width: 900, height: 1030)
        let ready = arrival.ready(elapsed: .milliseconds(24), applied: true, bounds: { _ in constrained }, visible: { _ in [1: constrained] })
        #expect(ready)
        #expect(arrival.missing.isEmpty)
    }

    @Test func onlyAnUnlistedWindowOnTheActiveDesktopCanBeRetired() {
        func absent(listed: Set<WindowID> = [1], onScreen: Set<WindowID> = [1],
                    parked: Set<WindowID> = [], space: UInt64? = 1) -> Bool {
            WorkspaceHandoff.absent(2, listed: listed, onScreen: onScreen, parked: parked, space: space, activeSpace: 1)
        }
        #expect(absent())
        #expect(!absent(listed: [1, 2]))
        #expect(!absent(onScreen: [1, 2]))
        #expect(!absent(parked: [2]))
        #expect(!absent(space: 2))
        #expect(!absent(space: nil))
        #expect(!absent(listed: []))
        #expect(!absent(onScreen: []))
    }

    @Test func parkingRetriesBackOffAfterCompletedMoves() {
        #expect((0...5).map(WorkspaceHandoff.parkingDelay) == [0.15, 0.3, 1, 3, 6, 6])
    }
}

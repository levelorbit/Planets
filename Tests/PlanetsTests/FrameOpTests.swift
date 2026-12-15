import CoreGraphics
import Testing
import PlanetsCore
@testable import Planets

@Suite struct FrameOpTests {
    let tile = CGRect(x: 10, y: 40, width: 1900, height: 1030)
    let parked = CGRect(x: 1919, y: 1048, width: 1536, height: 840)

    @Test func aSmallerParkedWindowGrowsBeforeItBecomesVisible() {
        var actual = parked
        let cached = CGRect(origin: parked.origin, size: tile.size)
        let op = FrameOp(id: 1, frame: tile, kind: .reveal)
        let result = op.apply(known: cached, bounds: { actual }, move: { point in
            #expect(actual.size == tile.size)
            actual.origin = point
            return true
        }, resize: { size in
            #expect(actual.origin == parked.origin)
            actual.size = size
            return true
        })
        #expect(actual == tile)
        #expect(result == tile)
    }

    @Test func repeatedSwitchesOnlyMoveWindowsDespiteStaleReports() {
        var actual = tile
        for _ in 0..<50 {
            for kind in [FrameOp.Kind.move, .reveal] {
                let frame = kind == .move ? parked : tile
                let op = FrameOp(id: 1, frame: frame, kind: kind)
                _ = op.apply(known: parked, bounds: { actual }, move: { point in
                    actual.origin = point
                    return true
                }, resize: { _ in
                    Issue.record("Unnecessary resize during switch")
                    return false
                })
                #expect(actual.origin == frame.origin)
                #expect(actual.size == tile.size)
            }
        }
    }

    @Test func aCancelledParkOrFractionalRoundingDoesNotTriggerAResize() {
        let op = FrameOp(id: 1, frame: tile, kind: .reveal)
        for current in [tile, CGRect(x: 10, y: 40, width: 1899.5, height: 1030)] {
            _ = op.apply(known: parked, bounds: { current }, move: { _ in
                Issue.record("Already positioned")
                return false
            }, resize: { _ in
                Issue.record("Already sized")
                return false
            })
        }
    }

    @Test(arguments: [true, false])
    func windowsThatRefuseOffscreenResizesRecoverOnceVisible(silent: Bool) {
        var actual = parked
        var attempts = 0
        let op = FrameOp(id: 1, frame: tile, kind: .reveal)
        _ = op.apply(known: parked, bounds: { actual }, move: { point in
            actual.origin = point
            return true
        }, resize: { size in
            attempts += 1
            guard actual.origin == tile.origin else { return silent }
            actual.size = size
            return true
        })
        #expect(attempts == 2)
        #expect(actual == tile)
    }

    @Test func ordinaryGrowthStillMovesBeforeResizing() {
        var actual = parked
        let op = FrameOp(id: 1, frame: tile, kind: .layout)
        _ = op.apply(known: parked, bounds: { actual }, move: { point in
            actual.origin = point
            return true
        }, resize: { size in
            #expect(actual.origin == tile.origin)
            actual.size = size
            return true
        })
        #expect(actual == tile)
    }
}

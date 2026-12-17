import CoreGraphics
import PlanetsCore
import Testing
@testable import Planets

@Suite struct ParkingEdgeTests {
    let display = Monitor(id: 1, name: "Main", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                          visibleFrame: CGRect(x: 0, y: 30, width: 1920, height: 960), isMain: true)

    @Test func coversTheTallestClampedWindowOnce() throws {
        let windows = [1048, 958, 1010].map { CGRect(x: 1919, y: $0, width: 400, height: 600) }
        let edges = ParkingEdge.edges(for: windows, on: [display])
        #expect(edges.count == 1)
        let edge = try #require(edges.first)
        #expect(edge.right)
        #expect(edge.frame.maxX == 1920)
        #expect(edge.frame.minY == 958)
        #expect(edge.frame.maxY == 1080)
    }

    @Test func coversTheLeftCornerBeforeMacOSClampsTheTitleBar() throws {
        let window = CGRect(x: -399, y: 1079, width: 400, height: 600)
        let edge = try #require(ParkingEdge.edges(for: [window], on: [display]).first)
        #expect(!edge.right)
        #expect(edge.frame.minX == 0)
        #expect(edge.frame.minY < display.visibleFrame.maxY)
        #expect(edge.frame.maxY == 1080)
    }

    @Test func ignoresVisibleWindowsAndOtherDisplays() {
        let windows = [CGRect(x: 1880, y: 958, width: 400, height: 600),
                       CGRect(x: 1920, y: 958, width: 400, height: 600),
                       CGRect(x: 1919, y: 100, width: 400, height: 600)]
        #expect(ParkingEdge.edges(for: windows, on: [display]).isEmpty)
    }
}

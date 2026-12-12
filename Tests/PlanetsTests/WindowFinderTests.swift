import CoreGraphics
import Testing
@testable import Planets

@Suite struct WindowFinderTests {
    let screens = [CGRect(x: 0, y: 30, width: 1000, height: 570), CGRect(x: -800, y: -60, width: 800, height: 660)]

    @Test func titleBarMustBeReachableEvenIfTheBodyIsVisible() {
        #expect(!WindowFinder.reachable(CGRect(x: 300, y: -200, width: 360, height: 500), on: screens))
        #expect(!WindowFinder.reachable(CGRect(x: 999, y: 599, width: 360, height: 500), on: screens))
    }

    @Test func aWindowOnAnotherDisplayIsReachable() {
        #expect(WindowFinder.reachable(CGRect(x: -600, y: -30, width: 360, height: 500), on: screens))
        #expect(WindowFinder.reachable(CGRect(x: 100, y: 40, width: 1400, height: 800), on: screens))
    }
}

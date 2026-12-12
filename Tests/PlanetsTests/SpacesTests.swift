import CoreGraphics
import Testing
@testable import Planets

@Suite struct SpacesTests {
    @Test(arguments: [true, false])
    func completeGestureBeforePosting(rightward: Bool) throws {
        let packet = try #require(Spaces.gesture(rightward: rightward))
        #expect(packet.map { $0.type.rawValue } == [30, 29, 30, 29, 30, 29])
        let events = packet.filter { $0.type.rawValue == 30 }
        let end = rightward ? -1.0 : 1.0
        #expect(events.map { $0.getIntegerValueField(CGEventField(rawValue: 132)!) } == [1, 2, 4])
        #expect(events.allSatisfy { $0.getDoubleValueField(CGEventField(rawValue: 124)!) == end / 65536 })
        #expect(events.map { $0.getDoubleValueField(CGEventField(rawValue: 129)!) * end } == [0, 0, 8192])
        #expect(events.allSatisfy { $0.getIntegerValueField(CGEventField(rawValue: 123)!) == 1 })
    }
}

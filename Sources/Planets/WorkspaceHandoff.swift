import CoreGraphics
import PlanetsCore

struct WorkspaceHandoff {
    private(set) var targets: [WindowID: CGRect] = [:]
    private(set) var missing: Set<WindowID> = []
    private var undersized: [WindowID: CGSize] = [:]
    private var nextVisibilityCheck: Duration = .milliseconds(20)

    init(previous: Self? = nil, incoming: [WindowID], placed: [WindowID: CGRect]) {
        if let previous {
            targets = previous.targets.filter { placed[$0.key] == $0.value }
        }
        for id in incoming { targets[id] = placed[id] }
    }

    mutating func ready(elapsed: Duration, applied: Bool, parking: [WindowID: Int] = [:], bounds: (WindowID) -> CGRect?,
                        visible: (Set<WindowID>) -> [WindowID: CGRect]) -> Bool {
        guard !targets.keys.contains(where: { parking[$0] != nil }) else { return false }
        if targets.allSatisfy({ id, target in bounds(id)?.isClose(to: target) == true }) { return true }
        guard applied, elapsed >= nextVisibilityCheck else { return false }
        nextVisibilityCheck = elapsed + .milliseconds(50)
        let ids = Set(targets.keys)
        let frames = visible(ids)
        guard !frames.isEmpty else { return false }
        var waiting: [WindowID: CGSize] = [:]
        for (id, frame) in frames {
            guard let target = targets[id] else { return false }
            if frame.contains(target) { continue }
            guard abs(frame.minX - target.minX) <= 2, abs(frame.minY - target.minY) <= 2 else { return false }
            if frame.width < target.width - 2 || frame.height < target.height - 2 {
                waiting[id] = frame.size
            }
        }
        let resizing = waiting.contains { undersized[$0.key] != $0.value }
        undersized = waiting
        if resizing { return false }
        missing = ids.subtracting(frames.keys)
        return true
    }

    static func parkingDelay(after failures: Int) -> Double {
        let delays = [0.15, 0.3, 1, 3, 6]
        return delays[min(failures, delays.count - 1)]
    }

    static func absent(_ id: WindowID, listed: Set<WindowID>, onScreen: Set<WindowID>,
                       parked: Set<WindowID>, space: UInt64?, activeSpace: UInt64) -> Bool {
        activeSpace != 0 && space == activeSpace && !parked.contains(id)
            && !listed.contains(id) && !onScreen.contains(id) && !listed.isDisjoint(with: onScreen)
    }
}

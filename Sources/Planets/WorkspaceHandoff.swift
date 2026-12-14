import CoreGraphics
import PlanetsCore

struct WorkspaceHandoff {
    private(set) var targets: [WindowID: CGRect] = [:]
    private(set) var missing: Set<WindowID> = []
    private var nextVisibilityCheck: Duration = .milliseconds(20)

    init(previous: Self? = nil, incoming: [WindowID], placed: [WindowID: CGRect]) {
        if let previous {
            targets = previous.targets.filter { placed[$0.key] == $0.value }
        }
        for id in incoming { targets[id] = placed[id] }
    }

    mutating func ready(elapsed: Duration, applied: Bool, bounds: (WindowID) -> CGRect?,
                        visible: (Set<WindowID>) -> [WindowID: CGRect]) -> Bool {
        if targets.allSatisfy({ id, target in bounds(id)?.isClose(to: target) == true }) { return true }
        guard applied, elapsed >= nextVisibilityCheck else { return false }
        nextVisibilityCheck = elapsed + .milliseconds(50)
        let ids = Set(targets.keys)
        let frames = visible(ids)
        guard !frames.isEmpty else { return false }
        for (id, frame) in frames {
            guard let target = targets[id] else { return false }
            let atOrigin = abs(frame.minX - target.minX) <= 2 && abs(frame.minY - target.minY) <= 2
            guard atOrigin || frame.contains(target) else { return false }
        }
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

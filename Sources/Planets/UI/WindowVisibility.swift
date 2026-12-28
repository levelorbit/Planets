import CoreGraphics
import Foundation
import PlanetsCore

struct WindowVisibility: Sendable {
    struct Layer: Sendable {
        let id: WindowID
        let frame: CGRect
        var level: Int = 0
    }

    let screens: [CGRect]
    let frontToBack: [Layer]

    static func snapshot(screens: [CGRect]) -> Self {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let layers = info.compactMap { item -> Layer? in
            guard let level = item[kCGWindowLayer as String] as? Int, level >= 0, level <= CGWindowLevelForKey(.modalPanelWindow),
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let id = item[kCGWindowNumber as String] as? WindowID,
                  (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 >= 0.9,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return nil }
            return Layer(id: id, frame: frame, level: level)
        }
        return Self(screens: screens, frontToBack: layers)
    }

    func state(of window: ManagedWindow, in world: World, parked: Bool) -> WindowFinder.State {
        if window.workspace == World.scratchpad && world.scratchpadMonitor == nil { return .scratchpad }
        guard world.isVisible(window.workspace), !parked else { return .normal }
        return state(of: window.id, fallback: window.isFloating ? window.frame : nil)
    }

    func state(of id: WindowID, fallback: CGRect? = nil) -> WindowFinder.State {
        let index = frontToBack.firstIndex { $0.id == id }
        guard !screens.isEmpty, let frame = index.map({ frontToBack[$0].frame }) ?? fallback, !frame.isEmpty else { return .normal }
        guard WindowFinder.reachable(frame, on: screens) else { return .offscreen }
        guard let index, index > 0 else { return .normal }
        var visible = screens.map { $0.intersection(frame) }.filter { !$0.isEmpty }
        let area = visible.reduce(0) { $0 + $1.width * $1.height }
        let title = frame.divided(atDistance: min(frame.height, 32), from: .minYEdge).slice
        for layer in frontToBack[..<index] where layer.frame.intersects(frame) {
            visible = visible.flatMap { Self.subtract(layer.frame, from: $0) }
            if visible.isEmpty { return .covered }
        }
        let remaining = visible.reduce(0) { $0 + $1.width * $1.height }
        if remaining <= area * 0.2 { return .covered }
        if remaining <= area * 0.5 && !visible.contains(where: { !$0.intersection(title).isEmpty }) { return .covered }
        return .normal
    }

    private static func subtract(_ cover: CGRect, from rect: CGRect) -> [CGRect] {
        let cut = rect.intersection(cover)
        guard !cut.isEmpty else { return [rect] }
        return [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: cut.minY - rect.minY),
            CGRect(x: rect.minX, y: cut.maxY, width: rect.width, height: rect.maxY - cut.maxY),
            CGRect(x: rect.minX, y: cut.minY, width: cut.minX - rect.minX, height: cut.height),
            CGRect(x: cut.maxX, y: cut.minY, width: rect.maxX - cut.maxX, height: cut.height)
        ].filter { !$0.isEmpty }
    }
}

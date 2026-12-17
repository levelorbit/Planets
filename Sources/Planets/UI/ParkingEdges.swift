import AppKit
import PlanetsCore

struct ParkingEdge: Hashable {
    private static let sampleWidth: CGFloat = 128
    private static let estimatedTitleBarHeight: CGFloat = 64

    let frame: CGRect
    let right: Bool

    static func edges(for windows: some Collection<CGRect>, on monitors: [Monitor]) -> Set<ParkingEdge> {
        var edges = Set<ParkingEdge>()
        for monitor in monitors {
            let screen = monitor.frame
            let strips = windows.map { $0.intersection(screen) }.filter {
                $0.width > 0 && $0.width <= 1 && $0.maxY == screen.maxY
            }
            for right in [false, true] {
                let side = strips.filter { right ? $0.maxX == screen.maxX : $0.minX == screen.minX }
                guard let top = side.map(\.minY).min() else { continue }
                let y = top == screen.maxY - 1 ? monitor.visibleFrame.maxY - estimatedTitleBarHeight : top
                let x = right ? screen.maxX - sampleWidth : screen.minX
                edges.insert(ParkingEdge(frame: CGRect(x: x, y: y, width: sampleWidth, height: screen.maxY - y), right: right))
            }
        }
        return edges
    }

    @MainActor func makePanel() -> NSPanel? {
        guard let type = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return nil }
        let backdrop = type.init()
        guard backdrop.responds(to: NSSelectorFromString("setZoom:")) else { return nil }
        let panel = NSPanel(contentRect: Displays.toAppKit(frame), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.stationary, .ignoresCycle]
        panel.contentView?.wantsLayer = true
        let strip = CALayer()
        strip.frame = CGRect(x: right ? frame.width - 1 : 0, y: 0, width: 1, height: frame.height)
        strip.masksToBounds = true
        backdrop.frame = CGRect(x: -strip.frame.minX, y: 0, width: frame.width, height: frame.height)
        let sampleInset: CGFloat = 2
        backdrop.setValue(-sampleInset / frame.width, forKey: "zoom")
        strip.addSublayer(backdrop)
        panel.contentView?.layer?.addSublayer(strip)
        return panel
    }
}

@MainActor
final class ParkingEdges {
    private var frames: [WindowID: CGRect] = [:]
    private var panels: [ParkingEdge: NSPanel] = [:]

    func update(_ parked: Set<WindowID>, bounds: [WindowID: CGRect], on monitors: [Monitor]) {
        if bounds.isEmpty && frames.keys.allSatisfy(parked.contains) { return }
        frames = frames.filter { parked.contains($0.key) }
        frames.merge(bounds) { _, new in new }
        let edges = ParkingEdge.edges(for: frames.values, on: monitors)
        for (edge, panel) in panels where !edges.contains(edge) {
            panel.orderOut(nil)
            panels[edge] = nil
        }
        for edge in edges where panels[edge] == nil {
            guard let panel = edge.makePanel() else { continue }
            panels[edge] = panel
            panel.orderFrontRegardless()
        }
    }
}

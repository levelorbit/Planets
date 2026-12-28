import AppKit
import PlanetsCore

struct ParkingEdge: Hashable {
    private static let sampleWidth: CGFloat = 128
    private static let estimatedTitleBarHeight: CGFloat = 64
    private static let borderWidth: CGFloat = 1
    private static let resizeMargin: CGFloat = 4

    let frame: CGRect
    let hitFrame: CGRect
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
                let exposed = CGRect(x: right ? screen.maxX - 1 : screen.minX, y: y, width: 1, height: screen.maxY - y)
                let frame = exposed.insetBy(dx: -borderWidth, dy: 0).intersection(screen)
                let hitFrame = exposed.insetBy(dx: -resizeMargin, dy: -resizeMargin).intersection(screen)
                edges.insert(ParkingEdge(frame: frame, hitFrame: hitFrame, right: right))
            }
        }
        return edges
    }

    @MainActor func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: Displays.toAppKit(hitFrame), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isMovable = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.stationary, .ignoresCycle]
        guard let backdrop = makeBackdrop() else { return panel }
        panel.contentView?.wantsLayer = true
        let strip = CALayer()
        strip.frame = CGRect(x: frame.minX - hitFrame.minX, y: 0, width: frame.width, height: frame.height)
        strip.masksToBounds = true
        strip.addSublayer(backdrop)
        panel.contentView?.layer?.addSublayer(strip)
        return panel
    }

    @MainActor private func makeBackdrop() -> CALayer? {
        guard let type = NSClassFromString("CABackdropLayer") as? CALayer.Type else { return nil }
        let backdrop = type.init()
        guard backdrop.responds(to: NSSelectorFromString("setZoom:")) else { return nil }
        let width = Self.sampleWidth
        backdrop.frame = CGRect(x: right ? frame.width - width : 0, y: 0, width: width, height: frame.height)
        backdrop.setValue(-frame.width / width, forKey: "zoom")
        let makeFilter = NSSelectorFromString("filterWithType:")
        if backdrop.responds(to: NSSelectorFromString("setWindowServerAware:")),
           let factory = NSClassFromString("CAFilter") as? NSObject.Type, factory.responds(to: makeFilter),
           let blur = factory.perform(makeFilter, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject {
            backdrop.setValue(true, forKey: "windowServerAware")
            blur.setValue(0.125, forKey: "inputRadius")
            backdrop.filters = [blur]
        }
        return backdrop
    }
}

@MainActor
final class ParkingEdges {
    private(set) var parked: Set<WindowID> = []
    private var panels: [ParkingEdge: NSPanel] = [:]

    func isPanel(_ id: WindowID) -> Bool {
        panels.values.contains { $0.windowNumber == Int(id) }
    }

    func update(_ parked: Set<WindowID>, windows: [WindowVisibility.Layer], on monitors: [Monitor]) {
        self.parked = parked
        let edges = ParkingEdge.edges(for: windows.map(\.frame), on: monitors)
        for (edge, panel) in panels where !edges.contains(edge) {
            panel.orderOut(nil)
            panels[edge] = nil
        }
        for edge in edges {
            guard let top = windows.first(where: { !$0.frame.intersection(edge.frame).isEmpty }) else { continue }
            let panel = panels[edge] ?? edge.makePanel()
            panels[edge] = panel
            panel.level = NSWindow.Level(rawValue: top.level)
            panel.order(.above, relativeTo: Int(top.id))
        }
    }
}

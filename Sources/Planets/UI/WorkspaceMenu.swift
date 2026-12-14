import AppKit
import PlanetsCore

@MainActor
enum WorkspaceMenu {
    struct Row {
        let name: String
        let isCurrent: Bool
        let hasAway: Bool
        let windows: [WindowFinder.Entry]
        let tiles: [WindowID: CGRect]

        init(name: String, world: World, windows: [WindowFinder.Entry], fullScreen: WindowID? = nil, hasAway: Bool = false) {
            self.name = name
            isCurrent = world.focusedWorkspaceName == name
            self.hasAway = hasAway
            let space = world.workspaces[name]
            let order = [fullScreen, space?.focused].compactMap { $0 } + (space?.recent ?? [])
            let ranks = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
            self.windows = windows.sorted {
                let a = $0.id ?? .max, b = $1.id ?? .max
                return (ranks[a] ?? .max, a) < (ranks[b] ?? .max, b)
            }
            guard windows.count > 1, let space,
                  let screen = world.monitor(world.monitorShowing(name) ?? space.lastMonitor) ?? world.monitor(world.focusedMonitor) else {
                tiles = [:]
                return
            }
            let area = screen.visibleFrame
            guard !area.isEmpty else { tiles = [:]; return }
            tiles = space.placements(in: area, settings: world.settings, minimums: world.minSizes).compactMapValues { placement in
                guard case .frame(let frame) = placement else { return nil }
                func scaled(_ x: CGFloat, _ length: CGFloat) -> CGFloat { (x / length * 2).rounded() / 2 }
                let x = scaled((frame.minX - area.minX) * 24, area.width)
                let y = scaled((area.maxY - frame.maxY) * 16, area.height)
                let right = scaled((frame.maxX - area.minX) * 24, area.width)
                let top = scaled((area.maxY - frame.minY) * 16, area.height)
                return CGRect(x: x, y: y, width: max(1, right - x - 1), height: max(1, top - y - 1))
            }
        }

        var title: String { windows.first?.displayTitle ?? (hasAway ? "All put away" : "Empty") }

        var accessibilityLabel: String {
            let count = windows.count == 1 ? "1 window" : "\(windows.count) windows"
            return "Workspace \(name), \(title), \(count)\(isCurrent ? ", current" : "")"
        }

        func action(hit: Hit, destination: String?, dragged: Bool, order: [String] = []) -> Action? {
            guard let destination else { return nil }
            if dragged {
                guard destination != name else { return nil }
                switch hit {
                case .grip, .mark, .title:
                    return WorkspaceReorder(from: name, to: destination, in: order).map(Action.reorder)
                case .window(let i): return .move(windows[i], to: destination)
                default: return nil
                }
            }
            guard destination == name else { return nil }
            switch hit {
            case .window(let i): return .open(windows[i])
            case .title, .mark, .background: return .switchTo(name)
            case .grip, .toggle, .undo: return nil
            }
        }
    }

    enum Hit: Equatable {
        case grip, mark, title, background, toggle, undo, window(Int)
    }

    enum Action: Equatable {
        case reorder(WorkspaceReorder)
        case switchTo(String)
        case open(WindowFinder.Entry)
        case move(WindowFinder.Entry, to: String)
    }

    @MainActor struct Layout {
        let grip: CGRect
        let mark: CGRect
        let rail: CGRect
        let trailing: CGRect
        let pitch: CGFloat
        let count: Int
        let offset: CGFloat
        let expanded: Bool
        let undoButton: CGRect

        init(row: Row, bounds: CGRect, expanded: Bool, scroll: CGFloat, undo: Bool, slot: String? = nil) {
            self.expanded = expanded
            count = row.windows.count
            let markWidth = min(76, WorkspaceMark.size(slot ?? row.name).width)
            grip = CGRect(x: 5, y: 0, width: 18, height: bounds.height)
            mark = CGRect(x: 25, y: bounds.midY - 8, width: markWidth, height: 16)
            let width: CGFloat = count < 2 ? 0 : expanded ? 24 : count > 99 ? 68 : 56
            trailing = CGRect(x: bounds.maxX - 16 - width, y: bounds.midY - 13, width: width, height: 26)
            let undoWidth: CGFloat = undo ? 48 : 0
            let gap: CGFloat = undo && width > 0 ? 6 : 0
            undoButton = CGRect(x: trailing.minX - undoWidth - gap, y: trailing.minY, width: undoWidth, height: 26)
            let start = mark.maxX + 7
            rail = CGRect(x: start, y: 0, width: max(0, undoButton.minX - start - 4), height: bounds.height)
            pitch = expanded ? min(26, max(22, floor(rail.width / CGFloat(max(1, count))))) : 26
            offset = expanded ? min(max(0, scroll), max(0, pitch * CGFloat(count) - rail.width)) : 0
        }

        var visible: Range<Int> {
            let first = Int(offset / pitch)
            let end = expanded ? Int(ceil((offset + rail.width) / pitch)) : 1
            return first..<min(count, end)
        }

        func icon(_ i: Int) -> CGRect {
            let side = expanded ? min(pitch, 24) : 26
            return CGRect(x: rail.minX + CGFloat(i) * pitch - offset + (pitch - side) / 2,
                          y: rail.midY - side / 2, width: side, height: side)
        }

        func hit(_ point: CGPoint) -> Hit {
            if !trailing.isEmpty && trailing.insetBy(dx: -3, dy: -5).contains(point) { return .toggle }
            if !undoButton.isEmpty && undoButton.insetBy(dx: -3, dy: -5).contains(point) { return .undo }
            if grip.contains(point) { return .grip }
            if mark.insetBy(dx: -6, dy: -8).contains(point) { return .mark }
            guard rail.contains(point) else { return .background }
            let i = Int((point.x - rail.minX + offset) / pitch)
            return visible.contains(i) ? .window(i) : expanded ? .background : .title
        }
    }

    static func items(_ rows: [Row], refresh: @escaping () -> [Row], perform: @escaping (Action) -> Void) -> [NSMenuItem] {
        rows.map { row in
            let dock = WorkspaceDock(row: row, canReorder: rows.count > 1, refresh: refresh, perform: perform)
            let item = MenuTarget.item(row.name) { [weak dock] in
                guard let dock else { return }
                perform(dock.selection)
            }
            item.view = dock
            return item
        }
    }

    static func docks(in menu: NSMenu?) -> [WorkspaceDock] {
        menu?.items.compactMap { $0.view as? WorkspaceDock } ?? []
    }

    static func handle(_ event: NSEvent, in menu: NSMenu) -> Bool {
        let rows = docks(in: menu)
        if rows.contains(where: { $0.isDragging }) { return false }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers == "z", let undo = rows.first(where: { $0.canUndo }) {
            undo.undo()
            return true
        }
        if modifiers == .command, let dock = menu.highlightedItem?.view as? WorkspaceDock,
           event.specialKey == .upArrow || event.specialKey == .downArrow {
            dock.moveBy(event.specialKey == .upArrow ? -1 : 1)
            return true
        }
        guard modifiers.isEmpty else { return false }
        if let source = rows.first(where: { $0.choosingDestination }) {
            if event.keyCode == 53 { source.finishChoosing(nil); return true }
            if let name = event.characters, rows.contains(where: { $0.row.name == name }) {
                source.finishChoosing(name)
                return true
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                source.finishChoosing((menu.highlightedItem?.view as? WorkspaceDock)?.row.name)
                return true
            }
        }
        if event.keyCode == 53, let open = rows.first(where: { $0.expanded }) {
            open.collapse()
            return true
        }
        if let digit = event.characters, digit.count == 1, digit.first?.isNumber == true,
           let dock = rows.first(where: { $0.row.name == digit }) {
            dock.submit(.switchTo(digit))
            return true
        }
        guard let dock = menu.highlightedItem?.view as? WorkspaceDock else { return false }
        if event.keyCode == 36 || event.keyCode == 76 { dock.submit(dock.selection); return true }
        switch event.specialKey {
        case .leftArrow: dock.step(-1)
        case .rightArrow: dock.step(1)
        case .upArrow, .downArrow: if dock.expanded { dock.collapse() }; return false
        default: return false
        }
        return true
    }
}

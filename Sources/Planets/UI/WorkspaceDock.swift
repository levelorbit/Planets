import AppKit
import PlanetsCore

@MainActor
final class WorkspaceDock: NSView {
    typealias Hit = WorkspaceMenu.Hit
    typealias Row = WorkspaceMenu.Row
    typealias Action = WorkspaceMenu.Action

    private struct Drag {
        let source: String
        let entry: WindowFinder.Entry
        let point: CGPoint
    }

    private let canReorder: Bool
    private(set) var choosingDestination = false { didSet { needsDisplay = true } }
    private var motion: WorkspaceReorderDrag? { didSet { needsDisplay = true } }
    private var slotIndex = 0
    private let refresh: () -> [Row]
    private let perform: (Action) -> Void
    private(set) var row: Row
    private(set) var expanded = false
    private var scroll: CGFloat = 0
    private var hover: Hit? {
        didSet {
            guard hover != oldValue else { return }
            switch hover {
            case .grip: toolTip = "Drag to reorder, or click and choose a destination"
            case .mark: toolTip = canReorder ? "Drag to reorder workspaces" : nil
            case .window(let i): toolTip = row.windows[i].description
            case .toggle: toolTip = expanded ? "Collapse windows" : "Show all \(row.windows.count) windows"
            case .undo: toolTip = "Undo move (⌘Z)"
            case .title: toolTip = row.windows.first?.description
            default: toolTip = nil
            }
            needsDisplay = true
        }
    }
    private var keyboardIndex: Int?
    var highlighted = false {
        didSet {
            guard highlighted != oldValue else { return }
            if !highlighted { keyboardIndex = nil }
            needsDisplay = true
        }
    }
    private var drag: Drag?
    private var undoMove: Action? { didSet { needsDisplay = true } }
    private var undoTimer: Timer?
    private var animation: Timer?
    private var progress: CGFloat = 1
    private var landing: CGPoint?
    private var icons: [pid_t: NSImage] = [:]

    var isDragging: Bool { drag != nil || motion?.held == true }
    var canUndo: Bool { undoMove != nil }
    var selection: Action { keyboardIndex.map { .open(row.windows[$0]) } ?? .switchTo(row.name) }
    var geometry: WorkspaceMenu.Layout {
        .init(row: row, bounds: bounds, expanded: expanded, scroll: scroll, undo: canUndo)
    }
    private var docks: [WorkspaceDock] { WorkspaceMenu.docks(in: enclosingMenuItem?.menu) }

    init(row: Row, canReorder: Bool, refresh: @escaping () -> [Row], perform: @escaping (Action) -> Void) {
        self.row = row
        self.canReorder = canReorder
        self.refresh = refresh
        self.perform = perform
        super.init(frame: CGRect(x: 0, y: 0, width: 290, height: 36))
        autoresizingMask = [.width]
        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self))
        update(row)
    }

    required init?(coder: NSCoder) { nil }

    private func update(_ row: Row) {
        collapse()
        self.row = row
        setAccessibilityLabel(row.accessibilityLabel)
        var actions = row.windows.map { entry in
            NSAccessibilityCustomAction(name: "Open \(entry.label)") { [weak self] in
                self?.submit(.open(entry))
                return true
            }
        }
        if canReorder {
            for delta in [-1, 1] {
                let title = delta < 0 ? "Move workspace up" : "Move workspace down"
                actions.append(NSAccessibilityCustomAction(name: title) { [weak self] in
                    self?.moveBy(delta) ?? false
                })
            }
        }
        setAccessibilityCustomActions(actions)
    }

    override func accessibilityPerformPress() -> Bool {
        submit(selection)
        return true
    }

    @discardableResult
    func moveBy(_ delta: Int) -> Bool {
        let order = docks.map(\.row.name)
        guard let i = order.firstIndex(of: row.name), order.indices.contains(i + delta),
              let change = WorkspaceReorder(from: row.name, to: order[i + delta], in: order) else { return false }
        submit(.reorder(change))
        return true
    }

    func chooseDestination() {
        guard canReorder else { return }
        for dock in docks {
            dock.clearUndo()
            dock.collapse()
        }
        choosingDestination = true
    }

    func finishChoosing(_ destination: String?) {
        choosingDestination = false
        guard let destination,
              let change = WorkspaceReorder(from: row.name, to: destination, in: docks.map(\.row.name)) else { return }
        submit(.reorder(change))
    }

    func collapse() {
        choosingDestination = false
        hover = nil
        keyboardIndex = nil
        expanded = false
        window?.invalidateCursorRects(for: self)
        scroll = 0
        stopAnimation()
        needsDisplay = true
    }

    func toggle() {
        if expanded { collapse(); return }
        guard row.windows.count > 1 else { return }
        for dock in docks where dock.expanded { dock.collapse() }
        clearUndo()
        hover = nil
        expanded = true
        window?.invalidateCursorRects(for: self)
        animate()
    }

    func step(_ delta: Int) {
        guard !row.windows.isEmpty else { return }
        let next = (keyboardIndex ?? -1) + delta
        if next < 0 { collapse(); return }
        if !expanded { toggle() }
        let i = next % row.windows.count
        keyboardIndex = i
        let layout = geometry
        let box = layout.icon(i)
        scroll = layout.offset + min(0, box.minX - layout.rail.minX) + max(0, box.maxX - layout.rail.maxX)
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        guard expanded else { return super.scrollWheel(with: event) }
        let x = event.scrollingDeltaX, y = event.scrollingDeltaY
        scroll -= (abs(x) > abs(y) ? x : y) * (event.hasPreciseScrollingDeltas ? 1 : geometry.pitch)
        scroll = geometry.offset
        hover = geometry.hit(convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        hover = geometry.hit(convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hover = nil }

    private func clearUndo() {
        undoTimer?.invalidate()
        undoTimer = nil
        undoMove = nil
        if hover == .undo { hover = nil }
    }

    func undo() {
        guard let undoMove else { return }
        submit(undoMove, reversing: true)
    }

    func submit(_ action: Action, reversing: Bool = false) {
        if motion?.held == false { for dock in docks { dock.motion = nil } }
        let destination: String
        switch action {
        case .reorder(let change): destination = change.destination
        case .move(_, let name): destination = name
        case .switchTo, .open:
            enclosingMenuItem?.menu?.cancelTrackingWithoutAnimation()
            perform(action)
            return
        }
        let docks = self.docks
        perform(action)
        let rows = refresh()
        for dock in docks {
            dock.clearUndo()
            guard let row = rows.first(where: { $0.name == dock.row.name }) else { continue }
            dock.update(row)
            guard row.name == destination, !reversing else { continue }
            switch action {
            case .reorder(let change):
                dock.undoMove = .reorder(change.reversed)
            case .move(let entry, _):
                guard let moved = row.windows.first(where: { $0.id == entry.id && $0.pid == entry.pid }) else { continue }
                if let point = dock.drag?.point, row.windows.first == moved { dock.animate(from: point) }
                dock.undoMove = .move(moved, to: entry.workspace)
            case .switchTo, .open: continue
            }
            let timer = Timer(timeInterval: 5, repeats: false) { [weak dock] _ in
                MainActor.assumeIsolated { dock?.clearUndo() }
            }
            dock.undoTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func beginReorder(_ docks: [WorkspaceDock], source: Int) -> WorkspaceReorderDrag {
        let motion = WorkspaceReorderDrag(rows: docks.map(\.row), source: source,
                                          reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        for (i, dock) in docks.enumerated() {
            dock.collapse()
            dock.clearUndo()
            dock.slotIndex = i
            dock.motion = motion
        }
        return motion
    }

    private func animateReorder(_ motion: WorkspaceReorderDrag) {
        guard !motion.reduceMotion else { return }
        var last = CACurrentMediaTime()
        let fps = window?.screen?.maximumFramesPerSecond ?? 60
        let timer = Timer(timeInterval: 1 / Double(max(60, fps)), repeats: true) { [weak self, weak motion] timer in
            let finished = MainActor.assumeIsolated {
                guard let self, let motion, self.motion === motion, self.window?.isVisible == true else { return true }
                let now = CACurrentMediaTime()
                let moving = motion.advance(by: now - last)
                last = now
                let finished = !moving && !motion.held
                if moving || finished {
                    for dock in self.docks where dock.motion === motion {
                        if finished { dock.motion = nil }
                        dock.needsDisplay = true
                        dock.displayIfNeeded()
                    }
                }
                return finished
            }
            if finished { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard canReorder else { return }
        let layout = geometry
        addCursorRect(layout.grip.union(layout.mark), cursor: .openHand)
        if !expanded {
            let title = layout.rail.divided(atDistance: row.windows.isEmpty ? 0 : layout.pitch, from: .minXEdge).remainder
            addCursorRect(title, cursor: .openHand)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let docks = self.docks.filter { $0.window === window }
        if motion != nil { for dock in docks { dock.motion = nil } }
        let start = event.locationInWindow
        let hit = geometry.hit(convert(start, from: nil))
        let choosing = docks.first(where: { $0.choosingDestination })
        let reorder = canReorder && (hit == .grip || hit == .title || hit == .mark)
        var tracking: WorkspaceReorderDrag?
        var dragged = false
        var lastTarget: WorkspaceDock?
        defer {
            if let tracking {
                NSCursor.pop()
                if tracking.held { tracking.release(cancelled: true) }
            }
            for dock in docks {
                if tracking?.reduceMotion == true { dock.motion = nil }
                dock.drag = nil
                dock.hover = nil
                dock.needsDisplay = true
            }
        }
        while self.window === window && window.isVisible {
            guard let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged, .keyDown],
                                              until: Date(timeIntervalSinceNow: 0.15), inMode: .eventTracking, dequeue: true) else {
                if NSEvent.pressedMouseButtons & 1 == 0 { return }
                continue
            }
            if next.type == .keyDown {
                if next.keyCode == 53 { return }
                continue
            }
            let point = next.locationInWindow
            if !dragged && hypot(point.x - start.x, point.y - start.y) >= 4 {
                dragged = true
                if reorder, let index = docks.firstIndex(of: self) {
                    NSCursor.closedHand.push()
                    let motion = beginReorder(docks, source: index)
                    tracking = motion
                    animateReorder(motion)
                }
            }
            let target = docks.first { $0.visibleRect.contains($0.convert(point, from: nil)) }
            if let tracking {
                let previous = tracking.destination
                let oldPosition = tracking.positions[tracking.source]
                tracking.move(by: (start.y - point.y) / bounds.height)
                if next.type == .leftMouseUp {
                    if target != nil, let change = tracking.change { submit(.reorder(change)) }
                    tracking.release(cancelled: target == nil)
                    return
                }
                if previous != tracking.destination && target != nil {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
                let newPosition = tracking.positions[tracking.source]
                let low = min(oldPosition, newPosition) - 1.2
                let high = max(oldPosition, newPosition) + 1.2
                for dock in docks where (low...high).contains(CGFloat(dock.slotIndex)) {
                    dock.needsDisplay = true
                    dock.displayIfNeeded()
                }
                continue
            }
            if next.type == .leftMouseUp {
                if !dragged && target === self {
                    if let choosing { choosing.finishChoosing(row.name); return }
                    if hit == .grip { chooseDestination(); return }
                    if hit == .toggle { toggle(); return }
                    if hit == .undo { undo(); return }
                }
                if let action = row.action(hit: hit, destination: target?.row.name, dragged: dragged, order: docks.map(\.row.name)) { submit(action) }
                return
            }
            guard dragged, case .window(let i) = hit else { continue }
            let entry = row.windows[i]
            if let target, target !== self, target !== lastTarget {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            lastTarget = target
            for dock in docks {
                let location = dock.convert(point, from: nil)
                let area = dock.bounds.insetBy(dx: -20, dy: -20)
                if dock.drag == nil || area.contains(location) || dock.drag.map({ area.contains($0.point) }) == true {
                    dock.drag = Drag(source: row.name, entry: entry, point: location)
                    dock.needsDisplay = true
                    dock.displayIfNeeded()
                }
            }
        }
    }

    private func stopAnimation() {
        animation?.invalidate()
        animation = nil
        progress = 1
        landing = nil
    }

    private func animate(from origin: CGPoint? = nil) {
        stopAnimation()
        needsDisplay = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        landing = origin
        let start = CACurrentMediaTime()
        progress = 0
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            let finished = MainActor.assumeIsolated {
                guard let self else { return true }
                let t = min(1, (CACurrentMediaTime() - start) / 0.135)
                self.progress = 1 - pow(1 - t, 3)
                if t >= 1 || self.window == nil { self.stopAnimation() }
                self.needsDisplay = true
                return self.animation == nil
            }
            if finished { timer.invalidate() }
        }
        animation = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        guard let motion else {
            drawRow(row, slot: row.name, context: context)
            return
        }
        func paint(_ index: Int) {
            let offset = (CGFloat(slotIndex) - motion.positions[index]) * bounds.height
            guard abs(offset) < bounds.height + 6 else { return }
            context.saveGState()
            context.translateBy(x: 0, y: offset)
            drawRow(motion.rows[index], slot: motion.rows[motion.slot(for: index)].name, context: context,
                    lift: index == motion.source ? motion.lift : 0)
            context.restoreGState()
        }
        let neighbors = max(0, slotIndex - 2)...min(motion.rows.count - 1, slotIndex + 2)
        for index in neighbors where index != motion.source { paint(index) }
        paint(motion.source)
    }

    private func drawRow(_ row: Row, slot: String, context: CGContext, lift: CGFloat = 0) {
        let layout = WorkspaceMenu.Layout(row: row, bounds: bounds, expanded: expanded, scroll: scroll,
                                          undo: canUndo && drag == nil && motion == nil, slot: slot)
        let target = drag.map { $0.source != slot && bounds.contains($0.point) } ?? false
        let ink: NSColor = target ? .white : .labelColor
        let muted = target || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? ink : ink.withAlphaComponent(0.79)
        if lift > 0 {
            context.saveGState()
            context.setAlpha(lift)
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.28).cgColor)
            let frame = bounds.insetBy(dx: 5, dy: 1)
            fill(frame, radius: 8, color: .windowBackgroundColor)
            context.setShadow(offset: .zero, blur: 0, color: nil)
            fill(frame, radius: 8, color: NSColor.controlAccentColor.withAlphaComponent(0.1))
            context.restoreGState()
        } else if motion == nil && (target || (drag == nil && (highlighted || hover != nil || expanded || choosingDestination))) {
            fill(bounds.insetBy(dx: 5, dy: 0), radius: 8,
                 color: target ? .controlAccentColor : ink.withAlphaComponent(0.08))
        }
        if canReorder {
            let active = hover == .grip || choosingDestination || target
            (lift > 0 ? NSColor.controlAccentColor : active ? ink : NSColor.secondaryLabelColor).setFill()
            for x in [-2, 2] {
                for y in [-4, 0, 4] {
                    let point = CGPoint(x: layout.grip.midX + CGFloat(x), y: layout.grip.midY + CGFloat(y))
                    context.fillEllipse(in: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2))
                }
            }
        }
        let color = row.isCurrent ? ink : muted
        if WorkspaceMark.size(slot).width > layout.mark.width {
            if row.isCurrent { fill(layout.mark, radius: layout.mark.height / 2, color: color) }
            text(slot, in: layout.mark.insetBy(dx: 5, dy: 0), color: row.isCurrent ? .windowBackgroundColor : color, center: true)
        } else {
            WorkspaceMark.draw(slot, in: layout.mark, current: row.isCurrent, context: context, color: color,
                               onFill: target ? .controlAccentColor : .windowBackgroundColor)
        }
        if choosingDestination {
            let label = CGRect(x: layout.rail.minX, y: 0, width: bounds.width - layout.rail.minX - 75, height: bounds.height)
            text("Choose a destination", in: label, color: ink)
            text("Cancel", in: CGRect(x: bounds.maxX - 70, y: 0, width: 56, height: bounds.height), color: .linkColor, size: 12, center: true)
            return
        }
        if !layout.undoButton.isEmpty {
            fill(layout.undoButton, radius: 7, color: ink.withAlphaComponent(hover == .undo ? 0.18 : 0.09))
            text("Undo", in: layout.undoButton, color: ink, size: 12, center: true)
        }
        if !layout.trailing.isEmpty { drawControl(layout, row: row, color: muted, ink: ink) }
        if !expanded {
            let label = layout.rail.divided(atDistance: row.windows.isEmpty ? 6 : 32, from: .minXEdge).remainder
            text(row.title, in: label, color: row.windows.isEmpty ? muted : ink)
        }
        context.saveGState()
        if expanded { context.clip(to: layout.rail) }
        for i in layout.visible {
            let entry = row.windows[i]
            var box = layout.icon(i)
            if let landing, i == 0 {
                box = box.offsetBy(dx: (landing.x - box.midX) * (1 - progress), dy: (landing.y - box.midY) * (1 - progress))
            } else if expanded {
                box.origin.x -= CGFloat(i) * 8 * (1 - progress)
            }
            if keyboardIndex == i {
                fill(box, radius: 6, color: .controlAccentColor)
            } else if hover == .window(i), motion == nil, drag == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                box = box.insetBy(dx: -1, dy: -1).offsetBy(dx: 0, dy: 1)
            }
            let opacity = drag?.entry == entry ? 0.22 : expanded && i > 0 ? progress : 1
            icon(entry).draw(in: box, from: .zero, operation: .sourceOver, fraction: opacity)
        }
        context.restoreGState()
        if let drag {
            let box = CGRect(x: drag.point.x - 16, y: drag.point.y - 16, width: 32, height: 32)
            if bounds.intersects(box) { icon(drag.entry).draw(in: box) }
        }
    }

    private func icon(_ entry: WindowFinder.Entry) -> NSImage {
        if let cached = icons[entry.pid] { return cached }
        let image = AppIcons.icon(for: entry.pid)
        icons[entry.pid] = image
        return image
    }

    private func drawControl(_ layout: WorkspaceMenu.Layout, row: Row, color: NSColor, ink: NSColor) {
        let box = layout.trailing
        if expanded || (hover == .toggle && motion == nil && drag == nil) {
            fill(box, radius: 7, color: ink.withAlphaComponent(0.09))
            text(expanded ? "×" : "Show \(row.windows.count)", in: box, color: ink, size: expanded ? 17 : 11, center: true)
            return
        }
        let count = CGRect(x: box.minX, y: box.minY, width: box.width - 31, height: box.height)
        text(String(row.windows.count), in: count, color: color, size: 12, center: true)
        let x = box.maxX - 28, y = box.midY - 8
        if row.tiles.isEmpty {
            let image = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: nil)
            image?.draw(in: CGRect(x: x + 2, y: y, width: 20, height: 16))
        }
        for (id, tile) in row.tiles {
            let fillColor = id == row.windows.first?.id ? color : color.withAlphaComponent(0.5)
            fill(tile.offsetBy(dx: x, dy: y), radius: 1.25, color: fillColor)
        }
    }

    private func fill(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private func text(_ label: String, in rect: CGRect, color: NSColor, size: CGFloat = 13, center: Bool = false) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = center ? .center : .left
        let font = NSFont.systemFont(ofSize: size, weight: center ? .medium : .regular)
        let height = ceil(font.ascender - font.descender)
        let box = CGRect(x: rect.minX, y: floor(rect.midY - height / 2), width: rect.width, height: height + 1)
        (label as NSString).draw(in: box, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
}

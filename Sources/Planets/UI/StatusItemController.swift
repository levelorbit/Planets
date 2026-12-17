import AppKit
import os
import PlanetsCore

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    struct Model: Hashable {
        struct Chip: Hashable {
            var name: String
            var active: Bool
            var away = false
        }
        var chips: [Chip] = []
        var away: [String] = []
        var tilingEnabled = true
        var needsPermission = false
    }

    var menuProvider: ((NSMenu) -> Void)?
    private(set) var updateNotice: UpdateNotice?

    private var item: NSStatusItem?
    private var model = Model()
    private var rendered: Model?
    private var images: [Model: NSImage] = [:]

    private static let height: CGFloat = 22
    private static let accessibilityLabel = "Planets workspaces"

    func install() {
        updateNotice = UpdateNotice.pending(current: Version(Bundle.main.shortVersion), in: IPC.supportDirectory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "PlanetsWorkspaces"
        item.behavior = []
        if let button = item.button {
            button.setAccessibilityLabel(Self.accessibilityLabel)
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        self.item = item
        render()
    }

    func update(_ model: Model) {
        guard model != self.model else { return }
        let sameNames = self.model.chips.map(\.name) == model.chips.map(\.name)
        self.model = model
        if !menuIsOpen { render() }
        else if sameNames { item?.button?.image = image(model, highlighted: true) }
    }

    private func render() {
        guard let button = item?.button, rendered != model else { return }
        var key = model
        key.away = []
        if images[key] == nil {
            if images.count >= 20 { images.removeAll(keepingCapacity: true) }
            images[key] = image(key)
        }
        if button.image !== images[key] { button.image = images[key] }
        rendered = model
        let status = model.needsPermission ? "Planets needs Accessibility access" : model.tilingEnabled ? nil : "Tiling paused"
        button.title = updateNotice == nil ? "" : "✓"
        button.imagePosition = updateNotice == nil ? .imageOnly : .imageLeading
        let messages = [status, updateNotice?.title].compactMap(\.self)
        button.toolTip = messages.isEmpty ? nil : messages.joined(separator: "\n")
        let current = model.chips.first(where: \.active).map { "Workspace \($0.name)" }
        let shown = model.away.prefix(3) + (model.away.count > 3 ? ["\(model.away.count - 3) more"] : [])
        button.setAccessibilityValue((messages + [current].compactMap(\.self) + shown).joined(separator: ", "))
    }

    func image(_ model: Model, highlighted: Bool = false) -> NSImage {
        let layout = Self.layout(model)
        let image = NSImage(size: layout.size, flipped: false) { _ in
            Self.draw(model, size: layout.size, rects: layout.rects, highlighted: highlighted)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func layout(_ model: Model) -> (size: NSSize, rects: [CGRect]) {
        guard model.tilingEnabled, !model.needsPermission, !model.chips.isEmpty else {
            return (NSSize(width: 18, height: height), [])
        }
        let y = ((height - WorkspaceMark.height) / 2).rounded(.up)
        var x: CGFloat = 3
        var rects: [CGRect] = []
        for chip in model.chips {
            let width = WorkspaceMark.size(chip.name).width
            rects.append(CGRect(x: x, y: y, width: width, height: WorkspaceMark.height))
            x += width + 3
        }
        return (NSSize(width: x, height: height), rects)
    }

    private static func draw(_ model: Model, size: CGSize, rects: [CGRect], highlighted: Bool) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if rects.isEmpty {
            let rect = CGRect(x: 1, y: (height - WorkspaceMark.height) / 2,
                              width: WorkspaceMark.height, height: WorkspaceMark.height)
            let mark = model.needsPermission ? "!" : model.tilingEnabled ? "" : "Ⅱ"
            WorkspaceMark.draw(mark, in: rect, current: true, context: context)
            return
        }
        if !highlighted {
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
            let capsule = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
            NSColor.black.withAlphaComponent(0.35).setStroke()
            capsule.lineWidth = 0.5
            capsule.stroke()
        }
        for (chip, rect) in zip(model.chips, rects) {
            WorkspaceMark.draw(chip.name, in: rect, current: chip.active, context: context)
            if chip.away {
                let dash = CGRect(x: rect.midX - 2.5, y: 0, width: 5, height: 1.5)
                context.setFillColor(NSColor.black.cgColor)
                context.addPath(CGPath(roundedRect: dash, cornerWidth: dash.height / 2, cornerHeight: dash.height / 2, transform: nil))
                context.fillPath()
            }
        }
    }

    private let popover = NSPopover()
    nonisolated private static let popoverOpen = OSAllocatedUnfairLock(initialState: false)

    func dismissPopover() {
        if popover.isShown { popover.close() }
    }

    func showFinder(for manager: WindowManager) {
        let visibility = WindowVisibility.snapshot(screens: manager.world.monitors.map(\.visibleFrame))
        let entries = WindowFinder.entries(for: manager, visibility: visibility)
        let search = WindowSearch(entries: entries, current: manager.world.focusedWorkspaceName) { [weak manager] entry in
            if let manager { WindowFinder.open(entry, manager: manager) }
        }
        search.popover = popover
        showPopover(search)
        search.discover(config: manager.config, visibility: visibility)
    }

    func showPopover(_ content: NSViewController) {
        guard let button = item?.button else { return }
        popover.delegate = self
        popover.animates = false
        popover.behavior = .transient
        popover.contentViewController = content
        content.loadViewIfNeeded()
        popover.contentSize = content.preferredContentSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let shown = popover.isShown
        Self.popoverOpen.withLock { $0 = shown }
    }

    func popoverDidClose(_ notification: Notification) {
        Self.popoverOpen.withLock { $0 = false }
        popover.contentViewController = nil
    }

    private var menuKeys: Any?
    private var menuIsOpen = false
    private var menuClosedAt: ContinuousClock.Instant?
    nonisolated private static let openMenu = OSAllocatedUnfairLock<Unchecked<NSMenu>?>(initialState: nil)

    func toggleMenu(pressedAt: ContinuousClock.Instant = .now) {
        if popover.isShown {
            popover.close()
        } else if menuIsOpen {
            item?.menu?.cancelTrackingWithoutAnimation()
        } else if menuClosedAt.map({ pressedAt >= $0 }) ?? true,
                  let menu = item?.menu, let button = item?.button, let window = button.window {
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            let origin = Self.menuOrigin(button: anchor, visibleTop: window.screen?.visibleFrame.maxY)
            menu.popUp(positioning: nil, at: origin, in: nil)
        }
    }

    static func menuOrigin(button: CGRect, visibleTop: CGFloat?) -> CGPoint {
        let bottom = min(button.minY, visibleTop ?? button.minY)
        return CGPoint(x: button.minX, y: bottom - 10)
    }

    nonisolated static var isTrackingMenu: Bool {
        openMenu.withLock { $0 != nil } || popoverOpen.withLock { $0 }
    }

    nonisolated static func closeOpenMenu() -> Bool {
        guard let menu = openMenu.withLock({ $0 }) else { return false }
        let main = CFRunLoopGetMain()
        let mode = CFRunLoopCopyCurrentMode(main)?.rawValue ?? CFRunLoopMode.commonModes.rawValue
        CFRunLoopPerformBlock(main, mode) {
            MainActor.assumeIsolated { menu.value.cancelTrackingWithoutAnimation() }
        }
        CFRunLoopWakeUp(main)
        return true
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for dock in WorkspaceMenu.docks(in: menu) {
            dock.highlighted = dock.enclosingMenuItem === item && NSApp.currentEvent?.type == .keyDown
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        popover.close()
        menuIsOpen = true
        if let button = item?.button {
            button.highlight(true)
            button.image = image(model, highlighted: true)
            rendered = nil
        }
        menuKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak menu] event in
            guard let menu, WorkspaceMenu.handle(event, in: menu) else { return event }
            return nil
        }
        let entry = Unchecked(menu)
        Self.openMenu.withLock { $0 = entry }
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
        updateNotice?.acknowledge()
        updateNotice = nil
        item?.button?.highlight(false)
        if let menuKeys { NSEvent.removeMonitor(menuKeys) }
        menuKeys = nil
        menuClosedAt = .now
        Self.openMenu.withLock { $0 = nil }
        render()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menuProvider?(menu)
    }
}

@MainActor
enum WorkspaceMark {
    static let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .medium)
    static let height: CGFloat = 16
    private static let activeFont = NSFont.monospacedDigitSystemFont(ofSize: font.pointSize - 0.5, weight: .semibold)

    static func size(_ name: String) -> CGSize {
        let text = ceil((name as NSString).size(withAttributes: [.font: font]).width)
        return CGSize(width: text + 6 <= height ? height : ceil(text / 2) * 2 + height / 2, height: height)
    }

    static func draw(_ name: String, in rect: CGRect, current: Bool, context: CGContext, color: NSColor = .black, onFill: NSColor? = nil) {
        let font = current ? activeFont : Self.font
        context.saveGState()
        defer { context.restoreGState() }
        if current {
            context.setFillColor(color.cgColor)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
            context.fillPath()
            if onFill == nil { context.setBlendMode(.destinationOut) }
        }
        let textColor = current ? onFill ?? color : color
        if let path = numberPath(name, font: font, current: current) {
            context.translateBy(x: rect.midX, y: rect.midY)
            context.setFillColor(textColor.cgColor)
            context.addPath(path)
            context.fillPath()
        } else {
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
            let width = (name as NSString).size(withAttributes: attributes).width
            let origin = CGPoint(x: rect.midX - width / 2, y: rect.midY - font.capHeight / 2 + font.descender)
            (name as NSString).draw(at: origin, withAttributes: attributes)
        }
    }

    private static var paths: [String: CGPath] = [:]

    private static func numberPath(_ name: String, font: NSFont, current: Bool) -> CGPath? {
        guard !name.isEmpty, name.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let key = current ? "+" + name : name
        if let path = paths[key] { return path }
        let codes = Array(name.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: codes.count)
        guard CTFontGetGlyphsForCharacters(font, codes, &glyphs, codes.count) else { return nil }
        var advances = [CGSize](repeating: .zero, count: codes.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        let path = CGMutablePath()
        var x: CGFloat = 0
        for (glyph, advance) in zip(glyphs, advances) {
            guard let outline = CTFontCreatePathForGlyph(font, glyph, nil) else { return nil }
            path.addPath(outline, transform: CGAffineTransform(translationX: x, y: 0))
            x += advance.width
        }
        let bounds = path.boundingBoxOfPath
        var center = CGPoint(x: bounds.midX, y: bounds.midY)
        if current {
            let opticalOffset: CGPoint = switch name {
            case "1": CGPoint(x: -0.55, y: -0.18)
            case "2": CGPoint(x: 0, y: 0.15)
            case "3": CGPoint(x: -0.22, y: 0)
            case "4": CGPoint(x: -0.3, y: 0)
            case "6": CGPoint(x: 0, y: 0.15)
            case "7": CGPoint(x: -0.15, y: -0.46)
            case "9": CGPoint(x: 0, y: -0.15)
            default: .zero
            }
            center.x -= opticalOffset.x
            center.y -= opticalOffset.y
        } else if name == "1" {
            let lowerHalf = bounds.divided(atDistance: bounds.height / 2, from: .minYEdge).slice
            let stem = path.intersection(CGPath(rect: lowerHalf, transform: nil)).boundingBoxOfPath
            if !stem.isEmpty { center.x = stem.midX }
        }
        var transform = CGAffineTransform(translationX: -center.x, y: -center.y)
        let centered = path.copy(using: &transform)
        if paths.count > 128 { paths.removeAll(keepingCapacity: true) }
        paths[key] = centered
        return centered
    }
}

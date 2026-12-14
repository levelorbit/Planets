import AppKit
import PlanetsCore

@MainActor
enum WindowFinder {
    struct Entry: Sendable {
        var id: WindowID
        var pid: pid_t
        var app: String
        var title: String
        var state: String = ""

        var label: String { title.isEmpty || title == app ? app : "\(app) — \(title)" }
    }

    static func item(for manager: WindowManager) -> NSMenuItem {
        let item = NSMenuItem(title: "Find Window", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        item.submenu = menu
        var entries = manager.world.windows.values.map { window in
            let shelved = manager.world.workspaces[window.workspace]?.shelved.contains(window.id) == true
            let state = shelved ? "\(window.workspace) · On shelf" : window.workspace
            return Entry(id: window.id, pid: window.pid, app: window.appName, title: window.title, state: state)
        }
        for (id, window) in manager.fullScreenWindows {
            entries.append(Entry(id: id, pid: window.pid, app: window.appName, title: window.title, state: "\(window.workspace) · Full screen"))
        }
        for (id, window) in manager.awayWindows {
            let reason = window.reason == .minimized ? "Minimised" : "Hidden"
            entries.append(Entry(id: id, pid: window.pid, app: window.appName, title: window.title, state: "\(window.workspace) · \(reason)"))
        }
        append(entries, to: menu, manager: manager)
        let known = Set(entries.map(\.id))
        let config = manager.config
        let listed = Set(entries.map(\.pid))
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.isHidden && !listed.contains(app.processIdentifier) {
            guard let name = app.localizedName, config.manages(bundleID: app.bundleIdentifier, appName: name),
                  config.rule(bundleID: app.bundleIdentifier, appName: name, title: "")?.ignore != true else { continue }
            let hidden = MenuTarget.item(name) {
                app.unhide()
                app.activate()
            }
            hidden.badge = NSMenuItemBadge(string: "Hidden")
            menu.addItem(hidden)
        }
        let loading = NSMenuItem(title: "Looking for other windows…", action: nil, keyEquivalent: "")
        menu.addItem(loading)
        Task { [weak item, weak menu, weak manager] in
            let other = await Task.detached(priority: .userInitiated) { discover(excluding: known, config: config) }.value
            guard let menu, let manager else { return }
            menu.removeItem(loading)
            if !other.isEmpty {
                item?.badge = NSMenuItemBadge(string: "\(other.count) other")
                menu.addItem(.sectionHeader(title: "Other Windows"))
                append(other, to: menu, manager: manager)
            } else if menu.items.isEmpty {
                menu.addItem(.sectionHeader(title: "No windows found"))
            }
        }
        return item
    }

    private static func append(_ entries: [Entry], to menu: NSMenu, manager: WindowManager) {
        for entry in entries.sorted(by: { $0.label.localizedStandardCompare($1.label) == .orderedAscending }) {
            let item = MenuTarget.item(String(entry.label.prefix(64))) { [weak manager] in
                guard let manager else { return }
                if manager.awayWindows[entry.id] != nil { manager.restore(entry.id) }
                else if manager.world.windows[entry.id] != nil || manager.fullScreenWindows[entry.id] != nil { manager.activate(entry.id) }
                else { reveal(entry) }
            }
            item.image = NSRunningApplication(processIdentifier: entry.pid)?.icon?.copy() as? NSImage
            item.image?.size = NSSize(width: 16, height: 16)
            if !entry.state.isEmpty { item.badge = NSMenuItemBadge(string: entry.state) }
            item.setAccessibilityLabel(entry.label)
            menu.addItem(item)
        }
    }

    nonisolated static func discover(excluding known: Set<WindowID>, config: Config, onlyPID: pid_t? = nil) -> [Entry] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var candidates: [pid_t: Set<WindowID>] = [:]
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  layer >= 0, layer <= CGWindowLevelForKey(.modalPanelWindow),
                  let id = info[kCGWindowNumber as String] as? WindowID, !known.contains(id),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, onlyPID.map({ $0 == pid }) ?? (pid != getpid()),
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width >= 60, frame.height >= 60 else { continue }
            candidates[pid, default: []].insert(id)
        }
        var entries: [Entry] = []
        for (pid, ids) in candidates {
            guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited,
                  let name = app.localizedName, config.manages(bundleID: app.bundleIdentifier, appName: name) else { continue }
            let ax = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(ax, 0.15)
            for window in ax.elements(kAXWindowsAttribute) {
                guard let id = window.windowID, ids.contains(id) else { continue }
                AXUIElementSetMessagingTimeout(window, 0.15)
                let title = window.string(kAXTitleAttribute) ?? ""
                guard config.rule(bundleID: app.bundleIdentifier, appName: name, title: title)?.ignore != true,
                      isUserWindow(window, title: title) else { continue }
                let state = window.bool(kAXMinimizedAttribute) == true ? "Minimised" : app.isHidden ? "Hidden" : ""
                entries.append(Entry(id: id, pid: pid, app: name, title: title, state: state))
            }
        }
        return entries
    }

    nonisolated static func isUserWindow(_ window: AXUIElement, title: String) -> Bool {
        guard window.string(kAXRoleAttribute) == kAXWindowRole else { return false }
        switch window.string(kAXSubroleAttribute) {
        case kAXStandardWindowSubrole, kAXDialogSubrole, kAXSystemDialogSubrole:
            return !title.isEmpty || window.element(kAXCloseButtonAttribute) != nil
        case kAXFloatingWindowSubrole:
            return window.element(kAXCloseButtonAttribute) != nil && window.isSettable(kAXPositionAttribute)
        default:
            return false
        }
    }

    nonisolated static func reachable(_ frame: CGRect, on screens: [CGRect]) -> Bool {
        let top = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: min(frame.height, 32))
        return screens.contains { screen in
            let visible = screen.intersection(top)
            return visible.width >= min(frame.width, 50) && visible.height >= min(frame.height, 16)
        }
    }

    private static func reveal(_ entry: Entry) {
        guard let app = NSRunningApplication(processIdentifier: entry.pid) else { return }
        if app.isHidden { app.unhide() }
        app.activate()
        let screens = Displays.monitors().sorted { $0.isMain && !$1.isMain }.map(\.visibleFrame)
        DispatchQueue.global(qos: .userInitiated).async {
            let ax = AXUIElementCreateApplication(entry.pid)
            AXUIElementSetMessagingTimeout(ax, 0.3)
            guard let window = ax.elements(kAXWindowsAttribute).first(where: { $0.windowID == entry.id }) else { return }
            if window.bool(kAXMinimizedAttribute) == true { window.set(kAXMinimizedAttribute, false) }
            if let frame = window.frame, let screen = screens.first,
               !reachable(frame, on: screens), window.bool("AXFullScreen") != true {
                window.setPosition(CGPoint(x: max(screen.minX, screen.midX - frame.width / 2), y: max(screen.minY, screen.midY - frame.height / 2)))
            }
            window.set(kAXMainAttribute, true)
            window.perform(kAXRaiseAction)
        }
    }
}

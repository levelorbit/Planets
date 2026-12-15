import AppKit
import PlanetsCore

@MainActor
enum WindowFinder {
    enum State: String, Sendable {
        case normal = ""
        case minimized = "Minimised"
        case hidden = "Hidden"
        case covered = "Covered"
        case offscreen = "Off screen"
        case shelved = "On shelf"
        case scratchpad = "Scratchpad"
        case fullScreen = "Full screen"

        var outOfSight: Bool {
            switch self {
            case .normal, .fullScreen: false
            case .minimized, .hidden, .covered, .offscreen, .shelved, .scratchpad: true
            }
        }
    }

    struct Entry: Sendable, Equatable {
        var id: WindowID?
        var pid: pid_t
        var app: String
        var title: String
        var workspace: String = ""
        var state: State = .normal

        var label: String { title.isEmpty || title == app ? app : "\(app) — \(title)" }

        var description: String {
            [label, state.rawValue, workspace.isEmpty ? "" : "Workspace \(workspace)"].filter { !$0.isEmpty }.joined(separator: ", ")
        }

        var displayTitle: String {
            let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
            for separator in [" — ", " - ", " – "] {
                guard let range = text.range(of: separator + app, options: .backwards) else { continue }
                let suffix = text[range.upperBound...]
                guard suffix.isEmpty || suffix.hasPrefix(separator) || suffix.hasPrefix(" (") else { continue }
                return String(text[..<range.lowerBound]) + suffix
            }
            return text.isEmpty ? app : text
        }
    }

    nonisolated static func filter(_ entries: [Entry], query: String) -> [Entry] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return entries }
        var exact: [Entry] = []
        var matches: [Entry] = []
        let phrase = terms.joined(separator: " ")
        for entry in entries {
            let text = entry.description + (entry.state == .minimized ? " minimized" : "")
            guard terms.allSatisfy({ text.localizedStandardContains($0) }) else { continue }
            if entry.displayTitle.compare(phrase, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == .orderedSame {
                exact.append(entry)
            } else {
                matches.append(entry)
            }
        }
        return exact + matches
    }

    static func managedEntries(for manager: WindowManager) -> [Entry] {
        var entries = manager.world.windows.values.map { window in
            let shelved = manager.world.workspaces[window.workspace]?.shelved.contains(window.id) == true
            return Entry(id: window.id, pid: window.pid, app: window.appName, title: window.title,
                         workspace: window.workspace, state: shelved ? .shelved : .normal)
        }
        for (id, window) in manager.fullScreenWindows {
            entries.append(Entry(id: id, pid: window.pid, app: window.appName, title: window.title,
                                 workspace: window.workspace, state: .fullScreen))
        }
        return entries
    }

    static func entries(for manager: WindowManager, visibility: WindowVisibility) -> [Entry] {
        var entries = managedEntries(for: manager)
        for i in entries.indices where entries[i].state == .normal {
            guard let id = entries[i].id, let window = manager.world.windows[id] else { continue }
            entries[i].state = visibility.state(of: window, in: manager.world, parked: manager.isParked(id))
        }
        for (id, window) in manager.awayWindows {
            let reason: State = window.reason == .minimized ? .minimized : .hidden
            entries.append(Entry(id: id, pid: window.pid, app: window.appName, title: window.title,
                                 workspace: window.workspace, state: reason))
        }
        let config = manager.config
        let listed = Set(entries.map(\.pid))
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.isHidden && !listed.contains(app.processIdentifier) {
            guard let name = app.localizedName, config.manages(bundleID: app.bundleIdentifier, appName: name),
                  config.rule(bundleID: app.bundleIdentifier, appName: name, title: "")?.ignore != true else { continue }
            entries.append(Entry(id: nil, pid: app.processIdentifier, app: name, title: "", state: .hidden))
        }
        return ordered(entries, workspaces: manager.world.workspaceOrder)
    }

    nonisolated static func ordered(_ entries: [Entry], workspaces: [String]) -> [Entry] {
        let remaining = Set(entries.map(\.workspace)).subtracting(workspaces).subtracting([""])
        let order = workspaces + remaining.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let ranks = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return entries.sorted {
            if $0.workspace != $1.workspace { return ranks[$0.workspace, default: .max] < ranks[$1.workspace, default: .max] }
            if $0.state.outOfSight != $1.state.outOfSight { return $0.state.outOfSight }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
    }

    static func open(_ entry: Entry, manager: WindowManager) {
        guard let id = entry.id else {
            let app = NSRunningApplication(processIdentifier: entry.pid)
            app?.unhide()
            app?.activate()
            return
        }
        if manager.awayWindows[id] != nil { manager.restore(id) }
        else if manager.world.windows[id] != nil || manager.fullScreenWindows[id] != nil { manager.activate(id) }
        else { reveal(entry) }
    }

    nonisolated static func discover(excluding known: Set<WindowID>, config: Config, visibility: WindowVisibility = .init(screens: [], frontToBack: []), onlyPID: pid_t? = nil) -> [Entry] {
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
                let state: State
                if window.bool(kAXMinimizedAttribute) == true { state = .minimized }
                else if app.isHidden { state = .hidden }
                else { state = visibility.state(of: id, fallback: window.frame) }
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

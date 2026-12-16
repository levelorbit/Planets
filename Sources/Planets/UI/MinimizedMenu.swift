import AppKit
import PlanetsCore

@MainActor
final class MinimizedMenu {
    private var entries: [WindowFinder.Entry]
    private let header = NSMenuItem.sectionHeader(title: "Minimised")
    private let sharedSpace: Bool
    private var rows: [NSMenuItem] = []
    private let restore: (WindowID, pid_t) -> Void

    init(_ windows: [WindowID: WindowManager.AwayWindow], current: String?, restore: @escaping (WindowID, pid_t) -> Void) {
        self.restore = restore
        entries = windows.filter { $0.value.reason == .minimized }.sorted { a, b in
            let first = a.value.workspace == current, second = b.value.workspace == current
            if first != second { return first }
            if a.value.since != b.value.since { return a.value.since > b.value.since }
            return a.key < b.key
        }.map { id, window in
            WindowFinder.Entry(id: id, pid: window.pid, app: window.appName, title: window.title,
                               workspace: window.workspace, state: .minimized)
        }
        sharedSpace = Set(entries.map(\.workspace)).count == 1
    }

    var items: [NSMenuItem] {
        guard !entries.isEmpty else { return [] }
        let count = min(4, entries.count)
        let direct = entries.prefix(count).map(makeItem)
        rows = direct
        updateLocations()
        var items: [NSMenuItem] = [.separator(), header] + direct
        if entries.count > count {
            let title = "Show \(entries.count - count) More"
            let more = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = DeferredMenu(title: title)
            submenu.complete = { [self] menu in
                for entry in entries.dropFirst(count) {
                    let item = makeItem(entry)
                    rows.append(item)
                    menu.addItem(item)
                }
                updateLocations()
            }
            more.submenu = submenu
            items.append(more)
        }
        return items
    }

    func reorder(_ change: WorkspaceReorder) {
        for i in entries.indices { entries[i].workspace = change.name(entries[i].workspace) }
        updateLocations()
    }

    private func updateLocations() {
        if sharedSpace, let name = entries.first?.workspace {
            header.title = "Minimised · " + Self.space(name)
        }
        for (entry, item) in zip(entries, rows) {
            if !sharedSpace { item.badge = NSMenuItemBadge(string: Self.space(entry.workspace)) }
            item.toolTip = entry.description
            item.setAccessibilityLabel("Restore " + entry.description)
        }
    }

    private static func space(_ name: String) -> String {
        name == World.scratchpad ? "Scratchpad" : "Space " + clipped(name, width: 68)
    }

    private func makeItem(_ entry: WindowFinder.Entry) -> NSMenuItem {
        let item = MenuTarget.item(Self.clipped(entry.displayTitle, width: sharedSpace ? 224 : 160)) { [restore] in
            if let id = entry.id { restore(id, entry.pid) }
        }
        let icon = AppIcons.icon(for: entry.pid).copy() as? NSImage
        icon?.size = NSSize(width: 16, height: 16)
        item.image = icon
        #if compiler(>=6.4)
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        #endif
        return item
    }

    private static func clipped(_ text: String, width: CGFloat) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let font = NSFont.menuFont(ofSize: 0)
        func fits(_ title: String) -> Bool { (title as NSString).size(withAttributes: [.font: font]).width <= width }
        if fits(line) { return line }
        var low = 0, high = min(line.count, 80)
        while low < high {
            let mid = (low + high + 1) / 2
            if fits(String(line.prefix(mid)) + "…") { low = mid } else { high = mid - 1 }
        }
        return String(line.prefix(low)) + "…"
    }
}

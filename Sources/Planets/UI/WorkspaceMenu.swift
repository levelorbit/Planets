import AppKit
import PlanetsCore

@MainActor
enum WorkspaceMenu {
    struct Row {
        struct App: Hashable {
            var pid: pid_t
            var name: String
        }
        var name: String
        var apps: [App]
        var isCurrent: Bool
        var hasAway: Bool
    }

    static func items(_ rows: [Row], choose: @escaping (String) -> Void) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        let column = rows.map { WorkspaceMark.size($0.name) }.max { $0.width < $1.width } ?? WorkspaceMark.size("")
        for row in rows {
            let text = summary(row)
            let item = MenuTarget.item(text) { choose(row.name) }
            item.image = badge(row.name, current: row.isCurrent, in: column)
            item.setAccessibilityLabel("Workspace \(row.name), \(text)\(row.isCurrent ? ", current" : "")")
            if !row.apps.isEmpty {
                let names = row.apps.map(\.name).joined(separator: ", ")
                item.setAccessibilityHelp(names)
                if text != names { item.toolTip = names }
            }
            items.append(item)
        }
        return items
    }

    private static func summary(_ row: Row) -> String {
        guard !row.apps.isEmpty else { return row.hasAway ? "All put away" : "Empty" }
        let names = row.apps.map(\.name)
        guard names.count > 3 else { return fitted(names.joined(separator: ", ")) }
        let more = " +\(names.count - 3)"
        return fitted(names.prefix(3).joined(separator: ", "), width: 200 - (more as NSString).size(withAttributes: [.font: font]).width) + more
    }

    private static let font = NSFont.menuFont(ofSize: 0)

    private static func fitted(_ text: String, width: CGFloat = 200) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let measure = { (string: String) in (string as NSString).size(withAttributes: attributes).width }
        let full = measure(text)
        guard full > width else { return text }
        var cut = String(text.prefix(Int(Double(text.count) * Double(width / full))))
        while !cut.isEmpty, measure(cut + "…") > width { cut.removeLast() }
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > cut.count / 2 { cut = String(cut[..<space]) }
        while let last = cut.last, last.isWhitespace || last.isPunctuation || last.isSymbol { cut.removeLast() }
        return cut + "…"
    }

    private static func badge(_ name: String, current: Bool, in column: NSSize) -> NSImage {
        let image = NSImage(size: column, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let size = WorkspaceMark.size(name)
            WorkspaceMark.draw(name, in: CGRect(origin: CGPoint(x: column.width - size.width, y: 0), size: size), current: current, context: context)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = current ? "Workspace \(name), current" : "Workspace \(name)"
        return image
    }
}

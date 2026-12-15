import AppKit
import PlanetsCore

@MainActor
final class WindowSearch: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let search = WindowSearchField()
    private let scope = NSPopUpButton(frame: .zero, pullsDown: false)
    var searchField: NSTextField { search }
    private let table = NSTableView()
    private var visibleRows = 2
    private let current: String?
    weak var popover: NSPopover?
    private enum Scope: Equatable {
        case outOfSight
        case all
        case space(String)
    }
    private var chosenScope: Scope?
    private var options: [Scope] = []
    private var activeScope: Scope {
        chosenScope ?? (search.stringValue.allSatisfy(\.isWhitespace) ? .outOfSight : .all)
    }
    private let scroll = NSScrollView()
    private let message = NSTextField(labelWithString: "")
    private let browse = NSButton()
    private var entries: [WindowFinder.Entry]
    private var results: [WindowFinder.Entry] = []
    private var looking = true
    private let choose: (WindowFinder.Entry) -> Void

    init(entries: [WindowFinder.Entry], current: String? = nil, choose: @escaping (WindowFinder.Entry) -> Void) {
        self.current = current
        self.entries = entries
        self.choose = choose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = NSView()
        search.placeholderString = "Search all windows"
        search.setAccessibilityLabel("Search apps and windows")
        search.sendsSearchStringImmediately = true
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        search.delegate = self
        scope.setAccessibilityLabel("Filter windows")
        scope.isBordered = false
        scope.lineBreakMode = .byTruncatingMiddle
        scope.target = self
        scope.action = #selector(changeScope)
        let header = NSStackView(views: [search, scope])
        header.spacing = 8
        header.distribution = .fill
        header.alignment = .centerY

        table.headerView = nil
        table.style = .inset
        table.rowHeight = 44
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.setAccessibilityLabel("Windows")
        table.addTableColumn(NSTableColumn(identifier: .init("window")))
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(openClickedRow)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        browse.title = "Show All Windows"
        browse.bezelStyle = .push
        browse.target = self
        browse.action = #selector(showAll)
        let empty = NSStackView(views: [message, browse])
        empty.orientation = .vertical
        empty.alignment = .centerX
        empty.spacing = 8
        for control in [header, scroll, empty] {
            control.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(control)
        }
        NSLayoutConstraint.activate([
            scope.widthAnchor.constraint(lessThanOrEqualToConstant: 142),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        refresh()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeKey()
        view.window?.makeFirstResponder(search)
    }

    func discover(config: Config, visibility: WindowVisibility) {
        let known = Set(entries.compactMap(\.id))
        Task { [weak self] in
            let other = await Task.detached(priority: .userInitiated) {
                WindowFinder.discover(excluding: known, config: config, visibility: visibility)
            }.value
            self?.finishDiscovery(other)
        }
    }

    func finishDiscovery(_ other: [WindowFinder.Entry]) {
        looking = false
        guard !other.isEmpty else {
            if results.isEmpty { refresh() }
            return
        }
        for entry in other.sorted(by: { $0.label.localizedStandardCompare($1.label) == .orderedAscending }) {
            if let index = entries.firstIndex(where: { $0.id == nil && $0.pid == entry.pid }) {
                entries[index] = entry
            } else {
                entries.append(entry)
            }
        }
        refresh(keepingSelection: true)
    }

    func controlTextDidChange(_ notification: Notification) {
        refresh()
    }

    private func updateScope(matches: [WindowFinder.Entry]) {
        var seen = Set<String>()
        let names = entries.map(\.workspace).filter { seen.insert($0).inserted }
        let items: [Scope] = [.outOfSight, .all] + (names.count > 1 ? names.map(Scope.space) : [])
        if options != items {
            options = items
            scope.removeAllItems()
            for option in options {
                let title = switch option {
                case .outOfSight: "Out of sight"
                case .all: "All windows"
                case .space(let name): name.isEmpty ? "Other windows" : "Space \(name)"
                }
                scope.addItem(withTitle: title)
            }
        }
        let counts = matches.reduce(into: [String: Int]()) { $0[$1.workspace, default: 0] += 1 }
        for (index, option) in options.enumerated() {
            let count = switch option {
            case .outOfSight: matches.count(where: { $0.state.outOfSight })
            case .all: matches.count
            case .space(let name): counts[name, default: 0]
            }
            scope.item(at: index)?.badge = NSMenuItemBadge(string: String(count))
            if option == activeScope { scope.selectItem(at: index) }
        }
        search.placeholderString = chosenScope == nil || activeScope == .all ? "Search all windows" : "Search windows"
    }

    @objc private func changeScope() {
        guard options.indices.contains(scope.indexOfSelectedItem) else { return }
        chosenScope = options[scope.indexOfSelectedItem]
        refresh()
        view.window?.makeFirstResponder(search)
    }

    @objc private func showAll() {
        chosenScope = .all
        refresh()
        view.window?.makeFirstResponder(search)
    }

    private func refresh(keepingSelection: Bool = false) {
        let selected = keepingSelection && results.indices.contains(table.selectedRow) ? results[table.selectedRow] : nil
        let matches = WindowFinder.filter(entries, query: search.stringValue)
        updateScope(matches: matches)
        switch activeScope {
        case .outOfSight:
            results = matches.filter { $0.state.outOfSight }
        case .space(let name):
            results = matches.filter { $0.workspace == name }
        case .all:
            results = matches
        }
        let rows = results.isEmpty ? 2 : min(6, results.count)
        visibleRows = search.stringValue.isEmpty ? rows : max(visibleRows, rows)
        let height = search.intrinsicContentSize.height + 36 + CGFloat(visibleRows) * table.rowHeight
        let size = NSSize(width: 390, height: ceil(height))
        if size != preferredContentSize {
            preferredContentSize = size
            if let popover { popover.contentSize = size }
            else { view.setFrameSize(size) }
        }
        table.reloadData()
        message.isHidden = !results.isEmpty
        browse.isHidden = !results.isEmpty || entries.isEmpty || activeScope != .outOfSight || !search.stringValue.isEmpty
        if results.isEmpty {
            if looking { message.stringValue = "Looking for windows…" }
            else if activeScope == .outOfSight && search.stringValue.isEmpty { message.stringValue = "No windows out of sight" }
            else { message.stringValue = entries.isEmpty ? "No windows open" : "No matching windows" }
        } else if let selected, let index = results.firstIndex(where: { $0.pid == selected.pid && ($0.id == selected.id || selected.id == nil) }) {
            select(index)
        } else {
            select(0)
        }
    }

    private func select(_ index: Int) {
        guard results.indices.contains(index) else { return }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(moveDown(_:)): select(table.selectedRow + 1)
        case #selector(moveUp(_:)): select(table.selectedRow - 1)
        case #selector(insertNewline(_:)): open(table.selectedRow)
        case #selector(pageDown(_:)): select(min(results.count - 1, table.selectedRow + visibleRows))
        case #selector(pageUp(_:)): select(max(0, table.selectedRow - visibleRows))
        case #selector(cancelOperation(_:)):
            if !search.stringValue.isEmpty {
                search.stringValue = ""
                refresh()
            } else if chosenScope != nil {
                chosenScope = nil
                refresh()
            } else {
                popover?.close()
            }
        default: return false
        }
        return true
    }

    @objc private func openClickedRow() {
        open(table.clickedRow)
    }

    private func open(_ index: Int) {
        guard results.indices.contains(index) else { return }
        let entry = results[index]
        popover?.close()
        choose(entry)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        SearchRow()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("result")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? ResultCell ?? ResultCell()
        cell.identifier = identifier
        let entry = results[row]
        cell.configure(entry, current: entry.workspace == current)
        return cell
    }
}

private final class WindowSearchField: NSSearchField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = currentEditor() else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if modifiers == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            editor.undoManager?.redo()
            return true
        }
        guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "v": editor.paste(nil)
        case "x": editor.cut(nil)
        case "z": editor.undoManager?.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

private final class SearchRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 12, yRadius: 12)
        NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        path.fill()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            NSColor.controlAccentColor.setStroke()
            path.stroke()
        }
    }
}

private final class SpaceLabel: NSView {
    private var text = ""
    private var mark: String?
    private var current = false
    private let font = NSFont.systemFont(ofSize: 13, weight: .medium)

    func configure(name: String, current: Bool) {
        self.current = current
        let numbered = !name.isEmpty && name.allSatisfy(\.isNumber) && name.count <= 3
        mark = numbered ? name : nil
        text = numbered ? "Space" : name.isEmpty ? "Other" : name == World.scratchpad ? "Scratchpad" : name
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let ink = current || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? NSColor.labelColor : NSColor.labelColor.withAlphaComponent(0.78)
        var right = bounds.maxX
        if let mark {
            let size = WorkspaceMark.size(mark)
            let box = CGRect(x: right - size.width, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
            WorkspaceMark.draw(mark, in: box, current: current, context: context, color: ink, onFill: .windowBackgroundColor)
            right = box.minX - 3
        }
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        style.lineBreakMode = .byTruncatingMiddle
        let height = ceil(font.ascender - font.descender)
        let rect = CGRect(x: 0, y: floor(bounds.midY - height / 2), width: right, height: height + 1)
        (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style])
    }

    override var intrinsicContentSize: NSSize {
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return CGSize(width: min(130, width + (mark.map { WorkspaceMark.size($0).width + 3 } ?? 0)), height: 20)
    }
}

private final class ResultCell: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let place = SpaceLabel()

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageView = icon
        textField = title
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        place.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        place.setContentHuggingPriority(.required, for: .horizontal)
        let labels = NSStackView(views: [title, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        for label in [title, detail] {
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        }
        for control in [icon, labels, place] {
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 36),
            icon.heightAnchor.constraint(equalToConstant: 36),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.trailingAnchor.constraint(equalTo: place.leadingAnchor, constant: -20),
            place.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            place.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ entry: WindowFinder.Entry, current: Bool) {
        icon.image = AppIcons.icon(for: entry.pid)
        title.stringValue = entry.displayTitle
        let app = entry.app == title.stringValue ? "" : entry.app
        let reason = entry.state == .scratchpad ? "Hidden" : entry.state.rawValue
        detail.stringValue = [app, reason].filter { !$0.isEmpty }.joined(separator: " · ")
        detail.isHidden = detail.stringValue.isEmpty
        place.configure(name: entry.workspace, current: current)
        let prefix = current ? "Current workspace" : "Workspace"
        let description = entry.workspace.isEmpty ? "Workspace unknown" : "\(prefix) \(entry.workspace)"
        toolTip = entry.description
        setAccessibilityLabel([description, entry.label, entry.state.rawValue].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

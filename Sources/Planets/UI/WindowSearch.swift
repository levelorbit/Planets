import AppKit
import PlanetsCore

@MainActor
final class WindowSearch: NSViewController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let search = NSSearchField()
    private let back = NSButton(title: "", target: nil, action: nil)
    private let clearWorkspace = NSButton(title: "", target: nil, action: nil)
    private var app: String?
    private var showsApps = false
    private var workspace: String?
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let message = NSTextField(labelWithString: "")
    private var entries: [WindowFinder.Entry]
    private var results: [WindowFinder.Row] = []
    private var looking = true
    private let choose: (WindowFinder.Entry) -> Void
    weak var popover: NSPopover?

    init(entries: [WindowFinder.Entry], choose: @escaping (WindowFinder.Entry) -> Void) {
        self.entries = entries
        self.choose = choose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = NSView()
        back.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: "Back to apps")
        back.imagePosition = .imageOnly
        back.isBordered = false
        back.widthAnchor.constraint(equalToConstant: 24).isActive = true
        back.target = self
        back.action = #selector(showApps)
        back.toolTip = "Back to apps"
        clearWorkspace.isHidden = true
        clearWorkspace.bezelStyle = .inline
        clearWorkspace.target = self
        clearWorkspace.action = #selector(clearFilter)
        clearWorkspace.lineBreakMode = .byTruncatingMiddle
        clearWorkspace.toolTip = "Show all workspaces"
        let header = NSStackView(views: [back, search, clearWorkspace])
        header.spacing = 8
        header.alignment = .centerY
        search.setContentHuggingPriority(.defaultLow, for: .horizontal)
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        search.delegate = self
        search.sendsSearchStringImmediately = true

        table.headerView = nil
        table.style = .plain
        table.rowHeight = 34
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.setAccessibilityLabel("Windows")
        table.addTableColumn(NSTableColumn(identifier: .init("window")))
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(openSelection)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        for control in [header, scroll, message] {
            control.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(control)
        }
        NSLayoutConstraint.activate([
            clearWorkspace.widthAnchor.constraint(lessThanOrEqualToConstant: 90),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 14),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            message.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        updateWorkspaces()
        refresh()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if results.count > WindowFinder.visibleRows { scroll.flashScrollers() }
        view.window?.makeKey()
        view.window?.makeFirstResponder(search)
    }

    func discover(config: Config) {
        let known = Set(entries.compactMap(\.id))
        Task { [weak self] in
            let other = await Task.detached(priority: .userInitiated) {
                WindowFinder.discover(excluding: known, config: config)
            }.value
            guard let self else { return }
            self.looking = false
            guard !other.isEmpty else {
                if self.results.isEmpty { self.refresh() }
                return
            }
            for entry in other.sorted(by: { $0.label.localizedStandardCompare($1.label) == .orderedAscending }) {
                if let index = self.entries.firstIndex(where: { $0.id == nil && $0.pid == entry.pid }) {
                    self.entries[index] = entry
                } else {
                    self.entries.append(entry)
                }
            }
            self.updateWorkspaces()
            self.refresh(keepingSelection: true)
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        refresh()
    }

    private func updateWorkspaces() {
        let names = Set(entries.filter { app == nil || $0.app == app }.map(\.workspace))
        guard names.count > 1 else {
            search.searchMenuTemplate = nil
            search.toolTip = nil
            return
        }
        let menu = NSMenu()
        let options: [String?] = [nil] + names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for name in options {
            let title = name.map { $0.isEmpty ? "Other windows" : "Workspace \($0)" } ?? "All workspaces"
            let item = menu.addItem(withTitle: title, action: #selector(changeWorkspace(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
            item.state = name == workspace ? .on : .off
        }
        search.searchMenuTemplate = menu
        search.toolTip = "Click the magnifying glass to filter by workspace"
    }

    @objc private func changeWorkspace(_ sender: NSMenuItem) {
        setWorkspace(sender.representedObject as? String)
    }

    @objc private func clearFilter() {
        setWorkspace(nil)
    }

    private func setWorkspace(_ name: String?) {
        workspace = name
        clearWorkspace.isHidden = name == nil
        if let name {
            let label = name.isEmpty ? "Other" : name
            clearWorkspace.title = "\(label)  ×"
            clearWorkspace.setAccessibilityLabel("Clear workspace filter, \(label)")
        }
        updateWorkspaces()
        refresh()
        view.window?.makeFirstResponder(search)
    }

    @objc private func showApps() {
        let previous = app
        app = nil
        updateWorkspaces()
        search.stringValue = ""
        refresh()
        if let previous, let index = results.firstIndex(where: { $0.app == previous }) { select(index) }
        view.window?.makeFirstResponder(search)
    }

    private func refresh(keepingSelection: Bool = false) {
        back.isHidden = app == nil
        let prompt = app.map { "Search \($0)" } ?? "Search windows"
        search.placeholderString = prompt
        search.setAccessibilityLabel(app == nil ? "Search apps and windows" : prompt)
        let selected = keepingSelection && results.indices.contains(table.selectedRow) ? results[table.selectedRow] : nil
        let previouslyFit = results.count <= WindowFinder.visibleRows
        results = WindowFinder.rows(entries, query: search.stringValue, app: app, workspace: workspace)
        showsApps = results.contains {
            if case .group = $0 { return true }
            return false
        }
        table.reloadData()
        message.isHidden = !results.isEmpty
        if results.isEmpty {
            message.stringValue = looking ? "Looking for windows…" : entries.isEmpty ? "No windows open" : "No matches. Try another name."
        } else if let selected, let index = results.firstIndex(of: selected) ?? results.firstIndex(where: { $0.app == selected.app }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            select(0)
        }
        let rows = CGFloat(min(WindowFinder.visibleRows, max(1, results.count)))
        let size = NSSize(width: 300, height: ceil(search.intrinsicContentSize.height + 30 + rows * table.rowHeight))
        preferredContentSize = size
        if let popover { popover.contentSize = size }
        else { view.setFrameSize(size) }
        if previouslyFit, results.count > WindowFinder.visibleRows, view.window != nil { scroll.flashScrollers() }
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
        case #selector(insertNewline(_:)): openSelection()
        case #selector(pageDown(_:)): select(min(results.count - 1, table.selectedRow + WindowFinder.visibleRows))
        case #selector(pageUp(_:)): select(max(0, table.selectedRow - WindowFinder.visibleRows))
        case #selector(cancelOperation(_:)):
            if !search.stringValue.isEmpty {
                search.stringValue = ""
                refresh()
            } else if app != nil {
                showApps()
            } else {
                popover?.close()
            }
        default: return false
        }
        return true
    }

    @objc private func openSelection() {
        guard results.indices.contains(table.selectedRow) else { return }
        switch results[table.selectedRow] {
        case .window(let entry):
            popover?.close()
            choose(entry)
        case .group(let name, _, _):
            app = name
            updateWorkspaces()
            refresh()
            view.window?.makeFirstResponder(search)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("result")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? ResultCell ?? ResultCell()
        cell.identifier = identifier
        cell.configure(results[row], showsApps: showsApps, scoped: app != nil, filtered: workspace != nil)
        return cell
    }
}

private final class ResultCell: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let disclosure = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.imageScaling = .scaleProportionallyUpOrDown
        disclosure.image = NSImage(systemSymbolName: "chevron.forward", accessibilityDescription: nil)
        disclosure.contentTintColor = .secondaryLabelColor
        detail.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [icon, title, detail, disclosure])
        stack.spacing = 10
        stack.distribution = .fill
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            disclosure.widthAnchor.constraint(equalToConstant: 10),
            detail.widthAnchor.constraint(lessThanOrEqualToConstant: 98),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ row: WindowFinder.Row, showsApps: Bool, scoped: Bool, filtered: Bool) {
        icon.isHidden = scoped
        switch row {
        case .window(let entry):
            icon.image = scoped ? nil : AppIcons.icon(for: entry.pid)
            title.stringValue = showsApps ? entry.app : entry.displayTitle
            let workspace = filtered || showsApps ? "" : entry.workspace
            detail.stringValue = [entry.state, workspace].filter { !$0.isEmpty }.joined(separator: " · ")
            detail.isHidden = detail.stringValue.isEmpty
            disclosure.isHidden = true
            toolTip = entry.description
        case .group(let app, let pid, let count):
            icon.image = AppIcons.icon(for: pid)
            title.stringValue = app
            detail.isHidden = true
            disclosure.isHidden = false
            toolTip = "Show \(count) windows from \(app)"
        }
        setAccessibilityLabel(toolTip)
    }
}

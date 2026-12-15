import AppKit
import PlanetsCore

@MainActor
final class ConfigReviewController: NSViewController {
    private let document: ConfigReview
    private let store: ConfigStore
    private let dismiss: () -> Void
    private(set) var selections: [Int: Int] = [:]
    private var options: [NSButton: (issue: Int, choice: Int)] = [:]
    private let apply = NSButton()
    private let width: CGFloat = 394
    private let inset: CGFloat = 18
    private var bodyWidth: CGFloat { width - inset * 2 }

    static func menuItem(for store: ConfigStore, show: @escaping (ConfigReview) -> Void) -> NSMenuItem? {
        guard let document = store.review else { return nil }
        let conflicts = document.issues.count(where: { $0.conflict })
        let fixes = document.issues.count - conflicts
        let warnings = document.otherWarnings.count
        guard conflicts + fixes + warnings > 0 else { return nil }
        let item = MenuTarget.item("Review Config…") { show(document) }
        let badge: String
        if conflicts > 0 { badge = conflicts == 1 ? "1 Conflict" : "\(conflicts) Conflicts" }
        else if fixes > 0 { badge = fixes == 1 ? "1 Auto-Fix" : "\(fixes) Auto-Fixes" }
        else { badge = warnings == 1 ? "1 Warning" : "\(warnings) Warnings" }
        item.badge = NSMenuItemBadge(string: badge)
        let icon = conflicts + warnings > 0 ? "exclamationmark.triangle" : "wand.and.stars"
        item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        item.setAccessibilityLabel("Review Config, \(badge)")
        return item
    }

    init(document: ConfigReview, store: ConfigStore, dismiss: @escaping () -> Void) {
        self.document = document
        self.store = store
        self.dismiss = dismiss
        super.init(nibName: nil, bundle: nil)
        for (index, issue) in document.issues.enumerated() where !issue.conflict {
            selections[index] = 0
        }
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let content = ReviewStack()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 15
        content.widthAnchor.constraint(equalToConstant: bodyWidth).isActive = true
        let conflicts = document.issues.contains { $0.conflict }
        for conflict in [true, false] {
            for (index, issue) in document.issues.enumerated() where issue.conflict == conflict {
                if conflict {
                    let title = label(issue.title, size: 13, weight: .semibold)
                    let group = column([title, detail(issue.detail + " Choose the line to keep.")])
                    for (choice, option) in issue.choices.enumerated() {
                        let button = NSButton(radioButtonWithTitle: option.title, target: self, action: #selector(choose(_:)))
                        options[button] = (index, choice)
                        button.toolTip = option.title
                        button.lineBreakMode = .byTruncatingMiddle
                        button.widthAnchor.constraint(equalToConstant: bodyWidth).isActive = true
                        group.addArrangedSubview(button)
                    }
                    content.addArrangedSubview(group)
                } else {
                    let button = NSButton(checkboxWithTitle: issue.title, target: self, action: #selector(toggle(_:)))
                    button.font = .systemFont(ofSize: 13, weight: .medium)
                    button.tag = index
                    button.state = .on
                    button.setAccessibilityHelp(issue.detail)
                    let explanation = detail(issue.detail, indent: 22)
                    content.addArrangedSubview(column([button, explanation]))
                }
            }
        }
        if !document.otherWarnings.isEmpty {
            let title = label("Edit manually in your config", size: 13, weight: .semibold)
            content.addArrangedSubview(column([title] + document.otherWarnings.map { detail($0) }))
        }

        let heading = conflicts ? "Resolve config conflicts" : document.issues.isEmpty ? "Config warnings" : "Suggested fixes"
        let title = label(heading, size: 16, weight: .semibold)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        content.frame.size = content.fittingSize
        scroll.documentView = content
        scroll.heightAnchor.constraint(equalToConstant: min(320, content.frame.height)).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: bodyWidth).isActive = true

        let stack = column([title, scroll])
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: inset, left: inset, bottom: 15, right: inset)
        let separator = NSBox()
        separator.boxType = .separator
        separator.widthAnchor.constraint(equalToConstant: bodyWidth).isActive = true
        stack.addArrangedSubview(separator)

        let open = NSButton(title: "Open Config", target: self, action: #selector(openConfig))
        open.bezelStyle = .inline
        open.isBordered = false
        open.contentTintColor = .linkColor
        let cancel = NSButton(title: document.issues.isEmpty ? "Done" : "Cancel", target: self, action: #selector(cancelOperation(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [open, NSView(), cancel])
        buttons.widthAnchor.constraint(equalToConstant: bodyWidth).isActive = true
        if !document.issues.isEmpty {
            let note = detail("Planets saves a backup before applying changes.")
            stack.addArrangedSubview(note)
            stack.setCustomSpacing(10, after: separator)
            apply.bezelStyle = .push
            apply.target = self
            apply.action = #selector(applyChanges)
            buttons.addArrangedSubview(apply)
            updateButton()
        }
        stack.addArrangedSubview(buttons)
        let size = stack.fittingSize
        stack.frame.size = size
        view = stack
        preferredContentSize = size
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeKey()
    }

    private func column(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        return stack
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.lineBreakMode = .byTruncatingMiddle
        label.widthAnchor.constraint(lessThanOrEqualToConstant: bodyWidth).isActive = true
        return label
    }

    private func detail(_ text: String, indent: CGFloat = 0) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.preferredMaxLayoutWidth = bodyWidth - indent
        label.widthAnchor.constraint(equalToConstant: bodyWidth - indent).isActive = true
        let stack = column([label])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: indent, bottom: 0, right: 0)
        return stack
    }

    @objc private func toggle(_ sender: NSButton) {
        selections[sender.tag] = sender.state == .on ? 0 : nil
        updateButton()
    }

    @objc private func choose(_ sender: NSButton) {
        guard let option = options[sender] else { return }
        selections[option.issue] = option.choice
        updateButton()
    }

    private func updateButton() {
        let count = selections.count
        apply.title = count == 0 ? "Apply" : count == 1 ? "Apply 1 Fix" : "Apply \(count) Fixes"
        apply.isEnabled = count > 0
        apply.keyEquivalent = "\r"
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }

    @objc private func openConfig() {
        dismiss()
        NSWorkspace.shared.open(store.url)
    }

    @objc private func applyChanges() {
        do {
            try store.resolve(document, selections: selections)
            dismiss()
        } catch {
            dismiss()
            let alert = NSAlert()
            alert.messageText = "Couldn’t apply these changes"
            alert.informativeText = String(describing: error)
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open Config")
            if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(store.url) }
        }
    }
}

private final class ReviewStack: NSStackView {
    override var isFlipped: Bool { true }
}

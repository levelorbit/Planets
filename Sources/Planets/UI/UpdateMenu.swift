import AppKit
import PlanetsCore
import PlanetsPrivate

struct UpdateNotice {
    let version: Version
    private let marker: URL

    var title: String { "Updated to Planets \(version)" }

    static func pending(current: Version?, in directory: URL) -> UpdateNotice? {
        guard let current else { return nil }
        let marker = directory.appendingPathComponent("last-seen-version")
        let notice = UpdateNotice(version: current, marker: marker)
        if let text = try? String(contentsOf: marker, encoding: .utf8), let seen = Version(text) {
            return current > seen ? notice : nil
        }
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent("state.json").path) {
            return notice
        }
        notice.acknowledge()
        return nil
    }

    func acknowledge() {
        try? version.description.write(to: marker, atomically: true, encoding: .utf8)
    }

    @MainActor func menuItem() -> NSMenuItem {
        let item = MenuTarget.item(title) {
            NSWorkspace.shared.open(URL(string: "https://github.com/levelorbit/Planets/releases/tag/v\(version)")!)
        }
        item.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
        item.toolTip = "View release notes on GitHub"
        item.setAccessibilityHelp(item.toolTip)
        return item
    }
}

@MainActor
enum UpdateMenu {
    static func item(for state: Updater.State, check: @escaping () -> Void, restart: @escaping () -> Void) -> NSMenuItem {
        let item: NSMenuItem
        switch state {
        case .idle:
            item = MenuTarget.item("Check for Updates…", check)
        case .checking:
            item = NSMenuItem(title: "Checking for Updates…", action: nil, keyEquivalent: "")
            item.isEnabled = false
        case .installing(let version):
            item = NSMenuItem(title: "Installing Planets \(version)…", action: nil, keyEquivalent: "")
            item.isEnabled = false
        case .ready(let version):
            item = MenuTarget.item("Restart to Update to \(version)", restart)
        }
        item.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        return item
    }

    static func confirm(_ version: Version) -> Bool {
        alert("Planets \(version) is available", "You’re using Planets \(Bundle.main.shortVersion). You can restart after the update installs.",
              action: "Install Update", cancel: "Not Now")
    }

    static func show(_ outcome: Updater.Outcome, restart: () -> Void) {
        switch outcome {
        case .current(let version):
            alert("Planets is up to date", "You’re using the latest version, Planets \(version).")
        case .manualDownload(let version):
            if alert("Planets \(version) is available", "This copy of Planets can’t install updates. Download the latest version from GitHub.",
                     action: "View Release", cancel: "Cancel") {
                NSWorkspace.shared.open(URL(string: "https://github.com/levelorbit/Planets/releases/latest")!)
            }
        case .ready(let version):
            if alert("Planets \(version) is ready", "Restart Planets to use the update. Your window layout will be restored.",
                     action: "Restart Now", cancel: "Later") { restart() }
        }
    }

    static func showError(_ error: Error) {
        alert("Couldn’t update Planets", error.localizedDescription, warning: true)
    }

    @discardableResult
    private static func alert(_ title: String, _ detail: String, action: String = "OK", cancel: String? = nil, warning: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = warning ? .warning : .informational
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        if let cancel { alert.addButton(withTitle: cancel).keyEquivalent = "\u{1b}" }
        let previous = NSWorkspace.shared.frontmostApplication
        if !planets_activate_process(ProcessInfo.processInfo.processIdentifier) { NSApp.activate() }
        let response = alert.runModal()
        if NSApp.isActive, let previous, previous != .current {
            NSApp.yieldActivation(to: previous)
            previous.activate()
        }
        return response == .alertFirstButtonReturn
    }
}

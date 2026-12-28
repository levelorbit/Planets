import AppKit
import ServiceManagement
import ApplicationServices
import PlanetsCore

@MainActor
final class AppController {
    let store = ConfigStore()
    let wm: WindowManager
    let statusItem = StatusItemController()
    let updater = Updater()
    private var input: InputTap!
    private var ipc: IPCServer?
    private var onboarding: OnboardingWindowController?
    private let permissionGuide = PermissionGuide()
    private var permissionTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var mouseFocusMonitor: Any?
    private var lastMouseFocusCheck = ContinuousClock.now
    private var lastMouseHit: WindowID?
    private(set) var coreStarted = false
    private(set) var inputTapRunning = false
    private(set) var accessibilityLost = false
    private var accessibilityTimer: Timer?

    init() {
        wm = WindowManager(config: store.config)
        input = InputTap { [weak self] event in
            if case .command(.menuBar) = event, StatusItemController.closeOpenMenu() { return }
            if case .command(.workspace) = event { _ = StatusItemController.closeOpenMenu() }
            let at = ContinuousClock.now
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(event, at: at) }
            }
        }
    }

    var config: Config { store.config }

    func start() {
        statusItem.menuProvider = { [weak self] menu in self?.buildMenu(menu) }
        statusItem.install()
        store.onChange = { [weak self] in self?.configChanged($0) }
        startIPC()
        installSignalHandlers()
        updater.onReady = { [weak self] in self?.refreshStatusItem() }
        updater.canRestart = { [weak self] in self.map { !$0.accessibilityLost } ?? false }
        updater.restart = { [weak self] in self?.restartIntoUpdate() }
        updater.setEnabled(config.autoUpdate)
        if AXIsProcessTrusted() {
            startCore()
        } else {
            showOnboarding()
        }
        refreshStatusItem()
    }

    func shutdown() {
        if coreStarted, !accessibilityLost {
            wm.persist()
            wm.restoreAllWindows()
        }
        ipc?.stop()
    }

    private func showOnboarding() {
        let onboarding = OnboardingWindowController(controller: self)
        self.onboarding = onboarding
        onboarding.show()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AXIsProcessTrusted() else { return }
                self.permissionTimer?.invalidate()
                self.permissionTimer = nil
                self.startCore()
                self.permissionGuide.hide()
                self.onboarding?.permissionGranted()
            }
        }
    }

    func requestAccessibility() {
        permissionGuide.show()
    }

    func onboardingClosed() {
        onboarding = nil
    }

    private func startCore() {
        guard !coreStarted else { return }
        coreStarted = true
        wm.onChange = { [weak self] change in self?.stateChanged(change) }
        wm.onFollowPointer = { [weak self] follow in self?.input.setFollowPointer(follow) }
        wm.start()
        input.update(bindings: config.bindings, dragModifiers: config.mouseModifier)
        inputTapRunning = input.start()
        if !inputTapRunning { log.error("could not start the event tap; shortcuts are unavailable") }
        updateFocusFollowsMouse()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateWindowCycling() }
        }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.input.update(bindings: self.config.bindings, dragModifiers: self.config.mouseModifier)
            }
        }
        watchAccessibility()
        refreshStatusItem()
    }

    private func watchAccessibility() {
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { self?.checkAccessibility() }
            }
        }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAccessibility() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        accessibilityTimer = timer
    }

    private func checkAccessibility() {
        let trusted = AXIsProcessTrusted()
        if !trusted, !accessibilityLost {
            accessibilityLost = true
            log.error("Accessibility was turned off; Planets has stopped until it's back")
            wm.savesState = false
            input.setTapRunning(false)
            refreshStatusItem()
        } else if trusted, accessibilityLost, Lifecycle.canRelaunch {
            Lifecycle.relaunch()
        }
    }

    private func configChanged(_ config: Config) {
        if coreStarted {
            wm.reload(config)
            input.update(bindings: config.bindings, dragModifiers: config.mouseModifier)
            updateFocusFollowsMouse()
        }
        updater.setEnabled(config.autoUpdate)
        refreshStatusItem()
    }

    private func restartIntoUpdate() {
        if coreStarted { wm.persist() }
        Lifecycle.relaunch()
    }

    private func stateChanged(_ change: WindowManager.Change) {
        if change.contains(.workspaces) || change.contains(.focus) { refreshStatusItem() }
        if change.contains(.focus) || change.contains(.frames) {
            input.update(windows: hitTestOrder())
        }
        if change.contains(.focus) || change.contains(.workspaces) { updateWindowCycling() }
    }

    private func hitTestOrder() -> [(WindowID, CGRect)] {
        let frames = wm.visibleFrames
        let floating = frames.filter { wm.world.windows[$0.0]?.isFloating == true }
        let focused = frames.filter { $0.0 == wm.world.focusedWindow }
        return focused + floating + frames.filter { wm.world.windows[$0.0]?.isFloating != true }
    }

    func updateWindowCycling() {
        input.update(cycle: wm.cycleTargets())
    }

    private func updateFocusFollowsMouse() {
        if config.focusFollowsMouse, mouseFocusMonitor == nil {
            mouseFocusMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                MainActor.assumeIsolated { self?.mouseMovedForFocus() }
            }
        } else if !config.focusFollowsMouse, let monitor = mouseFocusMonitor {
            NSEvent.removeMonitor(monitor)
            mouseFocusMonitor = nil
        }
    }

    private func mouseMovedForFocus() {
        guard !StatusItemController.isTrackingMenu else { return }
        let now = ContinuousClock.now
        guard now - lastMouseFocusCheck > .milliseconds(40), NSEvent.pressedMouseButtons == 0 else { return }
        lastMouseFocusCheck = now
        let point = Displays.toGlobal(NSEvent.mouseLocation)
        let hit = hitTestOrder().first { $0.1.contains(point) }?.0
        guard hit != lastMouseHit else { return }
        lastMouseHit = hit
        guard let hit, hit != wm.world.focusedWindow, Self.topWindow(at: point) == hit else { return }
        wm.focusFromMouse(hit)
    }

    private static func topWindow(at point: CGPoint) -> WindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        for info in list {
            guard let level = info[kCGWindowLayer as String] as? Int, level >= 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            if level == menuLevel { return nil }
            guard let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds), rect.contains(point) else { continue }
            return level == 0 ? (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value : nil
        }
        return nil
    }

    @discardableResult
    func perform(_ command: Command) -> IPCResponse {
        switch command {
        case .reload:
            store.load()
            return IPCResponse(ok: store.error == nil, output: store.error ?? "reloaded \(store.url.path)")
        case .menuBar:
            let main = CFRunLoopGetMain()
            CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated { self?.statusItem.toggleMenu() }
            }
            CFRunLoopWakeUp(main)
            return IPCResponse(ok: true, output: "")
        case .query(let query, let json):
            return IPCResponse(ok: true, output: Queries.run(query, json: json, controller: self))
        case .loginItem(let toggle):
            let enabled = SMAppService.mainApp.status == .enabled
            let enable = toggle == .toggle ? !enabled : toggle == .on
            do {
                if enable { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                return IPCResponse(ok: false, output: "couldn't change the login item: \(error.localizedDescription)")
            }
            return IPCResponse(ok: true, output: enable ? "opens at login" : "doesn't open at login")
        default:
            guard coreStarted else { return IPCResponse(ok: false, output: "Planets needs the Accessibility permission first") }
            let result = wm.perform(command)
            return IPCResponse(ok: result.ok, output: result.output)
        }
    }

    private func handle(_ event: InputTap.Event, at pressed: ContinuousClock.Instant) {
        switch event {
        case .command(.menuBar): statusItem.toggleMenu(pressedAt: pressed)
        case .command(let command):
            statusItem.dismissPopover()
            perform(command)
        case .dragBegan(let id, let point): wm.dragBegan(id, at: point)
        case .dragMoved(let id, let point): wm.dragMoved(id, to: point)
        case .dragEnded(let id, let point): wm.dragEnded(id, at: point)
        case .cycledTo(let id): wm.noteCycled(to: id)
        case .cycleAcrossSpaces(let id): wm.cycleAcrossSpaces(to: id)
        case .workspaceClick(let point, let click):
            Task {
                await wm.waitForWorkspace(at: point, until: click.deadline)
                if click.deadline > .now() { click.release() }
            }
        case .pointerDown(let point): wm.pointerDown(at: point)
        case .pointerMoved(let point): wm.pointerMoved(to: point)
        case .pointerUp(let point): wm.pointerUp(at: point)
        }
    }

    private func startIPC() {
        let server = IPCServer { [weak self] args in
            guard let self else { return IPCResponse(ok: false, output: "shutting down") }
            return self.handleIPC(args)
        }
        do {
            try server.start()
            ipc = server
        } catch {
            log.error("IPC socket failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleIPC(_ args: [String]) -> IPCResponse {
        switch args.first {
        case "version":
            return IPCResponse(ok: true, output: "Planets \(Bundle.main.shortVersion)")
        case "doctor":
            return IPCResponse(ok: true, output: SetupCheck.report())
        case "config":
            if args.dropFirst().first == "reload" { return perform(.reload) }
            return IPCResponse(ok: true, output: store.url.path)
        default:
            do {
                return perform(try Command.parse(arguments: args))
            } catch {
                return IPCResponse(ok: false, output: "\(error)")
            }
        }
    }

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    func refreshStatusItem() {
        var model = StatusItemController.Model()
        model.needsPermission = !coreStarted || accessibilityLost
        model.tilingEnabled = wm.isEnabled
        let focused = wm.world.focusedWorkspaceName
        let fullScreen = Set(wm.fullScreenWindows.values.map(\.workspace))
        let putAwayNames = Set(wm.awayWindows.values.map(\.workspace))
        for name in workspaceNames() {
            guard wm.world.workspaces[name]?.isEmpty == false || fullScreen.contains(name) || putAwayNames.contains(name) || name == focused else { continue }
            let away = putAwayNames.contains(name) ? putAway(on: name) : []
            model.chips.append(.init(name: name, active: name == focused, away: !away.isEmpty))
            model.away += away.map { "\($0.window.reason == .minimized ? "Minimised" : "Hidden") on \(name): \($0.title)" }
        }
        statusItem.update(model)
    }

    private func buildMenu(_ menu: NSMenu) {
        let review = ConfigReviewController.menuItem(for: store) { [weak self] document in
            guard let self else { return }
            let controller = ConfigReviewController(document: document, store: self.store) { [weak self] in
                self?.statusItem.dismissPopover()
            }
            self.statusItem.showPopover(controller)
        }
        if let error = store.error, review == nil {
            let item = MenuTarget.item("Config error: \(error.prefix(60))") { [weak self] in self?.openConfig() }
            item.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            menu.addItem(item)
        }
        if !coreStarted || accessibilityLost {
            let item = NSMenuItem(title: "Grant Accessibility Access…", action: #selector(MenuTarget.grantAccess), keyEquivalent: "")
            item.target = MenuTarget.shared
            item.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
            menu.addItem(item)
        }
        for check in SetupCheck.recommendations() {
            let item = MenuTarget.item(check.title) { if let url = check.settingsURL { NSWorkspace.shared.open(url) } }
            item.setAccessibilityHelp(check.detail)
            item.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: nil)
            menu.addItem(item)
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        if coreStarted, wm.isEnabled {
            for item in workspaceItems() { menu.addItem(item) }
            menu.addItem(.separator())
            let find = MenuTarget.item("Find Window…") { [weak self] in
                guard let self else { return }
                self.statusItem.showFinder(for: self.wm)
            }
            find.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
            let hidden = wm.awayWindows.values.count { $0.reason == .hidden }
            if hidden > 0 { find.badge = NSMenuItemBadge(string: "\(hidden) Hidden") }
            menu.addItem(find)
            if wm.world.workspaces[World.scratchpad]?.isEmpty == false {
                let pad = MenuTarget.item(wm.world.scratchpadMonitor == nil ? "Show Scratchpad" : "Hide Scratchpad") { [weak self] in self?.perform(.scratchpad(.toggle)) }
                showShortcut(for: .scratchpad(.toggle), on: pad)
                menu.addItem(pad)
            }
        }
        if coreStarted {
            let on = wm.isEnabled
            let tiling = MenuTarget.item(on ? "Pause Tiling" : "Resume Tiling") { [weak self] in self?.perform(.tiling(on ? .off : .on)) }
            tiling.image = NSImage(systemSymbolName: on ? "pause" : "play", accessibilityDescription: nil)
            showShortcut(for: .tiling(.toggle), on: tiling)
            menu.addItem(tiling)
        }
        if let review { menu.addItem(review) }
        let settings = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        let options = DeferredMenu(title: "Settings")
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settings.submenu = options
        let configItem = MenuTarget.item("Open Config") { [weak self] in self?.openConfig() }
        configItem.keyEquivalent = ","
        options.addItem(configItem)
        options.complete = { [weak self] menu in
            guard let self else { return }
            menu.addItem(self.shortcutsItem())
            let login = MenuTarget.item("Open at Login") { [weak self] in self?.perform(.loginItem(.toggle)) }
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(login)
        }
        menu.addItem(settings)
        menu.addItem(.separator())
        if let notice = statusItem.updateNotice { menu.addItem(notice.menuItem()) }
        menu.addItem(UpdateMenu.item(for: updater.state, check: { [weak self] in
            Task { await self?.checkForUpdates() }
        }, restart: updater.restart))
        let quit = MenuTarget.item("Quit Planets") { NSApp.terminate(nil) }
        quit.keyEquivalent = "q"
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quit)
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            for item in menu.items where item.image != nil { item.preferredImageVisibility = .visible }
        }
        #endif
    }

    private func checkForUpdates() async {
        do {
            let result = try await updater.check { version in
                UpdateMenu.confirm(version)
            }
            if let result { UpdateMenu.show(result, restart: updater.restart) }
        } catch {
            UpdateMenu.showError(error)
        }
    }

    private func showShortcut(for command: Command, on item: NSMenuItem) {
        guard let binding = config.bindings.first(where: { $0.command == command }), binding.chord.key.count == 1 else { return }
        item.keyEquivalent = binding.chord.key
        item.keyEquivalentModifierMask = NSEvent.ModifierFlags(binding.chord.modifiers)
    }

    private func workspaceRows(keeping names: [String]? = nil) -> [WorkspaceMenu.Row] {
        let world = wm.world
        let entries = Dictionary(grouping: WindowFinder.managedEntries(for: wm), by: \.workspace)
        let putAwayNames = Set(wm.awayWindows.values.map(\.workspace))
        return (names ?? workspaceNames()).compactMap { name in
            let windows = entries[name] ?? []
            let away = putAwayNames.contains(name)
            let current = name == world.focusedWorkspaceName
            guard names != nil || !windows.isEmpty || away || current else { return nil }
            return .init(name: name, world: world, windows: windows, fullScreen: wm.showingFullScreen[name], hasAway: away)
        }
    }

    private func workspaceItems() -> [NSMenuItem] {
        let rows = workspaceRows()
        let names = rows.map(\.name)
        let minimized = MinimizedMenu(wm.awayWindows, current: wm.world.focusedWorkspaceName) { [weak self] id, pid in
            guard let self, self.wm.isEnabled, !self.accessibilityLost,
                  let entry = self.wm.awayWindows[id], entry.pid == pid, entry.reason == .minimized else { return }
            self.wm.restore(id)
        }
        let items = WorkspaceMenu.items(rows, refresh: { [weak self] in
            self?.workspaceRows(keeping: names) ?? []
        }) { [weak self] action in
            guard let self else { return }
            switch action {
            case .reorder(let reorder):
                guard !self.accessibilityLost else { return }
                self.wm.reorderWorkspaces(reorder)
                minimized.reorder(reorder)
                self.refreshStatusItem()
            case .switchTo(let name):
                self.perform(.workspace(.named(name)))
            case .open(let entry):
                if let id = self.managedWindow(entry) { self.wm.activate(id) }
            case .move(let entry, let destination):
                if let id = self.managedWindow(entry) { self.wm.moveWindow(id, toWorkspace: destination) }
            }
        }
        return items + minimized.items
    }

    private func managedWindow(_ entry: WindowFinder.Entry) -> WindowID? {
        guard let id = entry.id, wm.isEnabled, !accessibilityLost else { return nil }
        let window = wm.world.windows[id]
        let full = wm.fullScreenWindows[id]
        guard (window?.pid ?? full?.pid) == entry.pid,
              (window?.workspace ?? full?.workspace) == entry.workspace else { return nil }
        return id
    }

    private func putAway(on name: String) -> [(id: WindowID, window: WindowManager.AwayWindow, title: String)] {
        var hiddenApps = Set<pid_t>()
        return wm.awayWindows(on: name).compactMap { id, window in
            let minimized = window.reason == .minimized
            guard minimized || hiddenApps.insert(window.pid).inserted else { return nil }
            return (id, window, minimized && !window.title.isEmpty ? window.title : window.appName)
        }
    }

    private func workspaceNames() -> [String] {
        let order = wm.world.workspaceOrder
        let extra = Set(wm.awayWindows.values.map(\.workspace) + wm.fullScreenWindows.values.map(\.workspace))
            .subtracting(order).subtracting([World.scratchpad])
        return order + extra.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func openConfig() {
        NSWorkspace.shared.open(store.url)
    }

    private func shortcutsItem() -> NSMenuItem {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        var category: String?
        for row in ShortcutSummary.rows(for: config.bindings) {
            if row.category != category {
                if category != nil { submenu.addItem(.separator()) }
                submenu.addItem(.sectionHeader(title: row.category))
                category = row.category
            }
            let item = NSMenuItem(title: row.title, action: nil, keyEquivalent: "")
            item.badge = NSMenuItemBadge(string: row.chords.joined(separator: "  "))
            submenu.addItem(item)
        }
        let item = NSMenuItem(title: "Keyboard Shortcuts", action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

}

@MainActor
final class DeferredMenu: NSMenu, NSMenuDelegate {
    var complete: ((NSMenu) -> Void)?

    override init(title: String) {
        super.init(title: title)
        autoenablesItems = false
        delegate = self
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let build = complete
        complete = nil
        build?(menu)
    }
}

@MainActor
final class MenuTarget: NSObject {
    static let shared = MenuTarget()

    private final class Action {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
    }

    static func item(_ title: String, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = shared
        item.representedObject = Action(action)
        return item
    }

    @objc func run(_ sender: NSMenuItem) {
        (sender.representedObject as? Action)?.run()
    }

    @objc func grantAccess() {
        (NSApp.delegate as? AppDelegate)?.controller.requestAccessibility()
    }
}

extension NSEvent.ModifierFlags {
    init(_ modifiers: Modifiers) {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        self = flags
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var controller: AppController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = AppController()
        controller.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.perform(.menuBar(.on))
        return false
    }
}

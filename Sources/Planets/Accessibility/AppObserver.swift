import AppKit
import ApplicationServices
import PlanetsCore
import PlanetsPrivate
import Synchronization

enum AppEvent: Sendable {
    case discovered([WindowSnapshot], checking: [WindowID: Int])
    case created(WindowSnapshot)
    case destroyed(WindowID)
    case focused(WindowID?)
    case frameChanged(WindowID, CGRect)
    case titleChanged(WindowID, String)
    case minimized(WindowID)
    case fullScreen(WindowID)
    case restored(WindowSnapshot)
    case hidden
    case shown
    case unavailable
}

struct FrameOp: Sendable {
    enum Kind: Sendable { case move, layout, reveal }

    let id: WindowID
    let frame: CGRect
    let kind: Kind

    func apply(known: CGRect?, bounds: () -> CGRect?, move: (CGPoint) -> Bool, resize: (CGSize) -> Bool) -> CGRect {
        switch kind {
        case .move:
            if !move(frame.origin) { _ = move(frame.origin) }
            return CGRect(origin: frame.origin, size: known?.size ?? frame.size)
        case .reveal:
            let actual = bounds()
            let current = actual ?? known
            if current?.size.isClose(to: frame.size) == true {
                if actual?.origin != frame.origin { _ = move(frame.origin) }
                return CGRect(origin: frame.origin, size: current?.size ?? frame.size)
            }
            let accepted = resize(frame.size)
            _ = move(frame.origin)
            if !accepted {
                _ = resize(frame.size)
            } else if let after = bounds(), after.size == current?.size, after.origin == frame.origin {
                _ = resize(frame.size)
            }
        case .layout:
            let current = known == frame ? bounds() : known
            let needsSize = current?.size != frame.size
            let grows = current.map { frame.width > $0.width + 0.5 || frame.height > $0.height + 0.5 } ?? true
            if needsSize, !grows { _ = resize(frame.size) }
            if current?.origin != frame.origin || needsSize && !grows { _ = move(frame.origin) }
            if needsSize, grows { _ = resize(frame.size) }
        }
        return frame
    }
}

final class FocusRequest: Sendable {
    private let cancelled = Mutex(false)
    var isCurrent: Bool { cancelled.withLock { !$0 } }
    func cancel() { cancelled.withLock { $0 = true } }

    func perform(makeMain: () -> AXError, activate: () -> Void, raise: () -> AXError?) -> (AXError, AXError?)? {
        guard isCurrent else { return nil }
        let main = makeMain()
        guard isCurrent else { return nil }
        activate()
        guard isCurrent else { return nil }
        return (main, raise())
    }
}

// SAFETY: Mutable fields are confined to thread; mailbox is Mutex-protected.
final class AppObserver: @unchecked Sendable {
    let pid: pid_t
    let bundleID: String?
    let appName: String

    private let thread: RunLoopThread
    private let app: AXUIElement
    private let send: @Sendable (AppEvent) -> Void
    private var observer: AXObserver?
    private var windows: [WindowID: AXUIElement] = [:]
    private var ids: [AXUIElement: WindowID] = [:]
    private var known: [WindowID: CGRect] = [:]
    private var fullScreen: Set<WindowID> = []
    private var reportedFocus: WindowID?
    private var liveTiles = Set<WindowID>()
    private var enhanced = false
    private var enhancedReadAt: ContinuousClock.Instant?
    private var stopped = false

    init(app: NSRunningApplication, send: @escaping @Sendable (AppEvent) -> Void) {
        pid = app.processIdentifier
        bundleID = app.bundleIdentifier
        appName = app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)"
        self.send = send
        self.app = AXUIElementCreateApplication(pid)
        thread = RunLoopThread(name: "planets.ax.\(appName)")
        AXUIElementSetMessagingTimeout(self.app, 1.0)
    }

    func start() {
        thread.perform { [self] in setUp(attempt: 0) }
    }

    func stop() {
        thread.perform { [self] in
            stopped = true
            if let observer {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            observer = nil
            windows = [:]
            ids = [:]
        }
        thread.stop()
    }

    private static let appNotifications = [
        kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
        kAXWindowMovedNotification, kAXWindowResizedNotification,
        kAXApplicationHiddenNotification, kAXApplicationShownNotification,
    ]

    private static let windowNotifications = [
        kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification, kAXTitleChangedNotification,
    ]

    private var refcon: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    private func setUp(attempt: Int) {
        guard !stopped else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, axCallback, &created) == .success, let created else {
            retry(after: attempt)
            return
        }
        var ready = true
        for name in Self.appNotifications {
            let error = AXObserverAddNotification(created, app, name as CFString, refcon)
            if error == .cannotComplete || error == .notImplemented { ready = false; break }
        }
        guard ready else {
            for name in Self.appNotifications { AXObserverRemoveNotification(created, app, name as CFString) }
            retry(after: attempt)
            return
        }
        AXObserverAddNotification(created, app, kAXMainWindowChangedNotification as CFString, refcon)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        scan()
    }

    private func retry(after attempt: Int) {
        let delays: [Double] = [0.1, 0.25, 0.5, 1, 2, 4]
        guard attempt < delays.count else {
            send(.unavailable)
            return
        }
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delays[attempt]) { [self] in
            thread.perform { [self] in setUp(attempt: attempt + 1) }
        }
    }

    func trackResize(of tiles: Set<WindowID>) {
        thread.perform { [self] in
            for id in liveTiles where !tiles.contains(id) {
                guard let frame = windows[id]?.frame else { continue }
                known[id] = frame
                send(.frameChanged(id, frame))
            }
            liveTiles = tiles
        }
    }

    func rescan(checking: [WindowID: Int] = [:]) {
        thread.perform { [self] in
            guard observer != nil else { return }
            scan(checking: checking)
        }
    }

    private func scan(checking: [WindowID: Int] = [:]) {
        let start = ContinuousClock.now
        defer { trace("ax \(appName): scan took \(Self.milliseconds(since: start))") }
        var snapshots: [WindowSnapshot] = []
        var seen = Set<WindowID>()
        guard let elements = app.elementsIfAvailable(kAXWindowsAttribute) else { return }
        for element in elements {
            guard let id = element.windowID else { continue }
            seen.insert(id)
            track(element, id: id)
            snapshots.append(snapshot(element, id: id))
        }
        for id in windows.keys where !seen.contains(id) {
            if Spaces.space(of: id) != nil { continue }
            untrack(id)
        }
        send(.discovered(snapshots, checking: checking))
        readEnhancedUI()
    }

    private func track(_ element: AXUIElement, id: WindowID) {
        guard windows[id] != element else { return }
        untrack(id)
        windows[id] = element
        ids[element] = id
        AXUIElementSetMessagingTimeout(element, 1.0)
        if let observer {
            for name in Self.windowNotifications {
                AXObserverAddNotification(observer, element, name as CFString, refcon)
            }
        }
    }

    private func untrack(_ id: WindowID) {
        guard let element = windows.removeValue(forKey: id) else { return }
        ids[element] = nil
        known[id] = nil
        fullScreen.remove(id)
        if let observer {
            for name in Self.windowNotifications {
                AXObserverRemoveNotification(observer, element, name as CFString)
            }
        }
    }

    private func snapshot(_ element: AXUIElement, id: WindowID) -> WindowSnapshot {
        let (kind, subrole, isFullScreen, isMinimized) = WindowClassifier.classify(element)
        let frame = element.frame ?? .zero
        known[id] = frame
        if isFullScreen { fullScreen.insert(id) } else { fullScreen.remove(id) }
        return WindowSnapshot(id: id, title: element.string(kAXTitleAttribute) ?? "", frame: frame, kind: kind, subrole: subrole, isFullScreen: isFullScreen, isMinimized: isMinimized)
    }

    fileprivate func handle(_ element: AXUIElement, _ notification: String) {
        guard !stopped else { return }
        switch notification {
        case kAXWindowCreatedNotification:
            guard let id = element.windowID else { return }
            track(element, id: id)
            send(.created(snapshot(element, id: id)))
        case kAXUIElementDestroyedNotification:
            guard let id = ids[element] else { return }
            untrack(id)
            send(.destroyed(id))
        case kAXFocusedWindowChangedNotification:
            reportFocus(element.windowID ?? app.element(kAXFocusedWindowAttribute)?.windowID)
        case kAXMainWindowChangedNotification:
            guard element.windowID != reportedFocus else { return }
            let id = app.element(kAXFocusedWindowAttribute)?.windowID
            if id != reportedFocus { reportFocus(id) }
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            guard let id = ids[element] ?? element.windowID, windows[id] != nil else { return }
            if liveTiles.contains(id) {
                var frame = CGRect.zero
                if planets_window_bounds(id, &frame), known[id] != frame {
                    known[id] = frame
                    send(.frameChanged(id, frame))
                }
                return
            }
            guard let frame = element.frame else { return }
            known[id] = frame
            if notification == kAXWindowResizedNotification || fullScreen.contains(id) {
                let isFullScreen = element.bool("AXFullScreen") == true
                if isFullScreen != fullScreen.contains(id) {
                    if isFullScreen {
                        fullScreen.insert(id)
                        send(.fullScreen(id))
                    } else {
                        fullScreen.remove(id)
                        send(.restored(snapshot(element, id: id)))
                    }
                    return
                }
                if isFullScreen { return }
            }
            send(.frameChanged(id, frame))
        case kAXTitleChangedNotification:
            guard let id = ids[element] else { return }
            send(.titleChanged(id, element.string(kAXTitleAttribute) ?? ""))
        case kAXWindowMiniaturizedNotification:
            guard let id = ids[element] else { return }
            send(.minimized(id))
        case kAXWindowDeminiaturizedNotification:
            guard let id = ids[element] else { return }
            send(.restored(snapshot(element, id: id)))
        case kAXApplicationHiddenNotification:
            send(.hidden)
        case kAXApplicationShownNotification:
            send(.shown)
        default:
            break
        }
    }

    func apply(_ ops: [FrameOp], done: @escaping @Sendable (Duration) -> Void) {
        let ids = Set(ops.map(\.id))
        let schedule = mailbox.withLock { box in
            box.ops.removeAll { ids.contains($0.id) }
            box.ops += ops
            box.waiting.append(done)
            defer { box.scheduled = true }
            return !box.scheduled
        }
        if schedule { thread.perform { [self] in drain() } }
    }

    private struct Mailbox {
        var ops: [FrameOp] = []
        var waiting: [@Sendable (Duration) -> Void] = []
        var scheduled = false
    }
    private let mailbox = Mutex(Mailbox())

    private func drain() {
        let (ops, waiting) = mailbox.withLock { box in
            defer { box = Mailbox() }
            return (box.ops, box.waiting)
        }
        let start = ContinuousClock.now
        if enhanced { app.set("AXEnhancedUserInterface", false) }
        for op in ops {
            guard let element = windows[op.id] else { continue }
            func bounds() -> CGRect? {
                var actual = CGRect.zero
                return planets_window_bounds(op.id, &actual) ? actual : nil
            }
            known[op.id] = op.apply(known: known[op.id], bounds: bounds,
                                    move: { element.setPosition($0) == .success }, resize: { element.setSize($0) == .success })
            if liveTiles.contains(op.id), let frame = bounds() { send(.frameChanged(op.id, frame)) }
        }
        if enhanced { app.set("AXEnhancedUserInterface", true) }
        trace("ax \(appName): \(ops.count) op(s) for \(waiting.count) batch(es) took \(Self.milliseconds(since: start))")
        let duration = ContinuousClock.now - start
        for done in waiting { done(duration) }
        readEnhancedUI()
    }

    private func readEnhancedUI() {
        if let at = enhancedReadAt, ContinuousClock.now - at < .seconds(2) { return }
        enhancedReadAt = .now
        enhanced = app.bool("AXEnhancedUserInterface") == true
    }

    func focus(_ id: WindowID, raise: Bool, request: FocusRequest = FocusRequest(), onMiss: (@MainActor @Sendable () -> Void)? = nil) {
        thread.perform { [self] in
            guard let element = windows[id], !stopped else {
                if let onMiss { DispatchQueue.main.async(execute: onMiss) }
                return
            }
            let result = request.perform(makeMain: { element.set(kAXMainAttribute, true) }, activate: {
                guard planets_front_process() != pid, app.set(kAXFrontmostAttribute, true) != .success else { return }
                let pid = self.pid
                DispatchQueue.main.async {
                    if request.isCurrent { NSRunningApplication(processIdentifier: pid)?.activate() }
                }
            }, raise: { raise ? element.perform(kAXRaiseAction) : nil })
            guard let (main, raised) = result else { return }
            if let onMiss, main != .success, raised != .success { DispatchQueue.main.async(execute: onMiss) }
            trace("ax \(appName) focus \(id) main \(main.rawValue) raise \(raised?.rawValue ?? -1)")
        }
    }

    func unminimize(_ id: WindowID) {
        thread.perform { [self] in windows[id]?.set(kAXMinimizedAttribute, false) }
    }

    func raise(_ id: WindowID) {
        thread.perform { [self] in windows[id]?.perform(kAXRaiseAction) }
    }

    func close(_ id: WindowID) {
        thread.perform { [self] in
            windows[id]?.element(kAXCloseButtonAttribute)?.perform(kAXPressAction)
        }
    }

    func reportWindow(_ id: WindowID) {
        thread.perform { [self] in
            guard let element = windows[id] else { return }
            let start = ContinuousClock.now
            let snapshot = snapshot(element, id: id)
            trace("ax \(appName): looking at \(id) took \(Self.milliseconds(since: start))")
            send(.created(snapshot))
        }
    }

    func reportFocusedWindow() {
        thread.perform { [self] in
            let start = ContinuousClock.now
            let id = app.element(kAXFocusedWindowAttribute)?.windowID
            trace("ax \(appName): asking for focus took \(Self.milliseconds(since: start))")
            reportFocus(id)
        }
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> String {
        (ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))
    }

    private func reportFocus(_ id: WindowID?) {
        reportedFocus = id
        send(.focused(id))
    }
}

// SAFETY: AXObserver source is removed on thread in stop() before deallocation.
private func axCallback(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    Unmanaged<AppObserver>.fromOpaque(refcon).takeUnretainedValue().handle(element, notification as String)
}

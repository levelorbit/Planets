import AppKit
import PlanetsCore
import PlanetsPrivate
import SwiftUI

@MainActor @Observable
final class Lab: NSObject, NSApplicationDelegate {
    let manager: WindowManager
    var windows = [NSWindow]()
    var panel: NSPanel!
    var workspace = "1"
    var results: [Result] = []
    var running = false
    var detail = "Starting windows…"
    var area = CGRect.zero

    struct Result: Identifiable {
        let id = UUID()
        let name: String
        let passed: Bool
    }

    override init() {
        var config = Config()
        config.workspaces = ["1", "2"]
        config.rules = [WindowRule(title: "Planets Lab", ignore: true), WindowRule(title: "03", workspace: "2")]
        manager = WindowManager(config: config)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.main else { return NSApp.terminate(nil) }
        NSWindow.allowsAutomaticWindowTabbing = false
        let frame = screen.visibleFrame.insetBy(dx: 16, dy: 16)
        let width = min(frame.width - 324, 1080)
        let height = min(frame.height, 680)
        let x = frame.midX - (width + 324) / 2
        let y = frame.midY - height / 2
        area = Displays.toGlobal(CGRect(x: x, y: y, width: width, height: height).integral)
        for i in 1...3 {
            let rect = CGRect(x: x + CGFloat(i) * 36, y: y + CGFloat(i) * 30, width: 320, height: 300)
            let window = NSWindow(contentRect: rect, styleMask: [.titled, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Tile 0\(i)"
            window.isReleasedWhenClosed = false
            let color = [Color(red: 0.77, green: 0.88, blue: 1), Color(red: 0.94, green: 0.83, blue: 1), Color(red: 0.72, green: 0.94, blue: 0.85)][i-1]
            window.contentView = NSHostingView(rootView: Tile(number: i, color: color))
            NotificationCenter.default.addObserver(self, selector: #selector(resizeStarted), name: NSWindow.willStartLiveResizeNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(resizeEnded), name: NSWindow.didEndLiveResizeNotification, object: window)
            windows.append(window)
            window.orderFront(nil)
            window.collectionBehavior = .fullScreenPrimary
        }
        panel = NSPanel(contentRect: NSRect(x: x + width + 10, y: y + height - 554, width: 314, height: 520),
                        styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Planets Lab"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.contentView = NSHostingView(rootView: Dashboard(lab: self))
        panel.orderFront(nil)
        NotificationCenter.default.addObserver(self, selector: #selector(quit), name: NSWindow.willCloseNotification, object: panel)
        NSApp.activate()
        windows[0].makeKeyAndOrderFront(nil)
        manager.onChange = { [weak self] _ in
            guard let self else { return }
            self.workspace = self.manager.world.focusedWorkspaceName ?? "1"
            if !self.running && self.results.isEmpty { self.detail = "\(self.manager.world.windows.count) tiles  ·  \(self.manager.fullScreenWindows.count) full screen" }
        }
        if CommandLine.arguments.contains("--check") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.run(fullScreen: CommandLine.arguments.contains("--full-screen")) }
        }
        manager.startLab(on: Monitor(id: Displays.id(of: screen), name: "Lab", frame: Displays.toGlobal(screen.frame), visibleFrame: area, isMain: true))
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self else { return event }
            let point = Displays.toGlobal(NSEvent.mouseLocation)
            switch event.type {
            case .leftMouseDown: self.manager.pointerDown(at: point)
            case .leftMouseDragged: self.manager.pointerMoved(to: point)
            case .leftMouseUp: self.manager.pointerUp(at: point)
            case .keyDown where event.modifierFlags.contains(.command):
                switch event.charactersIgnoringModifiers {
                case "q": self.quit()
                case "l": self.panel.makeKeyAndOrderFront(nil)
                case "r": self.run()
                case "1", "2": self.select(event.charactersIgnoringModifiers!)
                case "f": self.run(fullScreen: true)
                default: return event
                }
                return nil
            default: break
            }
            return event
        }
    }

    @objc func resizeStarted(_ note: Notification) {
        if let window = note.object as? NSWindow { manager.beginLiveResize(WindowID(window.windowNumber)) }
    }

    @objc func resizeEnded() { manager.pointerUp(at: Displays.toGlobal(NSEvent.mouseLocation)) }

    @objc func quit() { NSApp.terminate(nil) }

    func select(_ name: String) {
        manager.perform(.workspace(.named(name)))
    }

    func run(fullScreen: Bool = false) {
        guard !running else { return }
        if fullScreen, Spaces.isOnFullScreenSpace(WindowID(windows[1].windowNumber)) {
            detail = "Reopen Lab on a desktop to test full screen."
            if CommandLine.arguments.contains("--check") {
                print(detail)
                exit(2)
            }
            return
        }
        if !NSApp.isActive { _ = planets_activate_process(getpid()) }
        running = true
        results = []
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            windows[0].makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(150))
            await checks(fullScreen: fullScreen)
            running = false
            detail = "\(results.filter(\.passed).count) of \(results.count) checks passed"
            panel.makeKeyAndOrderFront(nil)
            if CommandLine.arguments.contains("--check") {
                print(detail)
                exit(results.allSatisfy(\.passed) ? 0 : 1)
            }
        }
    }
}

struct Tile: View {
    let number: Int
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                color
                VStack(spacing: 8) {
                    Text("0\(number)").font(.system(size: min(110, geometry.size.width / 3, geometry.size.height / 3), weight: .medium, design: .rounded))
                    Text("\(Int(geometry.size.width)) × \(Int(geometry.size.height)) pt").font(.system(.body, design: .monospaced))
                }
                .foregroundStyle(.black.opacity(0.72))
            }
        }
    }
}

struct Dashboard: View {
    let lab: Lab

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Planets Lab", systemImage: "circle.hexagongrid").font(.title.bold())
            Text(lab.detail).foregroundStyle(.secondary).monospacedDigit()
            VStack(spacing: 10) {
                HStack {
                    ForEach(["1", "2"], id: \.self) { name in
                        Button { lab.select(name) } label: {
                            Text("Workspace \(name)").frame(maxWidth: .infinity)
                        }.tint(lab.workspace == name ? .accentColor : .secondary)
                    }
                }
                HStack {
                    Button("Balance") { lab.manager.perform(.balance) }
                    Button("Rotate split") { lab.manager.perform(.toggleSplit) }
                    Button("Focus next") { lab.manager.perform(.focusCycle(forward: true)) }
                }
                Divider()
                Button { lab.run() } label: {
                    Label("Run checks", systemImage: "play.fill").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                Button("Test full-screen round trip") { lab.run(fullScreen: true) }
            }.disabled(lab.running)
            if lab.results.isEmpty {
                Text("Drag a shared edge to resize or drag a title bar to swap tiles. Use ⌘1 and ⌘2 to switch workspaces.")
                Text("⌘R runs the checks. ⌘F also enters a temporary full-screen Space.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(lab.results) { result in
                            HStack {
                                Image(systemName: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(result.passed ? Color.green : .red)
                                Text(result.name).monospacedDigit()
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            Divider()
            HStack {
                Text("Only Lab windows").foregroundStyle(.secondary)
                Spacer()
                Button("Quit Lab") { lab.quit() }
            }
        }.padding(18).frame(width: 314, height: 520)
    }
}

let app = NSApplication.shared
let lab = Lab()
app.setActivationPolicy(.accessory)
app.delegate = lab
app.run()

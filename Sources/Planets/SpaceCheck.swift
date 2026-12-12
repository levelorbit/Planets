import AppKit
import PlanetsPrivate

@MainActor
final class SpaceCheck: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await run() }
    }

    private func run() async {
        guard CGPreflightPostEventAccess(), NSScreen.screens.count == 1,
              let desktop = Spaces.display(), desktop.ids.count == 1, !desktop.currentIsFullScreen else {
            print("Space check needs Accessibility access, one display, and one desktop with no full-screen apps.")
            exit(2)
        }
        let windows = ["Desktop", "Full screen"].map { title in
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 300),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.title = "Planets Lab — " + title
            window.collectionBehavior = .fullScreenPrimary
            window.center()
            window.makeKeyAndOrderFront(nil)
            return window
        }
        NSApp.activate()
        let full = windows[1]
        try? await Task.sleep(for: .milliseconds(350))
        full.toggleFullScreen(nil)
        try? await Task.sleep(for: .milliseconds(1100))
        var passed = 0
        for window in windows {
            guard NSApp.isActive, let display = Spaces.display(), display.ids.count == 2,
                  let target = Spaces.space(of: CGWindowID(window.windowNumber)), target != display.current,
                  Set(windows.compactMap { Spaces.space(of: CGWindowID($0.windowNumber)) }) == Set(display.ids) else { break }
            let start = ContinuousClock.now
            guard await Spaces.cut(to: target, on: display, activating: getpid()) else {
                print("\(window.title) missed the 100 ms deadline")
                break
            }
            let ms = Int((ContinuousClock.now - start) / .milliseconds(1))
            window.makeKeyAndOrderFront(nil)
            while !window.isKeyWindow && ContinuousClock.now - start < .milliseconds(300) {
                try? await Task.sleep(for: .milliseconds(3))
            }
            let keyMS = Int((ContinuousClock.now - start) / .milliseconds(1))
            try? await Task.sleep(for: .milliseconds(300))
            let arrived = planets_active_space() == target && window.isKeyWindow && NSApp.isActive
            print("\(window.title) · Space \(ms) ms · focus \(keyMS) ms · \(arrived ? "ready" : "missed")")
            guard arrived else { break }
            if keyMS < 100 { passed += 1 }
        }
        if full.styleMask.contains(.fullScreen) { full.toggleFullScreen(nil) }
        try? await Task.sleep(for: .milliseconds(850))
        print("\(passed)/2 instant switches")
        exit(passed == 2 ? 0 : 1)
    }
}

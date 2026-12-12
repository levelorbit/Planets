import AppKit
import PlanetsCore
import PlanetsPrivate

enum Spaces {
    struct Display {
        var ids: [UInt64]
        var fullScreen: [Bool]
        var current: UInt64

        var currentIndex: Int? { ids.firstIndex(of: current) }
        var currentIsFullScreen: Bool { currentIndex.map { fullScreen[$0] } ?? false }
    }

    static let syntheticMarker: Int64 = 0x7465_7272_61

    static func display(of space: UInt64 = 0) -> Display? {
        var ids = [UInt64](repeating: 0, count: 64)
        var fullScreen = [Bool](repeating: false, count: 64)
        var current: UInt64 = 0
        let count = Int(planets_display_spaces(space, &ids, &fullScreen, 64, &current))
        guard count > 0 else { return nil }
        return Display(ids: Array(ids.prefix(count)), fullScreen: Array(fullScreen.prefix(count)), current: current)
    }

    static func space(of window: WindowID) -> UInt64? {
        let space = planets_window_space(window)
        return space == 0 ? nil : space
    }

    static func isOnFullScreenSpace(_ window: WindowID) -> Bool {
        guard let space = space(of: window), let display = display(of: space), let index = display.ids.firstIndex(of: space) else { return false }
        return display.fullScreen[index]
    }

    static var fullScreenInFront: Bool {
        display()?.currentIsFullScreen ?? false
    }

    @MainActor private static var navigation: Task<Void, Never>?
    @MainActor static var isMoving: Bool { navigation != nil }

    @MainActor static func cancel() {
        navigation?.cancel()
        navigation = nil
    }

    @MainActor private final class Attempt {
        var missed = false
    }

    static func gesture(rightward: Bool) -> [CGEvent]? {
        var events = [CGEvent]()
        for phase in [CGGesturePhase.began, .changed, .ended] {
            guard let dock = planets_create_dock_event(phase, rightward),
                  let frame = CGEvent(source: nil), let type = CGEventType(rawValue: 29) else { return nil }
            frame.type = type
            events.append(dock)
            events.append(frame)
        }
        return events
    }

    @MainActor static func cut(to target: UInt64, on display: Display, activating pid: pid_t?) async -> Bool {
        #if PLANETS_LAB
        return false
        #else
        guard NSScreen.screens.count == 1, let from = display.currentIndex,
              let to = display.ids.firstIndex(of: target), from != to,
              planets_active_space() == display.current, let events = gesture(rightward: to > from) else { return false }
        for event in events {
            event.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            event.post(tap: .cghidEventTap)
        }
        let until = ContinuousClock.now + .milliseconds(100)
        while !Task.isCancelled, planets_active_space() == display.current, ContinuousClock.now < until {
            try? await Task.sleep(for: .milliseconds(4))
        }
        guard !Task.isCancelled, planets_active_space() == target else { return false }
        if let pid, planets_front_process() != pid { _ = planets_activate_process(pid) }
        return true
        #endif
    }

    @MainActor static func show(_ target: UInt64?, window: WindowID?, observer: AppObserver?,
                                completion: @escaping @MainActor (Bool) -> Void) {
        cancel()
        let attempt = Attempt()
        func focus() {
            if let window, let observer {
                observer.focus(window, raise: true) { attempt.missed = true }
            } else {
                attempt.missed = true
            }
        }
        guard let target, let display = display(of: target) else { focus(); return completion(false) }
        guard display.current != target else { focus(); return completion(true) }
        navigation = Task {
            var current = display
            let deadline = ContinuousClock.now + .seconds(5)
            while !Task.isCancelled, ContinuousClock.now < deadline, let from = current.currentIndex,
                  let to = current.ids.firstIndex(of: target), from != to {
                if await cut(to: target, on: current, activating: observer?.pid) {
                    navigation = nil
                    if current.fullScreen[to] { focus() }
                    completion(true)
                    return
                }
                guard !Task.isCancelled, let updated = Spaces.display(of: target), updated.ids == current.ids,
                      let next = updated.currentIndex, abs(next - to) < abs(from - to) else { break }
                current = updated
            }
            guard !Task.isCancelled else { return }
            focus()
            var nextStep = ContinuousClock.now + .milliseconds(480)
            var retries = 0
            while !Task.isCancelled, ContinuousClock.now < deadline {
                let active = planets_active_space()
                if active == target { break }
                if attempt.missed || ContinuousClock.now >= nextStep {
                    attempt.missed = false
                    guard let visible = Spaces.display(of: target), visible.current == active,
                          let index = visible.currentIndex, let destination = visible.ids.firstIndex(of: target),
                          let key = Shortcut(rightward: destination > index) else { break }
                    if current.current != active { retries = 0; current = visible }
                    guard retries < 2 else { break }
                    key.press()
                    retries += 1
                    nextStep = .now + .milliseconds(480)
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
            guard !Task.isCancelled else { return }
            navigation = nil
            completion(planets_active_space() == target || Spaces.display(of: target)?.current == target)
        }
    }

    struct Shortcut {
        var key: CGKeyCode
        var flags: CGEventFlags

        init?(rightward: Bool) {
            let id = rightward ? "81" : "79"
            let all = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
            let entry = all?[id] as? [String: Any]
            if let enabled = entry?["enabled"] as? NSNumber, !enabled.boolValue { return nil }
            if let parameters = (entry?["value"] as? [String: Any])?["parameters"] as? [NSNumber], parameters.count == 3 {
                guard let code = CGKeyCode(exactly: parameters[1].intValue), code < 128 else { return nil }
                key = code
                flags = CGEventFlags(rawValue: parameters[2].uint64Value)
            } else {
                key = rightward ? 124 : 123
                flags = .maskControl
            }
            if key == 123 || key == 124 { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        }

        func press() {
            #if !PLANETS_LAB
            guard let source = CGEventSource(stateID: .privateState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return }
            for event in [down, up] {
                event.flags = flags
                event.setIntegerValueField(.eventSourceUserData, value: Spaces.syntheticMarker)
                event.post(tap: .cghidEventTap)
            }
            #endif
        }
    }
}

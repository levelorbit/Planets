import AppKit
import PlanetsCore
import PlanetsPrivate

extension Lab {
    func checks(fullScreen: Bool) async {
        func check(_ name: String, _ ok: Bool) {
            trace("\(name) active \(NSApp.isActive) key \(NSApp.keyWindow?.title ?? "-") main \(NSApp.mainWindow?.title ?? "-") front \(manager.frontFullScreenWindow() ?? 0) moving \(Spaces.isMoving)")
            results.append(Result(name: name, passed: ok))
            print("\(ok ? "PASS" : "FAIL")  \(name)")
        }
        let ids = windows.map { WindowID($0.windowNumber) }
        func bounds(_ id: WindowID) -> CGRect {
            var frame = CGRect.zero
            return planets_window_bounds(id, &frame) ? frame : .null
        }
        func visible(_ id: WindowID) -> Bool { area.contains(bounds(id).center) }
        func wait(_ seconds: Double = 1.5, until condition: () -> Bool) async -> Bool {
            let deadline = ContinuousClock.now + .seconds(seconds)
            repeat {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(6))
            } while ContinuousClock.now < deadline
            return condition()
        }
        detail = "Checking layout"
        select("1")
        manager.perform(.balance)
        let pair = Array(ids.prefix(2))
        guard await wait(until: { pair.allSatisfy(visible) && !visible(ids[2]) && self.manager.world.windows.count == 3 }) else {
            check("Three windows on two workspaces", false)
            return
        }
        let first = pair[0], second = pair[1]
        let aligned = await wait {
            var model = self.manager.world
            let placements = model.placements()
            return pair.allSatisfy { id in
                guard case .frame(let frame) = placements[id] else { return false }
                return bounds(id).isClose(to: frame)
            }
        }
        let baseline = bounds(first)
        trace("baseline \(baseline)")
        check("Separate tiles", aligned && !bounds(first).intersects(bounds(second)))
        let panels = WindowFinder.discover(excluding: Set(ids), config: Config(), onlyPID: getpid())
        check("Find accessory panel", panels.contains { $0.id == WindowID(panel.windowNumber) })
        manager.activate(second)
        check("Keyboard focus", await wait { self.windows[1].isKeyWindow })
        let horizontal = abs(baseline.midX - bounds(second).midX) > 5
        manager.perform(.resize(horizontal ? .width : .height, 64))
        check("Resize by 64 pt", await wait {
            let current = bounds(first)
            return horizontal ? abs(current.width - baseline.width + 64) < 2 : abs(current.height - baseline.height + 64) < 2
        })
        manager.perform(.balance)
        check("Restore split", await wait { bounds(first).isClose(to: baseline) })
        trace("restored \(bounds(first))")
        let start = bounds(first)
        let neighbor = bounds(second)
        manager.beginLiveResize(first)
        var followed = true
        for delta: CGFloat in [36, 72, -36, 0] {
            var frame = start
            if horizontal {
                frame.size.width += delta
                if start.midX > neighbor.midX { frame.origin.x -= delta }
            } else {
                frame.size.height += delta
                if start.midY > neighbor.midY { frame.origin.y -= delta }
            }
            windows[0].setFrame(Displays.toAppKit(frame), display: true)
            let moved = await wait(0.4) {
                self.manager.pointerMoved(to: frame.center)
                let other = bounds(second)
                return horizontal ? abs(other.width - neighbor.width + delta) < 2 : abs(other.height - neighbor.height + delta) < 2
            }
            if !moved { followed = false }
        }
        manager.pointerUp(at: start.center)
        check("Shared edge and reversal", followed && bounds(first).isClose(to: start))
        let edge = horizontal
            ? CGPoint(x: start.midX < neighbor.midX ? start.maxX : start.minX, y: start.midY)
            : CGPoint(x: start.midX, y: start.midY < neighbor.midY ? start.maxY : start.minY)
        manager.pointerDown(at: edge)
        manager.beginLiveResize(first)
        var misses = 0
        var worst: CGFloat = 0
        let interval = Duration.seconds(1.0 / Double(windows[0].screen?.maximumFramesPerSecond ?? 60))
        for i in 1...32 {
            let delta = CGFloat(min(i, 32 - i)) * 5
            var frame = start
            var pointer = edge
            if horizontal {
                frame.size.width += delta
                if start.midX > neighbor.midX { frame.origin.x -= delta }
                pointer.x += start.midX > neighbor.midX ? -delta : delta
            } else {
                frame.size.height += delta
                if start.midY > neighbor.midY { frame.origin.y -= delta }
                pointer.y += start.midY > neighbor.midY ? -delta : delta
            }
            manager.pointerMoved(to: pointer)
            windows[0].setFrame(Displays.toAppKit(frame), display: true)
            try? await Task.sleep(for: interval)
            let other = bounds(second)
            let error = abs(horizontal ? other.width - neighbor.width + delta : other.height - neighbor.height + delta)
            if error > 1 { misses += 1 }
            worst = max(worst, error)
        }
        manager.pointerUp(at: edge)
        let returned = await wait { bounds(second).isClose(to: neighbor) && bounds(first).isClose(to: start) }
        check("Drag · \(misses)/32 late · \(Int(worst)) pt max", returned && worst <= 10 && misses <= 4)
        detail = "Checking rapid switches"
        var gaps = 0, mixed = 0, switches = 0
        let samples = pair.flatMap { id in
            let rect = bounds(id).insetBy(dx: 8, dy: 8)
            return [rect.center, rect.origin, CGPoint(x: rect.maxX, y: rect.maxY)]
        }
        var times = [Int]()
        var sizes: [WindowID: (frame: CGSize, content: CGSize)] = [:]
        for (index, id) in pair.enumerated() {
            if let content = windows[index].contentView?.bounds.size { sizes[id] = (bounds(id).size, content) }
        }
        var resized = Set<WindowID>()
        func sample(_ step: Int) {
            let stack = NSApp.orderedWindows.map { WindowID($0.windowNumber) }.filter(ids.contains).map { ($0, bounds($0)) }
            for (id, frame) in stack where area.contains(frame.center) {
                guard let expected = sizes[id], let index = ids.firstIndex(of: id) else { continue }
                let content = windows[index].contentView?.bounds.size
                if frame.size != expected.frame || content != expected.content { resized.insert(id) }
            }
            let hits = samples.compactMap { point in stack.first { $0.1.contains(point) }?.0 }
            if hits.count != samples.count { gaps += 1 }
            if hits.contains(ids[2]), hits.contains(where: pair.contains) {
                trace("mixed step \(step) \(stack) \(hits)")
                mixed += 1
            }
        }
        for step in 0..<12 {
            let start = ContinuousClock.now
            let single = step.isMultiple(of: 2)
            select(single ? "2" : "1")
            let settled = await wait(0.65) {
                sample(step)
                return self.workspace == (single ? "2" : "1") && visible(ids[2]) == single && pair.allSatisfy { visible($0) != single }
            }
            if step == 0, settled, let content = windows[2].contentView?.bounds.size {
                sizes[ids[2]] = (bounds(ids[2]).size, content)
            }
            if settled { switches += 1 }
            times.append(Int((ContinuousClock.now - start) / .milliseconds(1)))
            if !settled { break }
        }
        check("\(switches)/12 switches · max \(times.max() ?? 0) ms", switches == 12)
        guard switches == 12 else { select("1"); return }
        for step in 0..<11 {
            let end = ContinuousClock.now + .milliseconds(step == 10 ? 650 : 40)
            select(step.isMultiple(of: 2) ? "2" : "1")
            repeat {
                sample(step + 12)
                try? await Task.sleep(for: .milliseconds(4))
            } while ContinuousClock.now < end
        }
        check("40 ms switches finish on 2", workspace == "2" && windows[2].isKeyWindow && visible(ids[2]) && !pair.contains(where: visible))
        select("1")
        guard await wait(until: { self.workspace == "1" && pair.allSatisfy(visible) && !visible(ids[2]) }) else {
            check("Back to workspace 1", false)
            return
        }
        check("\(gaps) uncovered · \(mixed) mixed samples", switches == 12 && gaps == 0 && mixed == 0)
        check("Stable window and content sizes", switches == 12 && sizes.count == ids.count && resized.isEmpty)
        detail = "Recovering a minimised tile"
        let original = pair.map(bounds)
        windows[1].miniaturize(nil)
        let found = await wait { self.manager.awayWindows[second]?.reason == .minimized }
        if found { manager.restore(second) }
        else { windows[1].deminiaturize(nil) }
        let restored = await wait {
            self.manager.awayWindows[second] == nil && self.windows[1].isKeyWindow &&
                zip(pair, original).allSatisfy { bounds($0).isClose(to: $1) }
        }
        check("Recover minimised tile", found && restored)
        guard restored else { return }
        detail = "Checking tab drags"
        enum Drop { case transfer, tabGroup, detach }
        let originalOrder = manager.world.focusedWorkspace?.tiled ?? []
        for drop in [Drop.transfer, .tabGroup, .detach] {
            let tile = bounds(second)
            let target = bounds(first)
            let preview = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 240),
                                   styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            preview.title = "Dragged tab"
            preview.isReleasedWhenClosed = false
            preview.animationBehavior = .none
            preview.setFrameOrigin(Displays.toAppKit(tile).origin)
            let source = CGPoint(x: tile.midX, y: tile.minY + 25)
            let destination = CGPoint(x: target.midX, y: target.minY + 25)
            manager.pointerDown(at: source)
            manager.pointerMoved(to: destination)
            preview.makeKeyAndOrderFront(nil)
            let id = WindowID(preview.windowNumber)
            let initial = preview.frame
            let disturbed = await wait(0.3) {
                self.manager.world.windows[id] != nil || !preview.frame.isClose(to: initial)
                    || !bounds(first).isClose(to: target) || !bounds(second).isClose(to: tile)
            }
            trace("drag preview \(id) managed \(manager.world.windows[id] != nil) during drag, moved \(preview.frame != initial)")
            manager.pointerUp(at: destination)
            if drop == .detach {
                let tiled = await wait { self.manager.world.focusedWorkspace?.tiled.contains(id) == true }
                check("Detached tab tiles after release", !disturbed && tiled)
                preview.close()
            } else {
                try? await Task.sleep(for: .milliseconds(40))
                let tiledEarly = manager.world.windows[id] != nil
                if drop == .tabGroup {
                    windows[0].addTabbedWindow(preview, ordered: .above)
                    preview.makeKeyAndOrderFront(nil)
                    let expected = originalOrder.map { $0 == first ? id : $0 }
                    let grouped = await wait {
                        self.manager.world.focusedWorkspace?.tiled == expected &&
                            self.windows[0].tabbedWindows?.count == 2 &&
                            bounds(id).isClose(to: target) && bounds(second).isClose(to: tile)
                    }
                    check("AppKit tab inherits destination tile", !disturbed && !tiledEarly && grouped)
                }
                preview.close()
                windows[0].makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(200))
                if drop == .transfer {
                    check("Tab transfer keeps both tiles still", !disturbed && !tiledEarly && manager.world.windows[id] == nil)
                }
            }
            let back = await wait {
                self.manager.world.windows.count == 3 && self.manager.world.focusedWorkspace?.tiled == originalOrder &&
                    bounds(first).isClose(to: target) && bounds(second).isClose(to: tile)
            }
            if !back { return check("Restore tiles after tab drag", false) }
        }
        guard fullScreen else { return }
        detail = "Checking full screen"
        manager.activate(first)
        guard await wait(until: { self.windows[0].isKeyWindow }) else { return check("Select first tile", false) }
        let before = pair.map(bounds)
        let window = windows[0]
        let home = Spaces.space(of: second)
        trace("lab home \(home ?? 0) active \(planets_active_space()) full \(Spaces.fullScreenInFront)")
        window.toggleFullScreen(nil)
        let entered = await wait(4) { self.manager.frontFullScreenWindow() == first }
        try? await Task.sleep(for: .milliseconds(800))
        if entered {
            let out = ContinuousClock.now
            manager.cycleAcrossSpaces(to: second)
            let left = await wait(3) { !Spaces.isMoving && planets_active_space() == home && self.windows[1].isKeyWindow }
            let outMS = Int((ContinuousClock.now - out) / .milliseconds(1))
            trace("desktop \(left) active \(NSApp.isActive) key \(NSApp.keyWindow?.title ?? "-") front \(manager.frontFullScreenWindow() ?? 0) moving \(Spaces.isMoving)")
            try? await Task.sleep(for: .milliseconds(300))
            let into = ContinuousClock.now
            manager.cycleAcrossSpaces(to: first)
            let back = await wait(3) { !Spaces.isMoving && self.manager.frontFullScreenWindow() == first }
            let inMS = Int((ContinuousClock.now - into) / .milliseconds(1))
            check("Full screen ↔ desktop · \(outMS)/\(inMS) ms", left && back)
            try? await Task.sleep(for: .milliseconds(300))
            let start = ContinuousClock.now
            select("2")
            let switched = await wait(3) { !Spaces.isMoving && planets_active_space() == home && self.windows[2].isKeyWindow }
            let desktopMS = Int((ContinuousClock.now - start) / .milliseconds(1))
            try? await Task.sleep(for: .milliseconds(300))
            let returning = ContinuousClock.now
            select("1")
            let arrived = await wait(3) { !Spaces.isMoving && self.manager.frontFullScreenWindow() == first && window.isKeyWindow }
            let backMS = Int((ContinuousClock.now - returning) / .milliseconds(1))
            check("Workspaces · \(desktopMS)/\(backMS) ms", switched && arrived)
        } else {
            check("Enter full screen", false)
        }
        try? await Task.sleep(for: .milliseconds(600))
        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        let sameLayout = await wait(4) {
            !window.styleMask.contains(.fullScreen) && self.manager.fullScreenWindows.isEmpty &&
                zip(pair, before).allSatisfy { bounds($0).isClose(to: $1) && Spaces.space(of: $0) == planets_active_space() }
        }
        trace("after exit active \(planets_active_space()) pair \(pair.map { Spaces.space(of: $0) ?? 0 }) before \(before) after \(pair.map(bounds))")
        check("Original sides and sizes", sameLayout)
    }
}

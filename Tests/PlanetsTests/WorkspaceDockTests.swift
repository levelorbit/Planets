import AppKit
import Testing
import PlanetsCore
@testable import Planets

@Suite @MainActor struct WorkspaceDockTests {
    private let area = CGRect(x: -1600, y: 30, width: 1600, height: 1000)
    private let bounds = CGRect(x: 0, y: 0, width: 290, height: 36)

    private func world(count: Int = 3) -> World {
        var world = World(workspaceNames: ["1", "2"])
        world.setMonitors([Monitor(id: 1, name: "Main", frame: area, visibleFrame: area, isMain: true)])
        for id in 0..<count {
            let window = entry(WindowID(id + 1))
            world.addWindow(WindowCandidate(id: WindowID(id + 1), pid: window.pid, bundleID: nil, appName: window.app,
                                             title: window.title, frame: area, prefersFloating: false), workspace: "1")
            world.noteFocus(WindowID(id + 1))
        }
        return world
    }

    private func entry(_ id: WindowID, workspace: String = "1") -> WindowFinder.Entry {
        .init(id: id, pid: -1, app: "Browser", title: "Window \(id) — Browser", workspace: workspace)
    }

    private func rows(_ world: World) -> [WorkspaceMenu.Row] {
        world.workspaceOrder.map { name in
            let windows = world.windows.values.filter { $0.workspace == name }.map { entry($0.id, workspace: name) }
            return .init(name: name, world: world, windows: windows)
        }
    }

    @Test func capsuleStaysFixedAsFocusChanges() {
        var model = StatusItemController.Model()
        model.chips = ["1", "Work", "3"].map { .init(name: $0, active: $0 == "1") }
        let first = StatusItemController.layout(model)
        model.chips[0].active = false
        model.chips[1].active = true
        model.chips[2].away = true
        let second = StatusItemController.layout(model)
        #expect(first.rects == second.rects)
        #expect(first.size == second.size)
        #expect(first.rects.first?.minX == 3)
        #expect(first.rects.last?.maxX == first.size.width - 3)
        let controller = StatusItemController()
        #expect(controller.image(model).isTemplate)
        #expect(controller.image(model, highlighted: true).size == first.size)
        model.tilingEnabled = false
        #expect(controller.image(model).isTemplate)
        model.needsPermission = true
        #expect(StatusItemController.layout(model).rects.isEmpty)
    }

    @Test func menuSelectionRunsBeforeReturningToEventLoop() throws {
        let content = rows(world())
        var actions: [WorkspaceMenu.Action] = []
        let menu = NSMenu()
        for item in WorkspaceMenu.items(content, refresh: { content }, perform: { actions.append($0) }) { menu.addItem(item) }
        let dock = try #require(WorkspaceMenu.docks(in: menu).first)
        dock.submit(.switchTo("2"))
        #expect(actions == [.switchTo("2")])
        dock.submit(.open(entry(2)))
        #expect(actions == [.switchTo("2"), .open(entry(2))])
    }

    @Test func menuRefreshDoesNotDuplicateOldItems() {
        let controller = StatusItemController()
        let menu = NSMenu()
        var current = "1"
        controller.menuProvider = { menu in menu.addItem(withTitle: current, action: nil, keyEquivalent: "") }
        controller.menuNeedsUpdate(menu)
        #expect(menu.items.map(\.title) == ["1"])
        current = "2"
        controller.menuNeedsUpdate(menu)
        #expect(menu.items.map(\.title) == ["2"])
    }

    @Test func titleFollowsFocusAndEveryBrowserWindowIsIndependent() {
        var world = world()
        world.noteFocus(2)
        let row = rows(world)[0]
        #expect(row.windows.map(\.id) == [2, 3, 1])
        #expect(row.title == "Window 2")
        #expect(row.action(hit: .window(0), destination: "1", dragged: false) == .open(entry(2)))
        #expect(row.action(hit: .window(1), destination: "2", dragged: true) == .move(entry(3), to: "2"))
        #expect(row.action(hit: .title, destination: "1", dragged: false) == .switchTo("1"))
        let reorder = WorkspaceReorder(from: "1", to: "2", in: ["1", "2"])
        for hit in [WorkspaceMenu.Hit.grip, .title, .mark] {
            #expect(row.action(hit: hit, destination: "2", dragged: true, order: ["1", "2"]) == reorder.map(WorkspaceMenu.Action.reorder))
        }
        #expect(row.action(hit: .mark, destination: "1", dragged: false) == .switchTo("1"))
    }

    @Test func cancelledDragsAndDisclosureDoNotSwitchOrMove() {
        let row = rows(world())[0]
        #expect(row.action(hit: .window(0), destination: "1", dragged: true) == nil)
        #expect(row.action(hit: .window(0), destination: nil, dragged: true) == nil)
        #expect(row.action(hit: .window(0), destination: "2", dragged: false) == nil)
        #expect(row.action(hit: .toggle, destination: "1", dragged: false) == nil)
        #expect(row.action(hit: .toggle, destination: "2", dragged: true) == nil)
        #expect(row.action(hit: .mark, destination: nil, dragged: true) == nil)
        #expect(row.action(hit: .mark, destination: "1", dragged: true) == nil)
        #expect(row.action(hit: .background, destination: "2", dragged: true) == nil)
    }

    @Test func mapUsesActualTilePositionsEvenWhenWorkspaceIsHidden() {
        var world = world(count: 8)
        let positions = world.placements()
        world.switchWorkspace(.named("2"))
        let row = rows(world)[0]
        #expect(row.tiles.count == 8)
        for (id, tile) in row.tiles {
            guard case .frame(let frame) = positions[id] else {
                Issue.record("Missing placement")
                continue
            }
            #expect(abs(tile.midX - (frame.midX - area.minX) * 24 / area.width) < 1)
            #expect(abs(tile.midY - (area.maxY - frame.midY) * 16 / area.height) < 1)
        }
        let full = WorkspaceMenu.Row(name: "1", world: world, windows: row.windows + [entry(42)], fullScreen: 42)
        #expect(full.windows.first?.id == 42)
    }

    @Test func allEightWindowsFitAndOnlyOneRowOpens() throws {
        var world = world(count: 10)
        for id: WindowID in 9...10 { world.moveWindow(id, to: .named("2"), follow: false) }
        let content = rows(world)
        let menu = NSMenu()
        for item in WorkspaceMenu.items(content, refresh: { content }, perform: { _ in }) { menu.addItem(item) }
        let docks = WorkspaceMenu.docks(in: menu)
        #expect(docks.map(\.row.name) == ["1", "2"])
        let first = try #require(docks.first)
        let frames = docks.map(\.frame)
        #expect(first.geometry.visible == 0..<1)
        let control = first.geometry.trailing
        #expect(first.geometry.hit(CGPoint(x: control.midX, y: control.midY)) == .toggle)
        first.toggle()
        let layout = first.geometry
        #expect(layout.visible == 0..<8)
        for i in layout.visible {
            let icon = layout.icon(i)
            #expect(layout.rail.contains(icon))
            #expect(layout.hit(CGPoint(x: icon.midX, y: icon.midY)) == .window(i))
        }
        docks[1].toggle()
        #expect(!first.expanded)
        #expect(docks[1].expanded)
        #expect(docks.map(\.frame) == frames)
    }

    @Test func scrollingAndKeyboardReachEveryWindowWithLongWorkspaceNames() throws {
        let world = world(count: 0)
        let windows = (1...73).map { entry(WindowID($0)) }
        let row = WorkspaceMenu.Row(name: "Long workspace name", world: world, windows: windows)
        let items = WorkspaceMenu.items([row], refresh: { [row] }) { _ in }
        let dock = try #require(items.first?.view as? WorkspaceDock)
        for (i, window) in windows.enumerated() {
            dock.step(1)
            let layout = dock.geometry
            #expect(layout.visible.contains(i))
            let box = layout.icon(i)
            #expect(layout.rail.contains(box))
            #expect(layout.hit(CGPoint(x: box.midX, y: 18)) == .window(i))
            #expect(dock.selection == .open(window))
        }
        dock.step(1)
        #expect(dock.geometry.offset == 0)
        dock.step(-1)
        #expect(!dock.expanded)
        #expect(dock.selection == .switchTo(row.name))
    }

    @Test func dropAndUndoKeepRowsAndFocusStable() throws {
        var world = world(count: 1)
        let menu = NSMenu()
        let items = WorkspaceMenu.items(rows(world), refresh: { rows(world) }) { action in
            guard case .move(let window, let destination) = action, let id = window.id else {
                Issue.record("Expected a move")
                return
            }
            #expect(world.windows[id]?.workspace == window.workspace)
            world.moveWindow(id, to: .named(destination), follow: false)
        }
        for item in items { menu.addItem(item) }
        let docks = WorkspaceMenu.docks(in: menu)
        let source = docks[0], destination = docks[1]
        source.submit(try #require(source.row.action(hit: .window(0), destination: "2", dragged: true)))
        #expect(source.row.windows.isEmpty)
        #expect(destination.row.windows == [entry(1, workspace: "2")])
        #expect(destination.canUndo)
        #expect(world.focusedWorkspaceName == "1")
        destination.undo()
        #expect(!destination.canUndo)
        #expect(source.row.windows == [entry(1)])
        #expect(destination.row.windows.isEmpty)
        #expect(world.focusedWorkspaceName == "1")
        #expect(WorkspaceMenu.docks(in: menu) == docks)
    }

    @Test func numberDragSwapsRowsAndUndoRestoresBoth() throws {
        var world = world(count: 4)
        world.moveWindow(4, to: .named("2"), follow: false)
        let original = world.workspaces
        let menu = NSMenu()
        let items = WorkspaceMenu.items(rows(world), refresh: { rows(world) }) { action in
            guard case .reorder(let reorder) = action else {
                Issue.record("Expected a workspace reorder")
                return
            }
            world.reorderWorkspaces(reorder)
        }
        for item in items { menu.addItem(item) }
        let docks = WorkspaceMenu.docks(in: menu)
        let frame = docks[0].geometry.mark
        let hit = docks[0].geometry.hit(CGPoint(x: frame.midX, y: frame.midY))
        #expect(hit == .mark)
        docks[0].submit(try #require(docks[0].row.action(hit: hit, destination: "2", dragged: true, order: docks.map(\.row.name))))
        #expect(docks[0].row.windows == [entry(4)])
        #expect(docks[1].row.windows.count == 3)
        #expect(docks[1].row.isCurrent)
        #expect(docks[1].canUndo)
        docks[1].undo()
        #expect(world.workspaces == original)
        #expect(docks[0].row.isCurrent)
        #expect(!docks[1].canUndo)
    }

    @Test func gripPreviewClickKeyboardAndUndoUseTheSameOrder() throws {
        var world = world(count: 3)
        world.moveWindow(2, to: .named("2"), follow: false)
        world.moveWindow(3, to: .named("3"), follow: false)
        let original = world.workspaces
        let menu = NSMenu()
        for item in WorkspaceMenu.items(rows(world), refresh: { rows(world) }, perform: { action in
            guard case .reorder(let change) = action else {
                Issue.record("Expected a workspace reorder")
                return
            }
            world.reorderWorkspaces(change)
        }) { menu.addItem(item) }
        let docks = WorkspaceMenu.docks(in: menu)
        try #require(docks.count == 3)
        let layout = docks[0].geometry
        #expect(layout.hit(CGPoint(x: layout.grip.midX, y: 18)) == .grip)
        #expect(layout.hit(CGPoint(x: layout.rail.midX, y: 18)) == .title)
        #expect(layout.hit(CGPoint(x: layout.icon(0).midX, y: 18)) == .window(0))
        let preview = WorkspaceReorderDrag(rows: docks.map(\.row), source: 0, reduceMotion: false)
        preview.move(by: 2)
        let order = docks.indices.sorted { preview.slot(for: $0) < preview.slot(for: $1) }
        #expect(order.map { preview.rows[$0].windows.first?.id } == [2, 3, 1])
        #expect(world.workspaces == original)
        preview.release(cancelled: true)
        #expect(preview.change == nil)
        docks[0].chooseDestination()
        #expect(docks[0].choosingDestination)
        docks[0].finishChoosing(nil)
        #expect(world.workspaces == original)
        docks[0].chooseDestination()
        docks[0].finishChoosing("3")
        #expect(docks.map { $0.row.windows.first?.id } == [2, 3, 1])
        #expect(docks[2].canUndo)
        docks[2].undo()
        #expect(world.workspaces == original)
        #expect(!docks[0].moveBy(-1))
        #expect(docks[2].moveBy(-1))
        #expect(docks.map { $0.row.windows.first?.id } == [1, 3, 2])
        docks[1].undo()
        #expect(world.workspaces == original)
    }

    @Test func reorderFollowsTheGrabPointAndResistsJitter() {
        let drag = WorkspaceReorderDrag(rows: rows(world()), source: 0, reduceMotion: false)
        drag.move(by: 0.25)
        #expect(drag.positions[0] > 0 && drag.positions[0] < 0.25)
        drag.move(by: 0.54)
        #expect(drag.destination == 0)
        drag.move(by: 0.6)
        #expect(drag.destination == 1)
        #expect(drag.positions[0] > 0.6 && drag.positions[0] < 1)
        #expect(drag.positions[1] == 1)
        drag.advance(by: 1.0 / 60)
        #expect(drag.positions[1] > 0 && drag.positions[1] < 1)
        drag.move(by: 0.47)
        #expect(drag.destination == 1)
        drag.move(by: 0.42)
        #expect(drag.destination == 0)
        drag.release(cancelled: false)
        for _ in 0..<20 { drag.advance(by: 1.0 / 60) }
        #expect(drag.positions == [0, 1])
        #expect(drag.lift == 0)
    }

    @Test func reorderSettlesOnThePreviewedSlotOrReturnsOnCancel() {
        for cancel in [true, false] {
            let drag = WorkspaceReorderDrag(rows: rows(world()), source: 1, reduceMotion: false)
            drag.move(by: -0.68)
            let before = drag.positions
            drag.release(cancelled: cancel)
            #expect(drag.positions == before)
            #expect(drag.change?.destination == (cancel ? nil : "1"))
            #expect(drag.advance(by: 1.0 / 120))
            #expect(drag.positions[1] > 0 && drag.positions[1] < 1)
            for _ in 0..<40 { drag.advance(by: 1.0 / 120) }
            #expect(drag.positions == (cancel ? [0, 1] : [1, 0]))
            #expect(!drag.advance(by: 1.0 / 120))
        }
    }

    @Test func reducedMotionPreviewMatchesEveryReorder() {
        let names = ["1", "2", "3", "4", "5", "6"]
        let content = rows(World(workspaceNames: names))
        for source in content.indices {
            let drag = WorkspaceReorderDrag(rows: content, source: source, reduceMotion: true)
            for destination in content.indices {
                drag.move(by: CGFloat(destination - source))
                let change = WorkspaceReorder(from: names[source], to: names[destination], in: names)
                #expect(drag.change == change)
                for i in content.indices {
                    #expect(names[Int(drag.positions[i])] == (change?.name(names[i]) ?? names[i]))
                }
            }
        }
    }

    @Test func activeDigitsBalanceInsideTheirCircles() throws {
        for scale in [1, 2] {
            let side = 16 * scale
            let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                                  bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            let rect = CGRect(x: 0, y: 0, width: 16, height: 16)
            let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
            for digit in 0...9 {
                context.clear(rect)
                WorkspaceMark.draw(String(digit), in: rect, current: true, context: context)
                var weight = 0.0, momentX = 0.0, momentY = 0.0
                for y in (3 * scale)..<(13 * scale) {
                    for x in (3 * scale)..<(13 * scale) {
                        let alpha = 255 - Double(pixels[(y * side + x) * 4 + 3])
                        weight += alpha
                        momentX += alpha * (Double(x) + 0.5 - Double(side) / 2)
                        momentY += alpha * (Double(y) + 0.5 - Double(side) / 2)
                    }
                }
                let x = momentX / weight / Double(scale), y = momentY / weight / Double(scale)
                #expect(abs(x) < 0.35 && abs(y) < 0.7, "Digit \(digit) at \(scale)× has offset \(x), \(y)")
            }
        }
    }

    @Test func awayHintsStayCenteredAndClearOfTheActiveCircle() throws {
        for scale in [1, 2] {
            for active in [true, false] {
                var model = StatusItemController.Model()
                model.chips = (0...12).map { .init(name: String($0), active: active, away: true) }
                let layout = StatusItemController.layout(model)
                let width = Int(layout.size.width) * scale, height = Int(layout.size.height) * scale
                let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                StatusItemController().image(model, highlighted: true).draw(in: CGRect(origin: .zero, size: layout.size))
                NSGraphicsContext.restoreGraphicsState()
                let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
                func alpha(_ x: Int, _ y: Int) -> Int {
                    Int(pixels[((height - 1 - y) * width + x) * 4 + 3])
                }
                for frame in layout.rects {
                    let mid = Int(frame.midX * CGFloat(scale))
                    #expect(CGFloat(mid) == frame.midX * CGFloat(scale))
                    #expect(alpha(mid, 0) > 240)
                    #expect(alpha(mid + scale, 0) > 240)
                    for offset in 0..<(3 * scale) {
                        for y in 0..<(2 * scale) {
                            #expect(abs(alpha(mid - 1 - offset, y) - alpha(mid + offset, y)) < 5)
                        }
                        #expect(alpha(mid + offset, 2 * scale) == 0)
                    }
                }
            }
        }
    }

    @Test func keyboardMenuClearsTheBarOnOffsetDisplays() {
        let button = CGRect(x: -340, y: 1056, width: 74, height: 22)
        let origin = StatusItemController.menuOrigin(button: button, visibleTop: 1050)
        #expect(origin.x == button.minX)
        #expect(origin.y + 9 < 1050)
        #expect(StatusItemController.menuOrigin(button: button, visibleTop: 1080).y + 9 < button.minY)
        #expect(StatusItemController.menuOrigin(button: button, visibleTop: nil).y + 9 < button.minY)
    }

    @Test func undoAndDisclosureHaveSeparateTargets() {
        let row = rows(world())[0]
        let layout = WorkspaceMenu.Layout(row: row, bounds: bounds, expanded: false, scroll: 0, undo: true)
        #expect(layout.hit(CGPoint(x: layout.undoButton.midX, y: 18)) == .undo)
        #expect(layout.hit(CGPoint(x: layout.trailing.midX, y: 18)) == .toggle)
        #expect(layout.rail.maxX < layout.undoButton.minX)
        #expect(layout.undoButton.maxX < layout.trailing.minX)
    }

    @Test func staleMoveDoesNotOfferUndo() {
        let content = rows(world())
        let menu = NSMenu()
        for item in WorkspaceMenu.items(content, refresh: { content }, perform: { _ in }) { menu.addItem(item) }
        let docks = WorkspaceMenu.docks(in: menu)
        docks[0].submit(.move(entry(2), to: "2"))
        #expect(!docks[1].canUndo)
        #expect(docks[0].row.windows == content[0].windows)
    }

    @Test func emptyAndPutAwaySpacesRemainDistinct() {
        let world = world(count: 0)
        let away = WorkspaceMenu.Row(name: "1", world: world, windows: [], hasAway: true)
        #expect(away.title == "All put away")
        #expect(rows(world)[1].title == "Empty")
        let layout = WorkspaceMenu.Layout(row: away, bounds: bounds, expanded: false, scroll: 0, undo: false)
        #expect(layout.visible.isEmpty)
        #expect(layout.trailing.isEmpty)
    }
}

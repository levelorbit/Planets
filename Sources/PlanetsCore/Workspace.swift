import CoreGraphics

public struct LayoutSettings: Equatable, Sendable {
    public var innerGap: CGFloat = 10
    public var outerGap: CGFloat = 10
    public var smartGaps: Bool = false

    public init() {}
}

public enum Placement: Equatable, Sendable {
    case frame(CGRect)
    case hidden
}

public struct Workspace: Equatable, Sendable {
    public internal(set) var name: String
    public internal(set) var tiled: [WindowID] = []
    public internal(set) var tree: DwindleNode?
    public internal(set) var floating: [WindowID] = []
    public internal(set) var recent: [WindowID] = []
    public private(set) var shelved: [WindowID] = []
    private struct Opening: Equatable, Sendable {
        let id: WindowID
        let before: DwindleNode
        let after: DwindleNode
    }
    private var openings: [Opening] = []
    public var zoomed: WindowID?
    public var lastMonitor: MonitorID?

    public init(name: String) {
        self.name = name
    }

    public var windows: [WindowID] { shelved.isEmpty ? tiled + floating : (tiled + shelved).sorted() + floating }
    public var isEmpty: Bool { tiled.isEmpty && floating.isEmpty && shelved.isEmpty }
    public var focused: WindowID? { recent.first { !shelved.contains($0) } }

    public func contains(_ id: WindowID) -> Bool { tiled.contains(id) || floating.contains(id) || shelved.contains(id) }

    public mutating func addTiled(_ id: WindowID, after anchor: WindowID? = nil) {
        guard !contains(id) else { return }
        openings.removeAll()
        tree = tree?.inserting(id, splitting: anchor ?? focused) ?? .leaf(id)
        syncTreeOrder()
    }

    private var anchor: WindowID? {
        recent.first { tiled.contains($0) } ?? tiled.last
    }

    mutating func addTiled(_ id: WindowID, layout: DwindleLayout?) {
        guard let layout, let before = tree, let anchor else { return addTiled(id) }
        guard !contains(id) else { return }
        let after: DwindleNode
        if let next = layout.inserting(id, beside: anchor, in: before) {
            after = next
        } else {
            let replacement = before.replacing(anchor, with: id)
            guard layout.plan(replacement) != nil else { return addTiled(id) }
            after = replacement
            shelved.insert(anchor, at: 0)
            if zoomed == anchor { zoomed = nil }
        }
        if openings.count == 40 { openings.removeFirst() }
        openings.append(Opening(id: id, before: before, after: after))
        tree = after
        syncTreeOrder()
    }

    mutating func reveal(_ id: WindowID, layout: DwindleLayout?) {
        guard shelved.contains(id) else { return }
        shelved.removeAll { $0 == id }
        addTiled(id, layout: layout)
        openings.removeAll()
    }

    mutating func refit(from old: CGSize?, to layout: DwindleLayout) {
        openings.removeAll()
        if let old, (old.width >= old.height) != (layout.area.width >= layout.area.height) {
            tree = tree?.transposed
        }
        while let tree, tiled.count > 1, layout.plan(tree) == nil {
            let victim = tiled.first { !recent.contains($0) } ?? recent.last { tiled.contains($0) } ?? tiled[0]
            shelved.insert(victim, at: 0)
            if zoomed == victim { zoomed = nil }
            self.tree = tree.removing(victim)
            syncTreeOrder()
        }
        restoreShelf(layout: layout)
    }

    private mutating func restoreShelf(layout: DwindleLayout) {
        for id in shelved {
            guard let tree, let anchor, let next = layout.inserting(id, beside: anchor, in: tree) else {
                if layout.minimums.isEmpty { break }
                continue
            }
            openings.removeAll()
            self.tree = next
            shelved.removeAll { $0 == id }
            syncTreeOrder()
        }
    }

    public mutating func addFloating(_ id: WindowID) {
        guard !contains(id) else { return }
        floating.append(id)
    }

    private mutating func restoreShelfOrder(adding id: WindowID, saved: [WindowID]) {
        let current = Set(shelved).union([id])
        shelved = saved.filter(current.contains) + shelved.filter { !saved.contains($0) }
    }

    mutating func addTiled(_ id: WindowID, into slot: TileSlot) {
        guard !contains(id) else { return }
        openings.removeAll()
        if let saved = slot.shelved {
            if saved.contains(id), tree != nil {
                restoreShelfOrder(adding: id, saved: saved)
                return
            }
            if let displaced = tiled.first(where: saved.contains) {
                tree = tree?.replacing(displaced, with: id)
                restoreShelfOrder(adding: displaced, saved: saved)
                syncTreeOrder()
                return
            }
        }
        if let tree, !slot.sibling.isEmpty {
            if let restored = tree.restoring(id, beside: slot.sibling, axis: slot.axis, ratio: slot.ratio, first: slot.first, automatic: slot.automatic) {
                self.tree = restored
            } else if let neighbour = slot.sibling.first(where: { tiled.contains($0) }),
                      let restored = tree.restoring(id, beside: [neighbour], axis: slot.axis, ratio: slot.ratio, first: slot.first, automatic: slot.automatic) {
                self.tree = restored
            } else {
                addTiled(id)
                return
            }
            syncTreeOrder()
        } else {
            addTiled(id)
        }
    }

    public struct Arrangement: Codable, Equatable, Sendable {
        public var tree: DwindleNode?

        private var shelved: [WindowID]?

        public init(tree: DwindleNode?, shelved: [WindowID] = []) {
            self.tree = tree
            self.shelved = shelved.isEmpty ? nil : shelved
        }

        public func slot(of id: WindowID, among present: [WindowID], workspace name: String) -> TileSlot? {
            guard let tree, tree.contains(id) || shelved?.contains(id) == true else { return nil }
            let place = tree.keeping(Set(present).union([id]))?.slot(of: id)
            return TileSlot(workspace: name, sibling: place?.sibling ?? [], axis: place?.axis,
                            ratio: place?.ratio ?? 0.5, first: place?.first ?? false,
                            automatic: place?.automatic, shelved: shelved)
        }

        public func slot(of id: WindowID, among present: [WindowID], workspace name: String, renumbered numbers: [WindowID: WindowID]) -> TileSlot? {
            let old = Dictionary(numbers.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            guard var slot = slot(of: id, among: present.map { old[$0] ?? $0 }, workspace: name) else { return nil }
            slot.sibling = slot.sibling.map { numbers[$0] ?? $0 }
            slot.shelved = slot.shelved?.map { numbers[$0] ?? $0 }
            return slot
        }
    }

    public var arrangement: Arrangement {
        Arrangement(tree: tree, shelved: shelved)
    }

    func slot(of id: WindowID, workspace name: String) -> TileSlot? {
        arrangement.slot(of: id, among: tiled, workspace: name)
    }

    mutating func move(_ id: WindowID, toFloating floats: Bool, layout: DwindleLayout?) {
        guard contains(id) else { return }
        let history = recent
        remove(id, layout: layout)
        if floats { addFloating(id) } else { addTiled(id, layout: layout) }
        recent = history
    }

    public mutating func remove(_ id: WindowID) {
        remove(id, layout: nil)
    }

    mutating func remove(_ id: WindowID, layout: DwindleLayout?) {
        if let tree, tiled.contains(id) {
            if let layout, let last = openings.last, last.id == id, last.after == tree,
               layout.plan(last.before) != nil {
                openings.removeLast()
                self.tree = last.before
                shelved.removeAll { last.before.contains($0) }
            } else {
                openings.removeAll()
                if let held = shelved.first(where: { layout?.plan(tree.replacing(id, with: $0)) != nil }) {
                    self.tree = tree.replacing(id, with: held)
                    shelved.removeAll { $0 == held }
                } else if let layout {
                    self.tree = layout.removing(id, from: tree)
                    syncTreeOrder()
                    restoreShelf(layout: layout)
                    self.tree = self.tree.map { layout.fittingStack(in: $0) }
                } else {
                    self.tree = tree.removing(id)
                }
            }
            if self.tree == nil, !shelved.isEmpty { self.tree = .leaf(shelved.removeFirst()) }
            syncTreeOrder()
        } else if shelved.contains(id) {
            openings.removeAll()
            shelved.removeAll { $0 == id }
        }
        floating.removeAll { $0 == id }
        recent.removeAll { $0 == id }
        if zoomed == id { zoomed = nil }
    }

    public mutating func noteFocus(_ id: WindowID) {
        guard contains(id) else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
    }

    public mutating func replace(_ old: WindowID, with new: WindowID) {
        guard contains(old), !contains(new) else { return }
        openings.removeAll()
        shelved = shelved.map { $0 == old ? new : $0 }
        tiled = tiled.map { $0 == old ? new : $0 }
        floating = floating.map { $0 == old ? new : $0 }
        recent = recent.map { $0 == old ? new : $0 }
        tree = tree?.replacing(old, with: new)
        if zoomed == old { zoomed = new }
    }

    public mutating func swap(_ a: WindowID, _ b: WindowID) {
        guard let i = tiled.firstIndex(of: a), let j = tiled.firstIndex(of: b) else { return }
        openings.removeAll()
        tiled.swapAt(i, j)
        tree = tree?.swapping(a, b)
    }

    public mutating func balance() {
        openings.removeAll()
        tree = tree?.balanced
    }

    mutating func syncTreeOrder() {
        tiled = tree?.leaves ?? []
    }
}

extension Workspace {
    public func placements(in area: CGRect, settings: LayoutSettings, minimums: [WindowID: CGSize] = [:]) -> [WindowID: Placement] {
        var result: [WindowID: Placement] = [:]
        let single = tiled.count == 1 && settings.smartGaps
        let outer = single ? 0 : settings.outerGap
        let usable = area.inset(by: Insets(all: outer)).integralized
        if let zoomed, tiled.contains(zoomed) {
            result[zoomed] = .frame(usable)
        }
        let node = tree ?? (tiled.isEmpty ? nil : DwindleNode(windows: tiled))
        for id in shelved { result[id] = .hidden }
        guard let node else { return result }
        let layout = DwindleLayout(area: usable, gap: settings.innerGap, minimums: minimums)
        for (id, rect) in node.frames(in: usable, gap: settings.innerGap, minimums: layout.sizes(for: node)) where result[id] == nil {
            result[id] = .frame(rect.integralized)
        }
        return result
    }
}

public struct TileSlot: Equatable, Sendable, Codable {
    public var workspace: String
    var sibling: [WindowID]
    var axis: Axis?
    var ratio: Double
    var first: Bool
    var automatic: Bool?
    var shelved: [WindowID]?
    var joined: Int?

    private enum CodingKeys: String, CodingKey {
        case workspace, sibling, axis, ratio, first, automatic, shelved
    }
}

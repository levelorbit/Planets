import CoreGraphics

extension DwindleNode {
    static func automatic(_ axis: Axis, _ first: Self, _ second: Self, ratio: Double = 0.5) -> Self {
        .split(axis: axis, ratio: ratio, first: first, second: second, automatic: true)
    }

    var transposed: Self {
        guard case .split(let axis, let ratio, let first, let second, let automatic) = self else { return self }
        return .split(axis: automatic == true ? axis?.flipped : axis, ratio: ratio,
                      first: first.transposed, second: second.transposed, automatic: automatic)
    }
}

private extension DwindleNode {
    var isLeaf: Bool {
        if case .leaf = self { return true }
        return false
    }

    var automaticSplit: (axis: Axis, first: Self, second: Self)? {
        guard case .split(let axis?, _, let first, let second, true) = self else { return nil }
        return (axis, first, second)
    }

    struct Ancestor {
        let axis: Axis?
        let ratio: Double
        let sibling: DwindleNode
        let inFirst: Bool
        let automatic: Bool?

        func moved(from before: DwindleLayout.Frames, to after: DwindleLayout.Frames) -> Bool {
            let ids = sibling.leaves
            func bounds(_ frames: DwindleLayout.Frames) -> CGRect {
                ids.compactMap { frames[$0] }.reduce(CGRect.null) { $0.union($1) }
            }
            let old = bounds(before), new = bounds(after)
            switch axis {
            case .horizontal: return inFirst ? old.minX != new.minX : old.maxX != new.maxX
            case .vertical: return inFirst ? old.minY != new.minY : old.maxY != new.maxY
            case nil: return old != new
            }
        }

        func wrapping(_ child: DwindleNode) -> DwindleNode {
            .split(axis: axis, ratio: ratio, first: inFirst ? child : sibling,
                   second: inFirst ? sibling : child, automatic: automatic)
        }
    }

    func ancestors(of id: WindowID, frames: DwindleLayout.Frames) -> [Ancestor] {
        var path: [Ancestor] = []
        var node = self
        while case .split(let axis, let ratio, let first, let second, let automatic) = node {
            let inFirst = first.contains(id)
            var resolved = axis
            if axis == nil, let a = frames[first.leaves[0]], let b = frames[second.leaves[0]] {
                resolved = a.minX == b.minX ? .vertical : .horizontal
            }
            path.append(Ancestor(axis: resolved, ratio: ratio, sibling: inFirst ? second : first,
                                 inFirst: inFirst, automatic: axis == nil && ratio == 0.5 ? true : automatic))
            node = inFirst ? first : second
        }
        return path.reversed()
    }
}

struct DwindleLayout {
    typealias Frames = [WindowID: CGRect]

    let area: CGRect
    let gap: CGFloat
    let minimums: [WindowID: CGSize]

    private func preferredSizes(for tree: DwindleNode) -> [WindowID: CGSize] {
        var sizes: [WindowID: CGSize] = [:]
        for id in tree.leaves {
            let minimum = minimums[id] ?? .zero
            sizes[id] = CGSize(width: max(minimum.width, min(320, area.width)),
                               height: max(minimum.height, min(200, area.height)))
        }
        return sizes
    }

    private func fits(_ tree: DwindleNode, sizes: [WindowID: CGSize]) -> Bool {
        tree.minimum(along: .horizontal, in: area, gap: gap, minimums: sizes) <= area.width &&
        tree.minimum(along: .vertical, in: area, gap: gap, minimums: sizes) <= area.height
    }

    func sizes(for tree: DwindleNode) -> [WindowID: CGSize] {
        let preferred = preferredSizes(for: tree)
        return fits(tree, sizes: preferred) ? preferred : minimums
    }

    func plan(_ tree: DwindleNode) -> Frames? {
        let sizes = preferredSizes(for: tree)
        guard fits(tree, sizes: sizes) else { return nil }
        return tree.frames(in: area, gap: gap, minimums: sizes)
    }

    private func changes(from before: Frames, to after: Frames) -> Int {
        before.count { id, frame in
            guard let next = after[id] else { return false }
            return next != frame
        }
    }

    func inserting(_ id: WindowID, beside anchor: WindowID, in tree: DwindleNode) -> DwindleNode? {
        let before = tree.frames(in: area, gap: gap, minimums: sizes(for: tree))
        guard let tile = before[anchor] else { return nil }
        let path = tree.ancestors(of: anchor, frames: before)
        let natural = DwindleNode.resolvedAxis(nil, for: tile)
        typealias Score = (manual: Int, distance: Int, changed: Int, growth: CGFloat)
        var best: (tree: DwindleNode, score: Score)?
        for axis in [natural, natural.flipped] {
            let pair = DwindleNode.automatic(axis, .leaf(anchor), .leaf(id))
            let next = path.reduce(pair) { $1.wrapping($0) }
            guard let frames = plan(next), let a = frames[anchor], let b = frames[id] else { continue }
            let changed = changes(from: before, to: frames)
            if changed == 1 { return next }
            let box = a.union(b)
            var score: Score = (0, 0, changed, abs(box.width - tile.width) + abs(box.height - tile.height))
            for (index, parent) in path.enumerated() where parent.moved(from: before, to: frames) {
                score.distance = index + 1
                if parent.automatic != true { score.manual += 1 }
            }
            if let best, best.score <= score { continue }
            best = (next, score)
        }
        if (best?.score.distance ?? .max) > 2, path.count >= 2 {
            let parent = path[0], group = path[1]
            if !parent.inFirst, !group.inFirst, parent.automatic == true, group.automatic == true,
               let axis = group.axis, parent.axis == axis.flipped, group.sibling.isLeaf, parent.sibling.isLeaf {
                let grid = DwindleNode.automatic(axis.flipped, .automatic(axis, group.sibling, parent.sibling),
                                               .automatic(axis, .leaf(anchor), .leaf(id)))
                let next = path.dropFirst(2).reduce(grid) { $1.wrapping($0) }
                if let frames = plan(next), before.allSatisfy({ grid.contains($0.key) || frames[$0.key] == $0.value }) {
                    return next
                }
            }
        }
        return best?.tree
    }

    func removing(_ id: WindowID, from tree: DwindleNode) -> DwindleNode? {
        guard let normal = tree.removing(id) else { return nil }
        guard let prior = plan(tree) else { return normal }
        let path = tree.ancestors(of: id, frames: prior)
        guard let parent = path.first, parent.automatic == true, let axis = parent.axis,
              let ordinary = plan(normal) else { return normal }

        func improves(_ local: DwindleNode, depth: Int) -> DwindleNode? {
            let next = path.dropFirst(depth).reduce(local) { $1.wrapping($0) }
            guard let frames = plan(next) else { return nil }
            if depth == 2, changes(from: prior, to: frames) != 1 { return nil }
            func worst(_ layout: Frames) -> CGFloat {
                local.leaves.compactMap { layout[$0] }.map { max($0.width / $0.height, $0.height / $0.width) }.max() ?? 0
            }
            return worst(ordinary) > 2 && worst(frames) < worst(ordinary) ? next : nil
        }

        if axis == .horizontal, let stack = parent.sibling.automaticSplit, stack.axis == .vertical {
            let single = stack.first.isLeaf ? stack.first : stack.second
            let pair = stack.first.isLeaf ? stack.second : stack.first
            if single.isLeaf, let split = pair.automaticSplit, split.axis == .vertical,
               split.first.isLeaf, split.second.isLeaf {
                let columns = DwindleNode.automatic(axis, parent.inFirst ? single : pair, parent.inFirst ? pair : single)
                return improves(columns, depth: 1) ?? normal
            }
        }
        guard path.count >= 2, parent.sibling.isLeaf else { return normal }
        let group = path[1]
        guard group.automatic == true, group.axis == axis.flipped, let opposite = group.sibling.automaticSplit,
              opposite.axis == axis, opposite.first.isLeaf, opposite.second.isLeaf else { return normal }
        let neighbour = parent.inFirst ? opposite.first : opposite.second
        let other = parent.inFirst ? opposite.second : opposite.first
        let pair = DwindleNode.automatic(axis.flipped, group.inFirst ? parent.sibling : other, group.inFirst ? other : parent.sibling)
        let alternate = DwindleNode.automatic(axis, parent.inFirst ? neighbour : pair, parent.inFirst ? pair : neighbour)
        return improves(alternate, depth: 2) ?? normal
    }

    func fittingStack(in tree: DwindleNode) -> DwindleNode {
        guard let root = tree.automaticSplit else { return tree }
        if root.first.isLeaf && root.second.isLeaf { return tree.balanced }
        guard root.axis == .horizontal, root.first.isLeaf || root.second.isLeaf,
              let stack = (root.first.isLeaf ? root.second : root.first).automaticSplit, stack.axis == .vertical,
              case .leaf(let top) = stack.first, case .leaf(let bottom) = stack.second,
              let frames = plan(tree), let a = frames[top], let b = frames[bottom] else { return tree }
        let height = min(a.height, b.height)
        let length = area.width - gap
        let width = max((height * 4 / 3).rounded(), ceil(length * 0.4))
        guard a.width > height * 1.5, width < a.width else { return tree }
        return .automatic(.horizontal, root.first, root.second, ratio: (root.first.isLeaf ? length - width : width) / length)
    }
}

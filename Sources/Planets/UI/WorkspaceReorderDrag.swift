import AppKit
import PlanetsCore

@MainActor
final class WorkspaceReorderDrag {
    let rows: [WorkspaceMenu.Row]
    let source: Int
    let reduceMotion: Bool
    private(set) var destination: Int
    private(set) var positions: [CGFloat]
    private(set) var held = true
    private(set) var lift: CGFloat = 1
    private var velocity: [CGFloat]
    private var elapsed: TimeInterval = 0

    init(rows: [WorkspaceMenu.Row], source: Int, reduceMotion: Bool) {
        self.rows = rows
        self.source = source
        self.reduceMotion = reduceMotion
        destination = source
        positions = rows.indices.map { CGFloat($0) }
        velocity = Array(repeating: 0, count: rows.count)
    }

    var change: WorkspaceReorder? {
        WorkspaceReorder(from: rows[source].name, to: rows[destination].name, in: rows.map(\.name))
    }

    func slot(for index: Int) -> Int {
        if index == source { return destination }
        if source < index && index <= destination { return index - 1 }
        if destination <= index && index < source { return index + 1 }
        return index
    }

    func move(by distance: CGFloat) {
        let raw = min(CGFloat(rows.count - 1), max(0, CGFloat(source) + distance))
        let delta = raw - CGFloat(destination)
        if abs(delta) > 0.56 {
            destination = Int((raw - (delta > 0 ? 0.06 : -0.06)).rounded())
        }
        if reduceMotion {
            for index in rows.indices { positions[index] = CGFloat(slot(for: index)) }
        } else {
            positions[source] = raw - 0.085 * sin(2 * .pi * raw)
        }
    }

    func release(cancelled: Bool) {
        held = false
        if cancelled { destination = source }
    }

    @discardableResult
    func advance(by dt: TimeInterval) -> Bool {
        if !held {
            elapsed += dt
            lift = max(0, 1 - elapsed / 0.16)
        }
        let rate: CGFloat = 34
        let decay = exp(-rate * dt)
        var moving = !held && lift > 0
        for i in positions.indices where i != source || !held {
            let target = CGFloat(slot(for: i))
            let offset = positions[i] - target
            let impulse = velocity[i] + rate * offset
            positions[i] = target + (offset + impulse * dt) * decay
            velocity[i] = (velocity[i] - rate * impulse * dt) * decay
            if abs(positions[i] - target) < 0.002 && abs(velocity[i]) < 0.08 {
                positions[i] = target
                velocity[i] = 0
            } else {
                moving = true
            }
        }
        return moving
    }
}

import AwetCore
import Foundation
import Observation

extension SpaceNode {
    /// The most bubbles a map shows; the rest become one.
    static let limit = 14
    static let restID = "awet.rest"

    static func shown(_ nodes: [SpaceNode], rest: String) -> [SpaceNode] {
        let sorted = nodes.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        guard sorted.count > limit, let first = sorted.first else { return sorted }
        let tail = sorted.dropFirst(limit - 1)
        return Array(sorted.prefix(limit - 1)) + [SpaceNode(
            url: first.url.deletingLastPathComponent().appendingPathComponent(restID), name: rest,
            bytes: tail.reduce(0) { $0 + $1.bytes }, kind: .other, canOpen: false)]
    }
}

/// Where the map is: the folders opened one after another.
@MainActor
@Observable
final class SpaceMapModel {
    struct Step: Equatable {
        var url: URL
        var name: String
    }

    private(set) var trail: [Step] = []
    private(set) var isMoving = false

    /// Opens a folder and keeps it in the trail.
    func open(_ url: URL, name: String, _ service: any SpaceMapService) async {
        guard !isMoving else { return }
        isMoving = true
        trail.append(Step(url: url, name: name))
        await service.open(url)
        isMoving = false
    }

    /// Back to the first `depth` folders; 0 is the start.
    func back(to depth: Int, _ service: any SpaceMapService) async {
        guard !isMoving, depth >= 0, depth < trail.count else { return }
        isMoving = true
        trail.removeSubrange(depth...)
        await service.open(trail.last?.url ?? service.root)
        isMoving = false
    }

    /// A folder picked in the open panel replaces the trail.
    func pick(_ url: URL, _ service: any SpaceMapService) async {
        guard !isMoving else { return }
        trail = []
        await open(url, name: url.lastPathComponent, service)
    }

    func reload(_ service: any SpaceMapService) async {
        guard !isMoving else { return }
        isMoving = true
        await service.open(trail.last?.url ?? service.root)
        isMoving = false
    }
}

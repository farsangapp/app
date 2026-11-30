import Foundation

/// Douglas-Peucker simplification of a route's path, so large routes stay small to store and send.
///
/// A point is dropped only if the line that replaces it passes within ``tolerance`` of it. That alone is not enough
/// to keep the shape: where a path doubles back along itself, as on an out-and-back, the turnaround lies on the line
/// between the points around it. So a line must also be travelled in one direction: where the path goes back along
/// it by more than the tolerance, the point it turned at is kept.
public struct RouteSimplification: Sendable, Hashable {
    /// The longest stretch of input points one line may replace. Douglas-Peucker takes quadratic time when its
    /// splits are lopsided, as on a long zigzag; this bounds the cost, at one extra point per stretch at most.
    private static let longestRun = 1_000

    /// How far the elevation of a dropped point may be from a steady slope between the kept ones, so that a hill on
    /// a straight road stays in the profile.
    private static let elevationToleranceMeters = 5.0

    /// How far a dropped point may be from the kept path. A tolerance below zero counts as zero.
    public var tolerance: Distance

    public init(tolerance: Distance = Distance(meters: 5)) {
        self.tolerance = tolerance
    }

    /// The indices of the points to keep, in order, always including the first and last.
    func keptIndices(of coordinates: [Coordinate], distances: [Double], elevations: [Double]?) -> [Int] {
        guard coordinates.count > 2 else { return Array(coordinates.indices) }
        var keep = [Bool](repeating: false, count: coordinates.count)
        let last = coordinates.count - 1
        keep[0] = true
        // A stack instead of recursion, which could overflow on a large route.
        var pending: [(Int, Int)] = stride(from: 0, to: last, by: Self.longestRun).map {
            ($0, min($0 + Self.longestRun, last))
        }
        for (_, end) in pending { keep[end] = true }

        while let (first, end) = pending.popLast() {
            guard end - first > 1 else { continue }
            guard
                let split = pointLeavingTheShape(coordinates, from: first, to: end)
                    ?? pointLeavingTheSlope(elevations, distances: distances, from: first, to: end)
            else { continue }
            keep[split] = true
            pending.append((first, split))
            pending.append((split, end))
        }
        return coordinates.indices.filter { keep[$0] }
    }

    /// The point to keep if the line from `first` to `end` does not follow the path between them: the one farthest
    /// from the line, or else the one the path turned back at.
    private func pointLeavingTheShape(_ coordinates: [Coordinate], from first: Int, to end: Int) -> Int? {
        // A flat projection around the line, which is accurate over the length of one.
        let origin = coordinates[first]
        let metersPerLatitude = Coordinate.earthRadiusMeters * .pi / 180
        let middle = (origin.latitude + coordinates[end].latitude) / 2
        let metersPerLongitude = metersPerLatitude * cos(middle * .pi / 180)
        func project(_ coordinate: Coordinate) -> (x: Double, y: Double) {
            (
                Coordinate.wrappedDegrees(coordinate.longitude - origin.longitude) * metersPerLongitude,
                (coordinate.latitude - origin.latitude) * metersPerLatitude
            )
        }
        let line = project(coordinates[end])
        let length = hypot(line.x, line.y)
        let direction = length > 0 ? (x: line.x / length, y: line.y / length) : (x: 0, y: 0)

        let limit = max(0, tolerance.meters)
        var farthest = (index: first, offset: 0.0)
        // How far along the line the path has been, and the largest step back from there.
        var reached = (index: first, along: 0.0)
        var turnedBack = (index: first, by: 0.0)
        for index in (first + 1)..<end {
            let point = project(coordinates[index])
            // Measured to the segment, not the endless line through it: a loop ends where it starts.
            let along = max(0, min(length, point.x * direction.x + point.y * direction.y))
            let offset = hypot(point.x - along * direction.x, point.y - along * direction.y)
            if offset > farthest.offset { farthest = (index, offset) }
            if along > reached.along {
                reached = (index, along)
            } else if reached.along - along > turnedBack.by {
                turnedBack = (reached.index, reached.along - along)
            }
        }

        if farthest.offset > limit { return farthest.index }
        if turnedBack.by > limit { return turnedBack.index }
        return nil
    }

    private func pointLeavingTheSlope(
        _ elevations: [Double]?, distances: [Double], from first: Int, to end: Int
    ) -> Int? {
        guard let elevations else { return nil }
        let length = distances[end] - distances[first]
        var worst = (index: first, offset: Self.elevationToleranceMeters)
        for index in (first + 1)..<end {
            let fraction = length > 0 ? (distances[index] - distances[first]) / length : 0
            let expected = elevations[first] + (elevations[end] - elevations[first]) * fraction
            let offset = abs(elevations[index] - expected)
            if offset > worst.offset { worst = (index, offset) }
        }
        return worst.index > first ? worst.index : nil
    }
}

import Foundation

/// Why a route could not be made from a GPX file.
public enum RouteError: Error, Sendable, Equatable {
    /// The file has no track or route with at least two different positions. Waypoints alone are not a path.
    case noPath
    /// The path, or its total climb or descent, is longer than a million kilometers, which only a broken file is.
    case tooLong
}

extension Route {
    /// Makes a route from a parsed GPX file.
    ///
    /// The path is every track segment in file order, or every `rte` when the tracks do not hold two different
    /// positions. A gap between segments counts as a straight line. Consecutive points at the same position count
    /// once.
    ///
    /// - Parameters:
    ///   - name: Overrides the name in the file. Without either, the name is the first track's or route's, or
    ///     "Route".
    ///   - simplification: How far the kept points may stray from the file's path.
    public init(
        gpx document: GPXDocument, id: UUID = UUID(), name: String? = nil,
        simplification: RouteSimplification = RouteSimplification()
    ) throws(RouteError) {
        var path = SourcePath(document.tracks.flatMap(\.points), names: document.tracks.map(\.name))
        if path.positions.count < 2 {
            path = SourcePath(document.routes.flatMap(\.points), names: document.routes.map(\.name))
        }
        let positions = path.positions
        guard positions.count > 1 else { throw .noPath }

        var distances = [0.0]
        distances.reserveCapacity(positions.count)
        for (previous, next) in zip(positions, positions.dropFirst()) {
            distances.append(
                distances[distances.count - 1] + previous.coordinate.distance(to: next.coordinate).meters)
        }

        let elevations = ElevationProfile.smoothed(positions.map(\.elevation), at: distances)
        let elevationChange = elevations.map { ElevationProfile.change(over: $0) }
        // Decoding has the same limit, so every route that can be made can also be read back.
        let totals = [
            distances[distances.count - 1], elevationChange?.climb.meters ?? 0, elevationChange?.descent.meters ?? 0
        ]
        guard totals.allSatisfy({ $0 <= RouteResolution.longestMeters }) else { throw .tooLong }
        let kept = simplification.keptIndices(
            of: positions.map(\.coordinate), distances: distances, elevations: elevations)

        self.init(
            id: id,
            name: name ?? document.name ?? path.name ?? "Route",
            points: kept.map { index in
                Point(
                    latitude: positions[index].coordinate.latitude,
                    longitude: positions[index].coordinate.longitude,
                    elevation: elevations.map { RouteResolution.roundedMeters($0[index]) },
                    distanceFromStart: Distance(meters: RouteResolution.roundedMeters(distances[index])))
            },
            waypoints: document.waypoints.compactMap(Waypoint.init(gpx:)),
            elevationChange: elevationChange,
            sourcePointCount: path.sourcePointCount)
    }

    private struct Position {
        let coordinate: Coordinate
        var elevation: Double?
    }

    /// The path held by a file's tracks, or by its routes.
    private struct SourcePath {
        let positions: [Position]
        let name: String?
        let sourcePointCount: Int

        init(_ points: [GPXPoint], names: [String?]) {
            positions = Route.distinctPositions(points)
            name = names.lazy.compactMap { $0 }.first
            sourcePointCount = points.count
        }
    }

    /// The points with usable coordinates, rounded, with runs at one position merged. A merged run takes its first
    /// elevation.
    private static func distinctPositions(_ points: [GPXPoint]) -> [Position] {
        var positions: [Position] = []
        positions.reserveCapacity(points.count)
        for point in points {
            guard let coordinate = RouteResolution.coordinate(point) else { continue }
            let elevation = point.elevation.flatMap(RouteResolution.usableElevation)
            if positions.last?.coordinate == coordinate {
                if positions[positions.count - 1].elevation == nil {
                    positions[positions.count - 1].elevation = elevation
                }
            } else {
                positions.append(Position(coordinate: coordinate, elevation: elevation))
            }
        }
        return positions
    }
}

extension Route.Waypoint {
    fileprivate init?(gpx waypoint: GPXWaypoint) {
        guard let coordinate = RouteResolution.coordinate(waypoint.point) else { return nil }
        self.init(
            name: waypoint.name, description: waypoint.description,
            latitude: coordinate.latitude, longitude: coordinate.longitude,
            elevation: waypoint.point.elevation.flatMap(RouteResolution.usableElevation))
    }
}

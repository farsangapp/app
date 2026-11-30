import Foundation

/// A planned path to follow, built from a GPX file: what the app stores and sends to the watch.
///
/// It is not the recorded path of a workout; that is a series of ``RoutePoint`` GPS fixes.
///
/// Distances and elevation stats are measured on every position in the file, then the points are simplified. So
/// ``totalDistance``, ``elevationChange`` and each point's distance describe the file's path, and are a little
/// longer than the straight lines between the kept points add up to.
///
/// Values are rounded to the resolution of the synced encoding (a millionth of a degree and a decimeter), so a
/// decoded route equals the one that was encoded.
public struct Route: Sendable, Hashable, Identifiable {
    /// One kept position on the path.
    public struct Point: Sendable, Hashable {
        /// Degrees, in -90...90.
        public let latitude: Double
        /// Degrees, in -180...180.
        public let longitude: Double
        /// Smoothed elevation in meters above sea level. Either every point of a route has one or none does: gaps
        /// in the file are filled in along the distance.
        public let elevation: Double?
        /// How far along the path this point is.
        public let distanceFromStart: Distance

        public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    }

    /// A named place from the file. It need not be on the path.
    public struct Waypoint: Sendable, Hashable, Codable {
        public let name: String?
        public let description: String?
        public let latitude: Double
        public let longitude: Double
        /// Meters above sea level, as the file gives it.
        public let elevation: Double?

        public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    }

    /// The smallest latitude and longitude box around the path's points. Waypoints are not included.
    public struct Bounds: Sendable, Hashable {
        public let south: Double
        /// Greater than ``east`` when the box crosses the 180th meridian.
        public let west: Double
        public let north: Double
        public let east: Double
    }

    /// Total rise and fall along the path, ignoring the small ups and downs of GPS noise.
    public struct ElevationChange: Sendable, Hashable {
        public let climb: Distance
        public let descent: Distance
    }

    /// The easy running pace ``estimatedDuration(at:)`` assumes unless told otherwise: 6:00 per kilometer.
    public static let assumedPace = Pace(secondsPerKilometer: 360)

    public let id: UUID
    public var name: String
    /// The path in order, at least two points.
    public let points: [Point]
    public let waypoints: [Waypoint]
    public let bounds: Bounds
    /// `nil` when the file gives fewer than two elevations, so callers show a placeholder instead of zero.
    public let elevationChange: ElevationChange?
    /// How many path points the file had, before duplicates were dropped and the path was simplified.
    /// ``points`` has the number kept.
    public let sourcePointCount: Int

    public var totalDistance: Distance { points.last?.distanceFromStart ?? .zero }

    init(
        id: UUID, name: String, points: [Point], waypoints: [Waypoint], elevationChange: ElevationChange?,
        sourcePointCount: Int
    ) {
        self.id = id
        self.name = name
        self.points = points
        self.waypoints = waypoints
        self.bounds = Bounds(around: points)
        self.elevationChange = elevationChange
        self.sourcePointCount = sourcePointCount
    }

    /// The time to cover the whole route at an even pace, ignoring climb. `nil` unless the pace is positive.
    public func estimatedDuration(at pace: Pace = assumedPace) -> TimeInterval? {
        guard pace.secondsPerKilometer > 0, pace.secondsPerKilometer.isFinite else { return nil }
        return pace.secondsPerKilometer * totalDistance.kilometers
    }
}

extension Route.Bounds {
    /// Longitudes are followed along the path, so a path over the 180th meridian does not get a box around the
    /// rest of the globe.
    fileprivate init(around points: [Route.Point]) {
        let latitudes = points.map(\.latitude)
        let first = points.first?.longitude ?? 0
        var previous = first
        var unwrapped = first
        var lowest = (unwrapped: first, longitude: first)
        var highest = lowest
        for point in points.dropFirst() {
            unwrapped += Coordinate.wrappedDegrees(point.longitude - previous)
            previous = point.longitude
            if unwrapped < lowest.unwrapped { lowest = (unwrapped, point.longitude) }
            if unwrapped > highest.unwrapped { highest = (unwrapped, point.longitude) }
        }
        let circlesTheGlobe = highest.unwrapped - lowest.unwrapped >= 360
        self.init(
            south: latitudes.min() ?? 0, west: circlesTheGlobe ? -180 : lowest.longitude,
            north: latitudes.max() ?? 0, east: circlesTheGlobe ? 180 : highest.longitude)
    }
}

extension Coordinate {
    /// A difference of two longitudes, taken the short way around the globe.
    static func wrappedDegrees(_ difference: Double) -> Double {
        if difference > 180 { return difference - 360 }
        if difference < -180 { return difference + 360 }
        return difference
    }
}

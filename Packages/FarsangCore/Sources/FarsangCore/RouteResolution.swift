/// The precision and limits of a stored ``Route``, shared by building and decoding.
enum RouteResolution {
    /// About 11 cm of latitude.
    static let unitsPerDegree = 1_000_000.0
    /// Decimeters.
    static let unitsPerMeter = 10.0
    /// Generous limits in meters. An elevation outside them is a broken value.
    static let elevationRange = -12_000.0...100_000.0

    /// No real path or total climb is this long, in meters, and every count of decimeters up to it converts back to
    /// an integer exactly.
    static let longestMeters = 1_000_000_000.0

    static func roundedDegrees(_ value: Double) -> Double {
        (value * unitsPerDegree).rounded() / unitsPerDegree
    }

    static func roundedMeters(_ meters: Double) -> Double {
        (meters * unitsPerMeter).rounded() / unitsPerMeter
    }

    static func isLatitude(_ degrees: Double) -> Bool { (-90...90).contains(degrees) }

    static func isLongitude(_ degrees: Double) -> Bool { (-180...180).contains(degrees) }

    /// The rounded position of a GPX point, or `nil` when it is out of range. ``GPXParser`` never produces such a
    /// point, but a hand-made ``GPXDocument`` can.
    static func coordinate(_ point: GPXPoint) -> Coordinate? {
        guard isLatitude(point.latitude), isLongitude(point.longitude) else { return nil }
        return Coordinate(latitude: roundedDegrees(point.latitude), longitude: roundedDegrees(point.longitude))
    }

    static func usableElevation(_ meters: Double) -> Double? {
        elevationRange.contains(meters) ? roundedMeters(meters) : nil
    }
}

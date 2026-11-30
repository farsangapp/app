import Foundation

@testable import FarsangCore

/// A GPX position `north` and `east` meters from a made-up origin on the equator, where a degree of longitude is as
/// long as a degree of latitude.
func gpxPoint(north: Double, east: Double = 0, elevation: Double? = nil) -> GPXPoint {
    return GPXPoint(latitude: north / metersPerDegree, longitude: east / metersPerDegree, elevation: elevation)
}

/// Points every `step` meters along straight legs between the given corners, given as (north, east) meters.
func path(_ corners: [(north: Double, east: Double)], step: Double = 10) -> [GPXPoint] {
    guard let first = corners.first else { return [] }
    var points = [gpxPoint(north: first.north, east: first.east)]
    for (start, end) in zip(corners, corners.dropFirst()) {
        let north = end.north - start.north
        let east = end.east - start.east
        let count = max(1, Int((hypot(north, east) / step).rounded()))
        for index in 1...count {
            let fraction = Double(index) / Double(count)
            points.append(gpxPoint(north: start.north + north * fraction, east: start.east + east * fraction))
        }
    }
    return points
}

func trackDocument(_ points: [GPXPoint]) -> GPXDocument {
    GPXDocument(tracks: [GPXTrack(segments: [GPXTrackSegment(points: points)])])
}

/// A route straight north with one point every `step` meters and the given elevations.
func hillRoute(_ elevations: [Double?], step: Double = 10) -> GPXDocument {
    trackDocument(
        elevations.enumerated().map { gpxPoint(north: Double($0.offset) * step, elevation: $0.element) })
}

/// Whether the route keeps a point within `tolerance` meters of the given position.
func hasPoint(_ route: Route, north: Double, east: Double = 0, within tolerance: Double = 1) -> Bool {
    let target = gpxPoint(north: north, east: east)
    let coordinate = Coordinate(latitude: target.latitude, longitude: target.longitude)
    return route.points.contains { $0.coordinate.distance(to: coordinate).meters <= tolerance }
}

/// SplitMix64, so "random" walks are the same on every run.
struct SeededGenerator: RandomNumberGenerator {
    var seed: UInt64

    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var value = seed
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

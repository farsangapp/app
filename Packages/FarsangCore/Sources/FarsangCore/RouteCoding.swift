import Foundation

/// The synced and stored form of a ``Route``.
///
/// Points are parallel integer arrays, which take a fraction of the space of one object per point. Each entry is the
/// difference from the one before, starting from zero. Latitudes and longitudes are in millionths of a degree;
/// distances from the start and elevations are in decimeters, as are `climb` and `descent`. A route without
/// elevation has no `elevations`, `climb` or `descent`.
///
/// Both apps read this, possibly in different versions. Change ``currentVersion`` with any change an older copy
/// would misread.
extension Route: Codable {
    private static let currentVersion = 1

    fileprivate enum CodingKeys: String, CodingKey {
        case version, id, name, sourcePointCount, latitudes, longitudes, distances, elevations, climb, descent
        case waypoints
    }

    /// The bytes to send between the apps: the format above as JSON with sorted keys, so that equal routes give
    /// equal bytes.
    public func syncData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    /// Reads ``syncData()``.
    public init(syncData: Data) throws {
        self = try JSONDecoder().decode(Route.self, from: syncData)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentVersion, forKey: .version)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(sourcePointCount, forKey: .sourcePointCount)
        let degrees = RouteResolution.unitsPerDegree
        let meters = RouteResolution.unitsPerMeter
        try container.encode(Self.deltas(points.map(\.latitude), scale: degrees), forKey: .latitudes)
        try container.encode(Self.deltas(points.map(\.longitude), scale: degrees), forKey: .longitudes)
        try container.encode(
            Self.deltas(points.map(\.distanceFromStart.meters), scale: meters), forKey: .distances)
        if let elevationChange {
            try container.encode(Self.deltas(points.compactMap(\.elevation), scale: meters), forKey: .elevations)
            try container.encode(Self.units(elevationChange.climb.meters, scale: meters), forKey: .climb)
            try container.encode(Self.units(elevationChange.descent.meters, scale: meters), forKey: .descent)
        }
        try container.encode(waypoints, forKey: .waypoints)
    }

    /// Throws a `DecodingError` for data that does not describe a route, so a damaged file cannot break the
    /// guarantees the rest of the app relies on.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else {
            throw container.invalid(.version, "Unknown route version \(version).")
        }

        let elevationChange = try container.elevationChange()
        let points = try container.points(withElevation: elevationChange != nil)
        let sourcePointCount = try container.decode(Int.self, forKey: .sourcePointCount)
        guard sourcePointCount >= points.count else {
            throw container.invalid(.sourcePointCount, "A route cannot have more points than its source.")
        }
        let waypoints = try container.decode([Waypoint].self, forKey: .waypoints)
        let waypointsAreInRange = waypoints.allSatisfy {
            RouteResolution.isLatitude($0.latitude) && RouteResolution.isLongitude($0.longitude)
                && $0.elevation.map(RouteResolution.elevationRange.contains) ?? true
        }
        guard waypointsAreInRange else { throw container.invalid(.waypoints, "A waypoint is out of range.") }

        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            points: points,
            waypoints: waypoints,
            elevationChange: elevationChange,
            sourcePointCount: sourcePointCount)
    }

    /// `Int64` because `Int` is 32 bits on many watches.
    private static func units(_ value: Double, scale: Double) -> Int64 {
        Int64((value * scale).rounded())
    }

    private static func deltas(_ values: [Double], scale: Double) -> [Int64] {
        var previous: Int64 = 0
        return values.map { value in
            let current = units(value, scale: scale)
            defer { previous = current }
            return current - previous
        }
    }
}

extension KeyedDecodingContainer where Key == Route.CodingKeys {
    fileprivate func invalid(_ key: Key, _ reason: String) -> DecodingError {
        .dataCorruptedError(forKey: key, in: self, debugDescription: reason)
    }

    fileprivate func points(withElevation: Bool) throws -> [Route.Point] {
        let latitudes = try runningTotals(.latitudes, scale: RouteResolution.unitsPerDegree)
        let longitudes = try runningTotals(.longitudes, scale: RouteResolution.unitsPerDegree)
        let distances = try runningTotals(.distances, scale: RouteResolution.unitsPerMeter)
        var elevations: [Double]?
        if withElevation { elevations = try runningTotals(.elevations, scale: RouteResolution.unitsPerMeter) }

        let count = latitudes.count
        guard count > 1 else { throw invalid(.latitudes, "A route needs two points.") }
        guard latitudes.allSatisfy(RouteResolution.isLatitude) else {
            throw invalid(.latitudes, "A latitude is out of range.")
        }
        guard longitudes.count == count, longitudes.allSatisfy(RouteResolution.isLongitude) else {
            throw invalid(.longitudes, "A longitude is missing or out of range.")
        }
        let distancesAreInOrder = distances.first == 0 && zip(distances, distances.dropFirst()).allSatisfy(<=)
        guard distances.count == count, distancesAreInOrder, (distances.last ?? 0) <= RouteResolution.longestMeters
        else {
            throw invalid(.distances, "Distances must start at zero, never decrease and match the points.")
        }
        if let elevations {
            guard elevations.count == count, elevations.allSatisfy(RouteResolution.elevationRange.contains) else {
                throw invalid(.elevations, "An elevation is missing or out of range.")
            }
        }
        return (0..<count).map { index in
            Route.Point(
                latitude: latitudes[index], longitude: longitudes[index], elevation: elevations?[index],
                distanceFromStart: Distance(meters: distances[index]))
        }
    }

    /// `nil` for a route without elevation.
    fileprivate func elevationChange() throws -> Route.ElevationChange? {
        guard contains(.elevations) else {
            guard !contains(.climb), !contains(.descent) else {
                throw invalid(.elevations, "A route with climb or descent needs elevations.")
            }
            return nil
        }
        return Route.ElevationChange(climb: try total(.climb), descent: try total(.descent))
    }

    private func total(_ key: Key) throws -> Distance {
        let meters = Double(try decode(Int64.self, forKey: key)) / RouteResolution.unitsPerMeter
        guard (0...RouteResolution.longestMeters).contains(meters) else {
            throw invalid(key, "A total is out of range.")
        }
        return Distance(meters: meters)
    }

    /// The values of a delta-encoded array, divided back into degrees or meters.
    private func runningTotals(_ key: Key, scale: Double) throws -> [Double] {
        var total: Int64 = 0
        return try decode([Int64].self, forKey: key).map { delta in
            let (sum, overflowed) = total.addingReportingOverflow(delta)
            guard !overflowed else { throw invalid(key, "The values overflow.") }
            total = sum
            return Double(total) / scale
        }
    }
}

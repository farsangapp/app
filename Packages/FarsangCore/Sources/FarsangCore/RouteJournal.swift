import Foundation

/// One GPS fix of a workout route, with the fields HealthKit stores for it.
public struct RoutePoint: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let latitude: Double
    public let longitude: Double
    public let altitude: Double
    public let horizontalAccuracy: Double
    public let verticalAccuracy: Double
    public let course: Double
    public let speed: Double

    public init(
        timestamp: Date, latitude: Double, longitude: Double, altitude: Double, horizontalAccuracy: Double,
        verticalAccuracy: Double, course: Double, speed: Double
    ) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy
        self.course = course
        self.speed = speed
    }

    public var locationSample: LocationSample {
        LocationSample(
            timestamp: timestamp, coordinate: Coordinate(latitude: latitude, longitude: longitude),
            horizontalAccuracy: horizontalAccuracy)
    }
}

/// The route of the workout in progress, kept on disk so it survives the app quitting mid-run.
///
/// HealthKit recovers a workout session after a relaunch but not a route builder, so the recorder writes every fix
/// it adds to the route here as well, and replays them into a new route builder after recovery. One JSON object per
/// line; a line cut short by a crash is skipped on load, and the next append starts on a new line.
public struct RouteJournal: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func append(_ points: [RoutePoint]) throws {
        guard !points.isEmpty else { return }
        let encoder = JSONEncoder()
        var data = Data()
        for point in points {
            data.append(try encoder.encode(point))
            data.append(Self.newline)
        }
        let manager = FileManager.default
        if !manager.fileExists(atPath: fileURL.path) {
            try manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return
        }
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([Self.newline]) {
                data.insert(Self.newline, at: 0)
            }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: data)
    }

    /// Every point that could be read, in the order written. Empty when nothing was written.
    public func load() -> [RoutePoint] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        return data.split(separator: Self.newline).compactMap { try? decoder.decode(RoutePoint.self, from: $0) }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    private static let newline = UInt8(ascii: "\n")
}

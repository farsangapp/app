import Foundation
import Testing

@testable import FarsangCore

struct RouteCodingTests {
    private static let golden = """
        {"climb":250,"descent":100,"distances":[0,11119,11120],"elevations":[1000,250,-100],\
        "id":"00000000-0000-0000-0000-000000000001","latitudes":[0,10000,0],"longitudes":[0,0,10000],\
        "name":"Golden","sourcePointCount":3,"version":1,\
        "waypoints":[{"description":"Turn right","elevation":125.5,"latitude":0.01,"longitude":0,"name":"Right"}]}
        """

    private static func goldenRoute() throws -> Route {
        var document = trackDocument([
            GPXPoint(latitude: 0, longitude: 0, elevation: 100),
            GPXPoint(latitude: 0.01, longitude: 0, elevation: 125),
            GPXPoint(latitude: 0.01, longitude: 0.01, elevation: 115)
        ])
        document.waypoints = [
            GPXWaypoint(
                name: "Right", description: "Turn right",
                point: GPXPoint(latitude: 0.01, longitude: 0, elevation: 125.5))
        ]
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        return try Route(gpx: document, id: id, name: "Golden")
    }

    @Test func roundTripsExactly() throws {
        let wiggle = (0...500).map {
            gpxPoint(north: Double($0) * 7.3, east: 40 * sin(Double($0) / 5), elevation: 300 + Double($0 % 90) / 7)
        }
        var document = trackDocument(wiggle)
        document.waypoints = [GPXWaypoint(point: gpxPoint(north: 12.345_678_9, east: -3.21))]
        let route = try Route(gpx: document, name: "Wiggle")

        let decoded = try Route(syncData: route.syncData())

        #expect(decoded == route)
        #expect(try decoded.syncData() == route.syncData())
    }

    @Test func roundTripsThroughAPropertyListWithoutElevation() throws {
        let route = try Route(gpx: trackDocument(path([(0, 0), (500, 0), (500, 500)])))

        let data = try PropertyListEncoder().encode(route)

        #expect(try PropertyListDecoder().decode(Route.self, from: data) == route)
    }

    /// Fails when the synced format changes. A change that old copies cannot read needs a new version number.
    @Test func encodesTheDocumentedFormat() throws {
        let text = String(bytes: try Self.goldenRoute().syncData(), encoding: .utf8)

        #expect(text == Self.golden)
    }

    @Test func decodesTheDocumentedFormat() throws {
        let route = try Route(syncData: Data(Self.golden.utf8))

        #expect(route == (try Self.goldenRoute()))
    }

    @Test func takesFewBytesPerPoint() throws {
        let zigzag = (0..<1_000).map {
            gpxPoint(north: Double($0) * 10, east: $0.isMultiple(of: 2) ? 0 : 30, elevation: 500)
        }

        let route = try Route(gpx: trackDocument(zigzag))

        #expect(route.points.count == 1_000)
        #expect(try route.syncData().count < 1_000 * 20)
    }

    @Test(arguments: [
        (#""version":1"#, #""version":2"#),
        (#""latitudes":[0,10000,0]"#, #""latitudes":[0,10000]"#),
        (#""longitudes":[0,0,10000]"#, #""longitudes":[0,0,10000,1]"#),
        (#""elevations":[1000,250,-100]"#, #""elevations":[1000]"#),
        (#""latitudes":[0,10000,0]"#, #""latitudes":[0,100000000,0]"#),
        (#""latitudes":[0,10000,0]"#, #""latitudes":[9223372036854775807,1,0]"#),
        (#""longitudes":[0,0,10000]"#, #""longitudes":[0,0,200000000]"#),
        (#""distances":[0,11119,11120]"#, #""distances":[0,11119,-1]"#),
        (#""distances":[0,11119,11120]"#, #""distances":[5,11119,11120]"#),
        (#""sourcePointCount":3"#, #""sourcePointCount":2"#),
        (#""climb":250"#, #""climb":-1"#),
        (#""climb":250"#, #""climb":9223372036854775807"#),
        (#""distances":[0,11119,11120]"#, #""distances":[0,11119,9223372036854700000]"#),
        (#""elevation":125.5"#, #""elevation":1e300"#),
        (#""elevations":[1000,250,-100],"#, ""),
        (#""descent":100,"#, "")
    ])
    func rejectsDataThatDoesNotDescribeARoute(_ change: (String, String)) throws {
        try #require(Self.golden.contains(change.0))
        let broken = Self.golden.replacingOccurrences(of: change.0, with: change.1)

        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Route.self, from: Data(broken.utf8)) }
    }

    @Test(arguments: [#""climb":250,"#, #""descent":100,"#])
    func rejectsATotalWithoutElevations(_ total: String) {
        let json = """
            {\(total)"distances":[0,100],"id":"00000000-0000-0000-0000-000000000001","latitudes":[0,10],\
            "longitudes":[0,0],"name":"x","sourcePointCount":2,"version":1,"waypoints":[]}
            """

        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Route.self, from: Data(json.utf8)) }
    }

    @Test func rejectsARouteOfOnePoint() {
        let json = """
            {"distances":[0],"id":"00000000-0000-0000-0000-000000000001","latitudes":[0],"longitudes":[0],\
            "name":"x","sourcePointCount":1,"version":1,"waypoints":[]}
            """

        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Route.self, from: Data(json.utf8)) }
    }
}

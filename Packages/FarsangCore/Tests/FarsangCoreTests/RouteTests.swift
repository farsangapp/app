import Foundation
import Testing

@testable import FarsangCore

struct RouteTests {
    @Test func measuresCumulativeAndTotalDistance() throws {
        let document = trackDocument([gpxPoint(north: 0), gpxPoint(north: 300), gpxPoint(north: 300, east: 400)])

        let route = try Route(gpx: document)

        let distances = route.points.map(\.distanceFromStart.meters)
        try #require(distances.count == 3)
        #expect(distances[0] == 0)
        #expect(abs(distances[1] - 300) < 0.3)
        #expect(abs(distances[2] - 700) < 0.3)
        #expect(route.totalDistance == route.points.last?.distanceFromStart)
    }

    @Test func joinsEveryTrackSegmentInFileOrderAndPrefersTracksOverRoutes() throws {
        let document = GPXDocument(
            tracks: [
                GPXTrack(segments: [
                    GPXTrackSegment(points: [gpxPoint(north: 0)]),
                    GPXTrackSegment(points: [gpxPoint(north: 100)])
                ]),
                GPXTrack(segments: [GPXTrackSegment(points: [gpxPoint(north: 100, east: 100)])])
            ],
            routes: [GPXRoute(points: [gpxPoint(north: 0), gpxPoint(north: 5_000)])])

        let route = try Route(gpx: document)

        #expect(abs(route.totalDistance.meters - 200) < 0.3)
    }

    @Test func usesRoutePointsWhenThereIsNoTrack() throws {
        let document = GPXDocument(
            tracks: [GPXTrack()], routes: [GPXRoute(points: [gpxPoint(north: 0), gpxPoint(north: 500)])])

        let route = try Route(gpx: document)

        #expect(abs(route.totalDistance.meters - 500) < 0.3)
    }

    @Test(arguments: [[0.0], [0, 0, 0]])
    func usesRoutePointsWhenTheTrackHasNoPath(_ trackNorths: [Double]) throws {
        var document = trackDocument(trackNorths.map { gpxPoint(north: $0) })
        document.tracks[0].name = "Leftover"
        document.routes = [GPXRoute(name: "Plan", points: [gpxPoint(north: 0), gpxPoint(north: 500)])]

        let route = try Route(gpx: document)

        #expect(route.name == "Plan")
        #expect(route.sourcePointCount == 2)
        #expect(abs(route.totalDistance.meters - 500) < 0.3)
    }

    /// Jumping from one side of the globe to the other 60 times covers more than a million kilometers.
    @Test func rejectsAPathLongerThanAnyRealOne() {
        let jumps = (0..<60).map { GPXPoint(latitude: 0, longitude: $0.isMultiple(of: 2) ? 0 : 180) }

        #expect(throws: RouteError.tooLong) { try Route(gpx: trackDocument(jumps)) }
    }

    @Test func rejectsMoreClimbThanAnyRealRoute() {
        let swings = (0..<20_000).map { $0.isMultiple(of: 2) ? -12_000.0 : 100_000 }

        #expect(throws: RouteError.tooLong) { try Route(gpx: hillRoute(swings, step: 500)) }
    }

    @Test(arguments: [
        GPXDocument(waypoints: [GPXWaypoint(point: gpxPoint(north: 0))]),
        trackDocument([gpxPoint(north: 0)]),
        trackDocument([gpxPoint(north: 0), gpxPoint(north: 0), gpxPoint(north: 0)])
    ])
    func rejectsAFileWithoutAPathOfTwoDifferentPositions(_ document: GPXDocument) {
        #expect(throws: RouteError.noPath) { try Route(gpx: document) }
    }

    @Test func keepsOneCopyOfADuplicatedStartPoint() throws {
        let document = trackDocument([
            gpxPoint(north: 0), gpxPoint(north: 0, elevation: 12), gpxPoint(north: 0, elevation: 90),
            gpxPoint(north: 200, elevation: 12), gpxPoint(north: 200, east: 200, elevation: 12)
        ])

        let route = try Route(gpx: document)

        #expect(route.points.count == 3)
        #expect(route.sourcePointCount == 5)
        #expect(route.points.first?.elevation == 12)
        #expect(abs(route.totalDistance.meters - 400) < 0.3)
    }

    @Test func takesItsNameFromTheCallerThenTheFileThenThePath() throws {
        let id = UUID()
        var document = trackDocument([gpxPoint(north: 0), gpxPoint(north: 100)])
        #expect(try Route(gpx: document).name == "Route")

        document.tracks[0].name = "Track name"
        #expect(try Route(gpx: document).name == "Track name")

        document.name = "File name"
        #expect(try Route(gpx: document).name == "File name")

        let named = try Route(gpx: document, id: id, name: "Mine")
        #expect(named.name == "Mine")
        #expect(named.id == id)
    }

    @Test func keepsWaypoints() throws {
        var document = trackDocument([gpxPoint(north: 0), gpxPoint(north: 100)])
        document.waypoints = [
            GPXWaypoint(name: "Left", description: "Turn left", point: gpxPoint(north: 50, elevation: 7))
        ]

        let waypoint = try #require(try Route(gpx: document).waypoints.first)

        #expect(waypoint.name == "Left")
        #expect(waypoint.description == "Turn left")
        #expect(waypoint.elevation == 7)
        #expect(abs(waypoint.coordinate.latitude - gpxPoint(north: 50).latitude) < 1e-6)
    }

    @Test func boundsCoverThePath() throws {
        let route = try Route(
            gpx: trackDocument(path([(0, 0), (500, 0), (500, 300), (-200, 300), (-200, -100)])))

        let low = gpxPoint(north: -200, east: -100)
        let high = gpxPoint(north: 500, east: 300)
        #expect(abs(route.bounds.south - low.latitude) < 1e-6)
        #expect(abs(route.bounds.west - low.longitude) < 1e-6)
        #expect(abs(route.bounds.north - high.latitude) < 1e-6)
        #expect(abs(route.bounds.east - high.longitude) < 1e-6)
    }

    @Test func boundsAcrossTheAntimeridianStayNarrow() throws {
        let route = try Route(
            gpx: trackDocument([
                GPXPoint(latitude: 0, longitude: 179.999), GPXPoint(latitude: 0.001, longitude: -179.999)
            ]))

        #expect(route.bounds.west == 179.999)
        #expect(route.bounds.east == -179.999)
        #expect(abs(route.totalDistance.meters - 248.6) < 1)
    }

    @Test func estimatesDurationAtAnAssumedPace() throws {
        let route = try Route(gpx: trackDocument([gpxPoint(north: 0), gpxPoint(north: 5_000)]))

        let duration = try #require(route.estimatedDuration(at: Pace(secondsPerKilometer: 300)))

        #expect(abs(duration - 1_500) < 1)
        #expect(route.estimatedDuration() == route.estimatedDuration(at: Route.assumedPace))
    }

    @Test(arguments: [0, -300, .infinity, .nan])
    func hasNoEstimateForAMeaninglessPace(_ seconds: Double) throws {
        let route = try Route(gpx: trackDocument([gpxPoint(north: 0), gpxPoint(north: 5_000)]))

        #expect(route.estimatedDuration(at: Pace(secondsPerKilometer: seconds)) == nil)
    }
}

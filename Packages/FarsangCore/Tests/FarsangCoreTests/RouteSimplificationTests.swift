import Foundation
import Testing

@testable import FarsangCore

struct RouteSimplificationTests {
    @Test func reducesAStraightLineToItsEndsAndReportsBothCounts() throws {
        let route = try Route(gpx: trackDocument(path([(0, 0), (900, 0)])))

        #expect(route.sourcePointCount == 91)
        #expect(route.points.count == 2)
    }

    @Test func measuresDistanceBeforeSimplifying() throws {
        let zigzag = (0...100).map { gpxPoint(north: Double($0) * 10, east: $0.isMultiple(of: 2) ? 0 : 3) }
        let expected = 100 * hypot(10.0, 3.0)

        let route = try Route(gpx: trackDocument(zigzag))

        #expect(route.points.count == 2)
        #expect(abs(route.totalDistance.meters - expected) < 1)
    }

    @Test func keepsSharpCorners() throws {
        let corners: [(north: Double, east: Double)] = [(0, 0), (300, 0), (300, 40), (340, 40), (340, 300)]

        let route = try Route(gpx: trackDocument(path(corners, step: 2)))

        #expect(route.points.count == corners.count)
        for corner in corners {
            #expect(hasPoint(route, north: corner.north, east: corner.east))
        }
    }

    @Test func keepsTheShapeOfAClosedLoop() throws {
        let corners: [(north: Double, east: Double)] = [(0, 0), (500, 0), (500, 500), (0, 500), (0, 0)]

        let route = try Route(gpx: trackDocument(path(corners)))

        #expect(route.points.count == 5)
        for corner in corners {
            #expect(hasPoint(route, north: corner.north, east: corner.east))
        }
        #expect(route.points.first?.coordinate == route.points.last?.coordinate)
        #expect(abs(route.totalDistance.meters - 2_000) < 1)
    }

    @Test func keepsTheTurnaroundOfAnOutAndBack() throws {
        let route = try Route(gpx: trackDocument(path([(0, 0), (1_000, 0), (0, 0)])))

        #expect(route.points.count == 3)
        #expect(hasPoint(route, north: 1_000))
        #expect(abs(route.totalDistance.meters - 2_000) < 1)
    }

    /// Every point here lies on the straight line from start to finish, so distance to that line alone would drop
    /// both turnarounds.
    @Test func keepsBothTurnaroundsWhenThePathDoublesBackBetweenItsEnds() throws {
        let route = try Route(gpx: trackDocument(path([(0, 0), (800, 0), (300, 0), (1_200, 0)])))

        #expect(route.points.count == 4)
        #expect(hasPoint(route, north: 800))
        #expect(hasPoint(route, north: 300))
    }

    /// The whole switchback fits within the tolerance of the line from start to finish.
    @Test func keepsTheTipsOfASwitchbackNarrowerThanTheTolerance() throws {
        let switchback: [(north: Double, east: Double)] = [(0, 0), (200, 0), (200, 2), (50, 2), (50, 4), (400, 4)]

        let route = try Route(gpx: trackDocument(path(switchback, step: 2)))

        #expect(hasPoint(route, north: 200, east: 1, within: 5))
        #expect(hasPoint(route, north: 50, east: 3, within: 5))
    }

    @Test func aLargerToleranceKeepsFewerPoints() throws {
        let wiggle = (0...200).map { gpxPoint(north: Double($0) * 10, east: 8 * sin(Double($0) / 3)) }
        let document = trackDocument(wiggle)

        let fine = try Route(gpx: document, simplification: .init(tolerance: Distance(meters: 1)))
        let coarse = try Route(gpx: document, simplification: .init(tolerance: Distance(meters: 20)))

        #expect(coarse.points.count == 2)
        #expect(fine.points.count > 20)
        #expect(fine.points.count < 201)
    }

    @Test func everyDroppedPointStaysWithinTheTolerance() throws {
        var generator = SeededGenerator(seed: 7)
        var north = 0.0
        var east = 0.0
        let walk = (0..<2_000).map { _ in
            north += Double.random(in: -8...12, using: &generator)
            east += Double.random(in: -8...12, using: &generator)
            return gpxPoint(north: north, east: east)
        }

        let route = try Route(gpx: trackDocument(walk))

        #expect(route.points.count < walk.count)
        for point in walk {
            let nearest = zip(route.points, route.points.dropFirst()).map { start, end in
                degreesToSegment(point, from: start.coordinate, to: end.coordinate)
            }.min()
            #expect((nearest ?? .infinity) * metersPerDegree <= 5.3)
        }
    }

    @Test func handlesManyPointsThatEachNeedKeeping() throws {
        let count = 60_000
        let zigzag = (0..<count).map { gpxPoint(north: Double($0) * 10, east: $0.isMultiple(of: 2) ? 0 : 30) }

        let route = try Route(gpx: trackDocument(zigzag))

        #expect(route.points.count == count)
    }

    @Test(.timeLimit(.minutes(1)))
    func reducesALargeStraightRouteToAHandfulOfPoints() throws {
        let points = (0..<60_000).map { gpxPoint(north: Double($0) * 3) }

        let route = try Route(gpx: trackDocument(points))

        #expect(route.sourcePointCount == 60_000)
        #expect(route.points.count <= 100)
    }

    @Test func zeroToleranceKeepsEveryCorner() throws {
        let zigzag = (0...20).map { gpxPoint(north: Double($0) * 10, east: $0.isMultiple(of: 2) ? 0 : 1) }

        let route = try Route(gpx: trackDocument(zigzag), simplification: .init(tolerance: .zero))

        #expect(route.points.count == zigzag.count)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [-1, -Double.infinity, .nan])
    func treatsAToleranceBelowZeroAsZero(_ meters: Double) throws {
        let document = trackDocument(path([(0, 0), (100, 0), (100, 100)]))

        let route = try Route(gpx: document, simplification: .init(tolerance: Distance(meters: meters)))
        let exact = try Route(gpx: document, id: route.id, simplification: .init(tolerance: .zero))

        #expect(route == exact)
    }

    /// Distance in degrees, which near the equator are the same length in both directions.
    private func degreesToSegment(_ point: GPXPoint, from start: Coordinate, to end: Coordinate) -> Double {
        let north = end.latitude - start.latitude
        let east = end.longitude - start.longitude
        let lengthSquared = north * north + east * east
        let dot = (point.latitude - start.latitude) * north + (point.longitude - start.longitude) * east
        let along = lengthSquared > 0 ? max(0, min(1, dot / lengthSquared)) : 0
        return hypot(
            point.latitude - start.latitude - along * north, point.longitude - start.longitude - along * east)
    }
}

import Foundation
import Testing

@testable import FarsangCore

struct RouteElevationTests {
    @Test func sumsClimbAndDescentOverAHill() throws {
        let ascent = (0...100).map { Double($0) }
        let descent = (1...60).map { 100 - Double($0) }

        let change = try #require(try Route(gpx: hillRoute(ascent + descent)).elevationChange)

        // Smoothing rounds off the summit by a few meters.
        #expect(abs(change.climb.meters - 100) < 3)
        #expect(abs(change.descent.meters - 60) < 3)
    }

    @Test func measuresASteadySlopeExactly() throws {
        let change = try #require(try Route(gpx: hillRoute((0...100).map { Double($0) * 0.5 })).elevationChange)

        #expect(abs(change.climb.meters - 50) < 0.2)
        #expect(change.descent.meters == 0)
    }

    /// Adding up every raw rise here would report hundreds of meters of climb on flat ground.
    @Test func ignoresGPSNoiseOnFlatGround() throws {
        let noisy = (0..<1_000).map { 100 + [0.0, 3, -2, 1, -3, 2, -1][$0 % 7] }

        let change = try #require(try Route(gpx: hillRoute(noisy, step: 3)).elevationChange)

        #expect(change.climb.meters < 5)
        #expect(change.descent.meters < 5)
    }

    @Test func ignoresASingleSpike() throws {
        var elevations: [Double?] = Array(repeating: 100, count: 200)
        elevations[100] = 140

        let change = try #require(try Route(gpx: hillRoute(elevations, step: 3)).elevationChange)

        #expect(change.climb.meters == 0)
        #expect(change.descent.meters == 0)
    }

    /// The first GPS fix is often the worst one, and nothing before it can average it out.
    @Test(arguments: [0, 1, 198, 199], [-30.0, 30])
    func ignoresASpikeAtEitherEnd(_ index: Int, _ error: Double) throws {
        var elevations: [Double?] = Array(repeating: 100, count: 200)
        elevations[index] = 100 + error

        let change = try #require(try Route(gpx: hillRoute(elevations, step: 3)).elevationChange)

        #expect(change.climb.meters == 0)
        #expect(change.descent.meters == 0)
    }

    @Test func ignoresABadFirstFixOnASlope() throws {
        var elevations: [Double?] = (0...100).map { Double($0) * 0.5 }
        elevations[0] = -30
        elevations[1] = -30

        let change = try #require(try Route(gpx: hillRoute(elevations)).elevationChange)

        #expect(abs(change.climb.meters - 50) < 0.2)
        #expect(change.descent.meters == 0)
    }

    /// Many fixes close together, while the altitude settles, say little about the slope of the path.
    @Test(arguments: [false, true])
    func inventsNoClimbFromACrowdOfFixesAtOneEnd(_ atTheFinish: Bool) throws {
        let waiting = (0..<40).map {
            gpxPoint(north: Double($0) * 0.15, elevation: 100 + 10 * Double($0) / 39)
        }
        let running = (0..<30).map { gpxPoint(north: 16 + Double($0) * 10, elevation: 110) }
        let points = waiting + running

        let change = try #require(
            try Route(gpx: trackDocument(atTheFinish ? points.reversed() : points)).elevationChange)

        #expect(change.climb.meters + change.descent.meters <= 10)
    }

    /// Noise too small to count must not turn into climb, however unevenly the fixes are spread along the path.
    @Test func inventsNoClimbFromSmallNoiseAtAnySpacing() throws {
        var generator = SeededGenerator(seed: 11)
        var worst = 0.0
        for _ in 0..<5_000 {
            var north = 0.0
            let points = (0..<Int.random(in: 2...150, using: &generator)).map { _ in
                let ranges = [0.2...0.4, 1...5, 3...3, 3...3, 8...25, 30...200]
                north += .random(in: ranges.randomElement(using: &generator) ?? 3...3, using: &generator)
                return gpxPoint(north: north, elevation: 100 + .random(in: -1.4...1.4, using: &generator))
            }
            let change = try #require(try Route(gpx: trackDocument(points)).elevationChange)
            worst = max(worst, change.climb.meters + change.descent.meters)
        }

        #expect(worst == 0)
    }

    @Test(arguments: [3.0, 10, 20])
    func ignoresABadFirstFixAtAnyCommonSpacing(_ step: Double) throws {
        var elevations: [Double?] = Array(repeating: 100, count: 100)
        elevations[0] = 70

        let change = try #require(try Route(gpx: hillRoute(elevations, step: step)).elevationChange)

        #expect(change.climb.meters == 0)
    }

    @Test func countsClimbBetweenWidelySpacedPoints() throws {
        let change = try #require(try Route(gpx: hillRoute([100, 130, 110, 150], step: 500)).elevationChange)

        #expect(change.climb.meters == 70)
        #expect(change.descent.meters == 20)
    }

    @Test func hasNoElevationStatsWithoutElevation() throws {
        let route = try Route(gpx: hillRoute([nil, nil, nil]))

        #expect(route.elevationChange == nil)
        #expect(route.points.allSatisfy { $0.elevation == nil })
    }

    @Test func treatsASingleElevationAsNone() throws {
        let route = try Route(gpx: hillRoute([nil, 200, nil]))

        #expect(route.elevationChange == nil)
        #expect(route.points.allSatisfy { $0.elevation == nil })
    }

    @Test func fillsMissingElevationAlongTheDistance() throws {
        let route = try Route(gpx: hillRoute([nil, 100, nil, nil, 130, nil], step: 200))

        let elevations = route.points.compactMap(\.elevation)
        #expect(elevations.count == route.points.count)
        #expect(elevations.first == 100)
        #expect(elevations.last == 130)
        #expect(route.elevationChange?.climb.meters == 30)
    }

    @Test(arguments: [1e300, -1e300, 200_000.0])
    func ignoresImpossibleElevations(_ elevation: Double) throws {
        let route = try Route(gpx: hillRoute([10, elevation, 10], step: 500))

        #expect(route.points.allSatisfy { $0.elevation == 10 })
    }

    @Test func keepsTheSummitOfAHillOnAStraightRoad() throws {
        let ascent = (0...100).map { Double($0) }
        let descent = (1...100).map { 100 - Double($0) }

        let route = try Route(gpx: hillRoute(ascent + descent))

        let summit = try #require(route.points.compactMap(\.elevation).max())
        #expect(summit > 95)
        #expect(route.points.count < 20)
    }
}

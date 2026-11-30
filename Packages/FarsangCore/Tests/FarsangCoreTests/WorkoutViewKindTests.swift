import FarsangCore
import Testing

@Suite("Workout view list")
struct WorkoutViewKindTests {
    @Test("with a route loaded, the Map comes first, then Metrics, Heart Rate Zones and Segment")
    func routeLoaded() {
        #expect(WorkoutViewKind.list(isRouteLoaded: true) == [.map, .metrics, .heartRateZones, .segment])
    }

    @Test("a free run has no Map and starts on Metrics")
    func freeRun() {
        #expect(WorkoutViewKind.list(isRouteLoaded: false) == [.metrics, .heartRateZones, .segment])
    }
}

/// One of the workout views in the middle of the run screen, which the Digital Crown scrolls between.
public enum WorkoutViewKind: Sendable, Hashable {
    case map
    case metrics
    case heartRateZones
    case segment

    /// The v1 views, top to bottom.
    private static let standardOrder: [WorkoutViewKind] = [.map, .metrics, .heartRateZones, .segment]

    /// The views a run shows, in order. The run screen opens on the first one.
    public static func list(isRouteLoaded: Bool) -> [WorkoutViewKind] {
        standardOrder.filter { isRouteLoaded || $0 != .map }
    }
}

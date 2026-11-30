/// One of the workout views in the middle of the run screen, which the Digital Crown scrolls between. The cases are
/// declared in their v1 order, top to bottom.
public enum WorkoutViewKind: Sendable, Hashable, CaseIterable {
    case map
    case metrics
    case heartRateZones
    case segment

    /// The views a run shows, in order. The run screen opens on the first one.
    public static func list(isRouteLoaded: Bool) -> [WorkoutViewKind] {
        allCases.filter { isRouteLoaded || $0 != .map }
    }
}

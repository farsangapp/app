import FarsangCore
import FarsangUI
import SwiftUI

/// The screen of a run in progress: the paging container filled with placeholder screens until the real ones replace
/// them. The Controls and Metrics placeholders carry the minimal buttons and live readout, so a run can be followed,
/// paused and ended meanwhile.
struct RunView: View {
    let controller: WorkoutController
    /// Whether the run is recorded with its GPS route, which needs location access.
    let recordsRoute: Bool
    /// Whether there is a route to follow, which adds the Map. Nothing loads one yet.
    var isRouteLoaded = false

    var body: some View {
        WorkoutPagingView(views: WorkoutViewKind.list(isRouteLoaded: isRouteLoaded)) {
            ControlsPlaceholder(controller: controller, recordsRoute: recordsRoute)
        } content: { view in
            switch view {
            case .map:
                PlaceholderScreen(title: "Map", systemImage: "map", tint: Palette.amber.color)
            case .metrics:
                MetricsPlaceholder(controller: controller, recordsRoute: recordsRoute)
            case .heartRateZones:
                PlaceholderScreen(title: "Heart Rate Zones", systemImage: "heart.fill", tint: Palette.red.color)
            case .segment:
                PlaceholderScreen(title: "Segment", systemImage: "flag.fill", tint: Palette.green.color)
            }
        }
    }
}

#Preview("Free run") {
    RunPreview { controller in
        RunView(controller: controller, recordsRoute: true)
    }
}

#Preview("Route loaded") {
    RunPreview { controller in
        RunView(controller: controller, recordsRoute: true, isRouteLoaded: true)
    }
}

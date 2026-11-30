import FarsangCore
import SwiftUI

/// Shows the permission screens until the watch can record, then the recording screen, and the run screen while a
/// run is in progress. A workout in progress, such as one recovered after a relaunch, always goes straight to the run
/// screen. A recorder failure while idle, such as a recovered run that could not be saved, shows on whichever screen
/// is up.
struct RootView: View {
    let controller: WorkoutController

    @Environment(\.scenePhase) private var scenePhase
    @State private var readiness: RecordingReadiness?

    var body: some View {
        content
            .task { await refresh() }
            .onChange(of: scenePhase) { _, phase in
                // The user may have changed a permission in Settings while away.
                if phase == .active { Task { await refresh() } }
            }
    }

    /// A run in progress or just ended can predate the readiness check, such as a recovered one, so only a known lack
    /// of location access counts.
    private var recordsRoute: Bool { readiness != .readyWithoutRoute }

    @ViewBuilder private var content: some View {
        switch controller.state {
        case .running, .paused:
            // One branch for both, so pausing keeps the run screen on the page it was on.
            RunView(controller: controller, recordsRoute: recordsRoute)
        case .ended:
            RecordingView(controller: controller, recordsRoute: recordsRoute)
        case .idle:
            switch readiness {
            case nil:
                ProgressView()
            case .needsRequest:
                PermissionsView(error: controller.lastError) {
                    readiness = await controller.requestAuthorization().readiness
                }
            case .healthDenied:
                HealthDeniedView(error: controller.lastError) {
                    await refresh()
                }
            case .ready, .readyWithoutRoute:
                RecordingView(controller: controller, recordsRoute: recordsRoute)
            }
        }
    }

    private func refresh() async {
        readiness = await controller.authorization().readiness
    }
}

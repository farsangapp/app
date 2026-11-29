import FarsangCore
import SwiftUI

/// Shows the permission screens until the watch can record, then the recording screen. A workout in progress, such
/// as one recovered after a relaunch, always goes straight to the recording screen. A recorder failure while idle,
/// such as a recovered run that could not be saved, shows on whichever screen is up.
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

    @ViewBuilder private var content: some View {
        if controller.state != .idle {
            RecordingView(controller: controller, hasRoute: readiness != .readyWithoutRoute)
        } else {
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
                RecordingView(controller: controller, hasRoute: readiness == .ready)
            }
        }
    }

    private func refresh() async {
        readiness = await controller.authorization().readiness
    }
}

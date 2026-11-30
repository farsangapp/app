import FarsangCore
import SwiftUI

/// Gives a preview a run in progress on the fake recorder.
struct RunPreview<Content: View>: View {
    @ViewBuilder let content: (WorkoutController) -> Content

    @State private var controller = WorkoutController(
        recorder: FakeWorkoutRecorder(),
        configuration: RunTracker.Configuration(heartRateZones: HeartRateZones(maxHeartRate: 190))
    )

    var body: some View {
        content(controller)
            .task { try? await controller.start() }
    }
}

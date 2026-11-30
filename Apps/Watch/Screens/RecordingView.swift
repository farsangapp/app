import FarsangCore
import FarsangUI
import SwiftUI

/// A minimal screen to start a run and to see how it ended. A run in progress is on `RunView`. The real start and
/// summary screens replace it in later tickets.
struct RecordingView: View {
    let controller: WorkoutController
    /// Whether the run is recorded with its GPS route, which needs location access.
    let recordsRoute: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.small) {
                LiveReadout(controller: controller)
                RecordingStatusText(controller: controller, recordsRoute: recordsRoute)
                RecordingButtons(controller: controller)
            }
        }
    }
}

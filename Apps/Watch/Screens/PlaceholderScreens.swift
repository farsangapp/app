import FarsangCore
import FarsangUI
import SwiftUI

/// Stands in for a workout view that isn't built yet.
struct PlaceholderScreen: View {
    let title: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(spacing: Spacing.medium) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(tint)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Coming soon")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Stands in for the Controls page, with only what a run can't do without: pause, resume and end.
struct ControlsPlaceholder: View {
    let controller: WorkoutController
    let recordsRoute: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.small) {
                RecordingButtons(controller: controller)
                RecordingStatusText(controller: controller, recordsRoute: recordsRoute)
            }
        }
    }
}

/// Stands in for the Metrics view, with the minimal live readout.
struct MetricsPlaceholder: View {
    let controller: WorkoutController
    let recordsRoute: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.small) {
                LiveReadout(controller: controller)
                RecordingStatusText(controller: controller, recordsRoute: recordsRoute)
            }
        }
    }
}

#Preview("Controls") {
    RunPreview { controller in
        ControlsPlaceholder(controller: controller, recordsRoute: true)
    }
}

#Preview("Map") {
    PlaceholderScreen(title: "Map", systemImage: "map", tint: Palette.amber.color)
}

#Preview("Metrics") {
    RunPreview { controller in
        MetricsPlaceholder(controller: controller, recordsRoute: true)
    }
}

#Preview("Heart Rate Zones") {
    PlaceholderScreen(title: "Heart Rate Zones", systemImage: "heart.fill", tint: Palette.red.color)
}

#Preview("Segment") {
    PlaceholderScreen(title: "Segment", systemImage: "flag.fill", tint: Palette.green.color)
}

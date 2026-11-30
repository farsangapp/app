import FarsangCore
import FarsangUI
import SwiftUI

// The minimal pieces to drive and watch the recording layer, shared by `RecordingView` and the run screen's
// placeholders until the real screens replace them.

/// The run's time, distance and heart rate, refreshed every second.
struct LiveReadout: View {
    let controller: WorkoutController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let snapshot = controller.snapshot(at: context.date)
            VStack(alignment: .leading, spacing: Spacing.small) {
                MetricView(
                    label: "Time", value: ElapsedTimeFormatter.string(fromSeconds: snapshot.elapsedTime),
                    tint: Palette.amber.color)
                MetricView(
                    label: "Distance",
                    value: DistanceFormatter.string(fromMeters: snapshot.distance.meters, unitSystem: .metric),
                    tint: Palette.green.color)
                MetricView(
                    label: "Heart rate", value: snapshot.currentHeartRate.map { String(Int($0.rounded())) } ?? "--",
                    unit: "bpm", tint: Palette.red.color)
            }
        }
    }
}

/// What the recorder is doing or what went wrong. Empty when there is nothing to say.
struct RecordingStatusText: View {
    let controller: WorkoutController
    let recordsRoute: Bool

    var body: some View {
        // Saving comes first: an error from earlier in the run would otherwise hide it. A failed save sets
        // `lastError` again once it is done.
        if controller.pendingOperation == .ending {
            Text("Saving to Health…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if let error = controller.lastError {
            RecorderErrorText(error: error)
        } else if controller.state == .ended {
            Text(Self.endedMessage(for: controller.recordedWorkout))
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if !recordsRoute {
            Text("Location is off, so this run is saved without a route.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// Success is only claimed for a workout the recorder handed back; nil means it could not be read back.
    private static func endedMessage(for workout: RecordedWorkout?) -> String {
        guard let workout else { return "Run ended." }
        return workout.routePointCount > 0 ? "Saved to Health with its route." : "Saved to Health."
    }
}

/// The lifecycle buttons for the current state.
///
/// They are disabled while the controller waits on the recorder. The lock lives in the controller, not in this view,
/// because the screen is replaced when the state changes mid-call and because a session that ends on its own saves
/// without any button.
struct RecordingButtons: View {
    let controller: WorkoutController

    var body: some View {
        Group {
            switch controller.state {
            case .idle:
                Button("Start") { run { try await controller.start() } }
            case .running:
                Button("Pause") { try? controller.pause() }
                Button("End", role: .destructive) { run { try await controller.end() } }
            case .paused:
                Button("Resume") { try? controller.resume() }
                Button("End", role: .destructive) { run { try await controller.end() } }
            case .ended:
                Button("Done") { controller.reset() }
            }
        }
        .disabled(controller.isBusy)
    }

    /// Runs an async control. The controller turns away overlapping calls; failures show through `lastError`.
    private func run(_ action: @escaping () async throws -> Void) {
        guard !controller.isBusy else { return }
        Task { try? await action() }
    }
}

import FarsangCore
import FarsangUI
import SwiftUI

/// A minimal screen to drive and watch the recording layer: start, pause, resume and end, with the live metrics.
/// The real start, controls and summary screens replace it in later tickets.
struct RecordingView: View {
    let controller: WorkoutController
    let hasRoute: Bool

    @State private var isBusy = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let snapshot = controller.snapshot(at: context.date)
            ScrollView {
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
                    status
                    controls
                        .disabled(isBusy)
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if let error = controller.lastError {
            Text(Self.message(for: error))
                .font(.footnote)
                .foregroundStyle(Palette.red.color)
        } else if controller.state == .ended {
            let hasSavedRoute = (controller.recordedWorkout?.routePointCount ?? 0) > 0
            Text(hasSavedRoute ? "Saved to Health with its route." : "Saved to Health.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if !hasRoute {
            Text("Location is off, so this run is saved without a route.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var controls: some View {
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

    /// Runs an async control once at a time; failures show through `lastError`.
    private func run(_ action: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            try? await action()
            isBusy = false
        }
    }

    private static func message(for error: WorkoutRecorderError) -> String {
        switch error {
        case .healthDataUnavailable: "Health isn't available on this watch."
        case .notAuthorized: "Farsang may not save workouts to Health."
        case .sessionFailed(let reason): "The workout stopped: \(reason)"
        case .saveFailed(let reason): "The run couldn't be saved: \(reason)"
        }
    }
}

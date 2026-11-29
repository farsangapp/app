import FarsangCore
import HealthKit
import SwiftUI
import WatchKit

@main
struct FarsangWatchApp: App {
    @WKApplicationDelegateAdaptor private var appDelegate: AppDelegate

    var body: some Scene {
        WindowGroup {
            RootView(controller: appDelegate.controller)
        }
    }
}

/// Owns the workout controller for the app's lifetime, so a recovered workout lands in the one the screens show.
@MainActor
final class AppDelegate: NSObject, WKApplicationDelegate {
    /// Pass this launch argument to record with `FakeWorkoutRecorder` instead of HealthKit, for example on a
    /// simulator without Health data.
    static let fakeRecorderArgument = "-FakeWorkoutRecorder"

    /// A placeholder until the maximum heart rate is a setting.
    private static let defaultMaxHeartRate = 190.0

    let controller = WorkoutController(
        recorder: AppDelegate.makeRecorder(),
        configuration: RunTracker.Configuration(heartRateZones: HeartRateZones(maxHeartRate: defaultMaxHeartRate))
    )

    /// Called when the app is relaunched while its workout session is still active.
    func handleActiveWorkoutRecovery() {
        // A failure is kept in the controller's `lastError`, which the idle screen shows.
        Task { try? await controller.recover() }
    }

    private static func makeRecorder() -> any WorkoutRecorder {
        if ProcessInfo.processInfo.arguments.contains(fakeRecorderArgument) || !HKHealthStore.isHealthDataAvailable() {
            return FakeWorkoutRecorder()
        }
        let journalURL = URL.applicationSupportDirectory.appending(path: "ActiveWorkoutRoute.jsonl")
        return HealthKitWorkoutRecorder(journal: RouteJournal(fileURL: journalURL))
    }
}

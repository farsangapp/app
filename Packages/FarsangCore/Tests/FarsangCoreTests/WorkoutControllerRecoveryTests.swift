import Foundation
import Testing

@testable import FarsangCore

@MainActor
struct WorkoutControllerRecoveryTests {
    let clock = ManualClock()
    let recorder: FakeWorkoutRecorder
    let controller: WorkoutController

    init() {
        recorder = FakeWorkoutRecorder(clock: clock)
        controller = WorkoutController(
            recorder: recorder,
            configuration: RunTracker.Configuration(heartRateZones: HeartRateZones(maxHeartRate: 200)),
            clock: clock)
    }

    private func fix(_ seconds: TimeInterval, meters: Double) -> LocationSample {
        LocationSample(timestamp: workoutDate(seconds), coordinate: northOf(meters: meters), horizontalAccuracy: 5)
    }

    @Test func recoveryRestoresARunningWorkout() async throws {
        clock.advance(by: 100)
        recorder.recoverable = RecoveredWorkout(
            startedAt: workoutDate(0), isPaused: false, movingTime: 80, distance: Distance(meters: 250))
        #expect(try await controller.recover())
        #expect(controller.state == .running)
        #expect(controller.isRecovered)
        #expect(controller.session.startedAt == workoutDate(0))
        #expect(controller.session.movingTime == 80)
        let snapshot = controller.snapshot(at: workoutDate(110))
        #expect(snapshot.elapsedTime == 90)
        #expect(snapshot.distance == Distance(meters: 250))
        #expect(recorder.calls == [.recover])
    }

    @Test func recoveryRestoresAPausedWorkoutThatCanResumeAndEnd() async throws {
        clock.advance(by: 100)
        recorder.recoverable = RecoveredWorkout(
            startedAt: workoutDate(0), isPaused: true, movingTime: 80, distance: Distance(meters: 250))
        #expect(try await controller.recover())
        #expect(controller.state == .paused)
        clock.advance(by: 20)
        try controller.resume()
        clock.advance(by: 10)
        try await controller.end()
        #expect(controller.session.movingTime == 90)
        #expect(recorder.calls == [.recover, .resume(workoutDate(120)), .end(workoutDate(130))])
    }

    @Test func recoveryWithNothingToRecoverStaysIdle() async throws {
        #expect(try await !controller.recover())
        #expect(controller.state == .idle)
        #expect(!controller.isRecovered)
    }

    @Test func recoveryIsSkippedDuringAWorkout() async throws {
        try await controller.start()
        recorder.recoverable = RecoveredWorkout(
            startedAt: workoutDate(0), isPaused: true, movingTime: 0, distance: .zero)
        #expect(try await !controller.recover())
        #expect(controller.state == .running)
        #expect(recorder.calls == [.start(workoutDate(0))])
    }

    @Test func failedRecoveryRethrowsAndRecordsTheError() async {
        recorder.recoverError = .sessionFailed("gone")
        await #expect(throws: WorkoutRecorderError.sessionFailed("gone")) {
            try await controller.recover()
        }
        #expect(controller.state == .idle)
        #expect(controller.lastError == .sessionFailed("gone"))
    }

    @Test func samplesAfterRecoveryFeedTheMetrics() async throws {
        clock.advance(by: 100)
        recorder.recoverable = RecoveredWorkout(
            startedAt: workoutDate(0), isPaused: false, movingTime: 100, distance: Distance(meters: 300))
        try await controller.recover()
        recorder.emit(.locations([fix(100, meters: 0), fix(110, meters: 30)]))
        #expect(abs(controller.snapshot(at: workoutDate(110)).distance.meters - 330) < 0.01)
    }

    @Test func aRecoveredWorkoutEndsWithItsRecoveredDistance() async throws {
        clock.advance(by: 100)
        recorder.recoverable = RecoveredWorkout(
            startedAt: workoutDate(0), isPaused: false, movingTime: 100, distance: Distance(meters: 300))
        try await controller.recover()
        let workout = try await controller.end()
        #expect(workout?.distance == Distance(meters: 300))
    }
}

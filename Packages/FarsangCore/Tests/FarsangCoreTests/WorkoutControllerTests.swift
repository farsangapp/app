import Foundation
import Testing

@testable import FarsangCore

@MainActor
struct WorkoutControllerTests {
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

    // MARK: Authorization

    @Test func authorizationComesFromTheRecorder() async {
        recorder.authorization = RecordingAuthorization(health: .granted, location: .denied)
        #expect(await controller.authorization().readiness == .readyWithoutRoute)
    }

    @Test func requestingAuthorizationAsksTheRecorder() async {
        recorder.authorizationAfterRequest = RecordingAuthorization(health: .granted, location: .granted)
        #expect(await controller.requestAuthorization().readiness == .ready)
        #expect(recorder.calls == [.requestAuthorization])
    }

    // MARK: Lifecycle

    @Test func newControllerIsIdle() {
        #expect(controller.state == .idle)
        #expect(controller.snapshot(at: workoutDate(0)).state == .notStarted)
        #expect(recorder.calls.isEmpty)
    }

    @Test func startRunsTheSessionTrackerAndRecorderAtOneDate() async throws {
        clock.advance(by: 5)
        try await controller.start()
        #expect(controller.state == .running)
        #expect(controller.session.startedAt == workoutDate(5))
        #expect(controller.snapshot(at: workoutDate(15)).elapsedTime == 10)
        #expect(recorder.calls == [.start(workoutDate(5))])
    }

    @Test func failedStartLeavesTheControllerIdleAndRethrows() async {
        recorder.startError = .sessionFailed("no session")
        await #expect(throws: WorkoutRecorderError.sessionFailed("no session")) {
            try await controller.start()
        }
        #expect(controller.state == .idle)
        #expect(controller.snapshot(at: workoutDate(10)).state == .notStarted)
        #expect(controller.lastError == .sessionFailed("no session"))
    }

    @Test func failedStartReportsNoNotice() async {
        var notices: [WorkoutSessionNotice] = []
        controller.onNotice = { notices.append($0) }
        recorder.startError = .notAuthorized
        try? await controller.start()
        #expect(notices.isEmpty)
    }

    @Test func aStartCanBeRetriedAfterAFailure() async throws {
        recorder.startError = .notAuthorized
        try? await controller.start()
        recorder.startError = nil
        try await controller.start()
        #expect(controller.state == .running)
        #expect(controller.lastError == nil)
    }

    @Test func pauseAndResumeReachTheRecorderWithTheSessionDates() async throws {
        try await controller.start()
        clock.advance(by: 30)
        try controller.pause()
        clock.advance(by: 10)
        try controller.resume()
        #expect(controller.state == .running)
        #expect(recorder.calls == [.start(workoutDate(0)), .pause(workoutDate(30)), .resume(workoutDate(40))])
        clock.advance(by: 20)
        #expect(controller.snapshot(at: workoutDate(60)).elapsedTime == 50)
    }

    @Test func invalidTransitionsThrowAndNeverReachTheRecorder() async throws {
        #expect(throws: WorkoutSessionError.invalidTransition(from: .idle, event: .pause)) {
            try controller.pause()
        }
        #expect(throws: WorkoutSessionError.invalidTransition(from: .idle, event: .resume)) {
            try controller.resume()
        }
        await #expect(throws: WorkoutSessionError.invalidTransition(from: .idle, event: .end)) {
            try await controller.end()
        }
        try await controller.start()
        await #expect(throws: WorkoutSessionError.invalidTransition(from: .running, event: .start)) {
            try await controller.start()
        }
        #expect(recorder.calls == [.start(workoutDate(0))])
    }

    @Test func markSegmentStaysInTheSessionAndTracker() async throws {
        try await controller.start()
        clock.advance(by: 60)
        try controller.markSegment()
        #expect(controller.session.segmentCount == 1)
        #expect(controller.snapshot(at: workoutDate(60)).completedSegments.count == 1)
        #expect(recorder.calls == [.start(workoutDate(0))])
    }

    @Test func endFinishesTheRecordingAndKeepsTheResult() async throws {
        try await controller.start()
        clock.advance(by: 100)
        let workout = try await controller.end()
        #expect(controller.state == .ended)
        #expect(recorder.calls == [.start(workoutDate(0)), .end(workoutDate(100))])
        #expect(workout?.startDate == workoutDate(0))
        #expect(workout?.endDate == workoutDate(100))
        #expect(workout?.duration == 100)
        #expect(controller.recordedWorkout == workout)
        #expect(controller.snapshot(at: workoutDate(200)).elapsedTime == 100)
    }

    @Test func failedEndKeepsTheSessionEndedAndRecordsTheError() async throws {
        try await controller.start()
        recorder.endError = .saveFailed("disk full")
        await #expect(throws: WorkoutRecorderError.saveFailed("disk full")) {
            try await controller.end()
        }
        #expect(controller.state == .ended)
        #expect(controller.recordedWorkout == nil)
        #expect(controller.lastError == .saveFailed("disk full"))
    }

    @Test func noticesAreReportedForEveryAcceptedEvent() async throws {
        var notices: [WorkoutSessionNotice] = []
        controller.onNotice = { notices.append($0) }
        try await controller.start()
        clock.advance(by: 10)
        try controller.markSegment()
        try controller.pause()
        try controller.resume()
        try await controller.end()
        #expect(
            notices == [
                .started(timestamp: workoutDate(0)), .segmentMarked(number: 1, timestamp: workoutDate(10)),
                .paused(timestamp: workoutDate(10)), .resumed(timestamp: workoutDate(10)),
                .ended(timestamp: workoutDate(10))
            ])
    }

    @Test func resetAfterTheEndStartsAFreshWorkout() async throws {
        try await controller.start()
        clock.advance(by: 10)
        try await controller.end()
        controller.reset()
        #expect(controller.state == .idle)
        #expect(controller.recordedWorkout == nil)
        #expect(controller.snapshot(at: workoutDate(20)).state == .notStarted)
        try await controller.start()
        #expect(controller.state == .running)
    }

    @Test func resetIsIgnoredDuringAWorkout() async throws {
        try await controller.start()
        controller.reset()
        #expect(controller.state == .running)
    }

    // MARK: Samples

    @Test func locationAndHeartRateSamplesFeedTheMetrics() async throws {
        try await controller.start()
        recorder.emit(.locations([fix(0, meters: 0), fix(10, meters: 30)]))
        recorder.emit(.heartRate(HeartRateSample(timestamp: workoutDate(10), beatsPerMinute: 150)))
        clock.advance(by: 10)
        let snapshot = controller.snapshot(at: workoutDate(10))
        #expect(abs(snapshot.distance.meters - 30) < 0.01)
        #expect(snapshot.currentHeartRate == 150)
        #expect(snapshot.currentZone == .three)
    }

    @Test func fixesWhilePausedAddNoDistance() async throws {
        try await controller.start()
        recorder.emit(.locations([fix(0, meters: 0), fix(10, meters: 30)]))
        clock.advance(by: 10)
        try controller.pause()
        recorder.emit(.locations([fix(20, meters: 60)]))
        #expect(abs(controller.snapshot(at: workoutDate(20)).distance.meters - 30) < 0.01)
    }

    @Test func liveTotalsAreKept() async throws {
        try await controller.start()
        let totals = LiveWorkoutTotals(distance: Distance(meters: 420), activeEnergyKilocalories: 31)
        recorder.emit(.totals(totals))
        #expect(controller.totals == totals)
    }

    @Test func aRecorderFailureIsKept() async throws {
        try await controller.start()
        recorder.emit(.failed(.sessionFailed("watch locked")))
        #expect(controller.lastError == .sessionFailed("watch locked"))
    }

    // MARK: Recovery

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
}

import Foundation
import Testing

@testable import FarsangCore

/// Starting, ending and recovering wait on the recorder. While one of them is in flight the controller takes no other
/// lifecycle call, so a new workout can never reach the recorder before the last one is saved.
@MainActor
struct WorkoutControllerOperationTests {
    let clock = ManualClock()
    let recorder: FakeWorkoutRecorder
    let controller: WorkoutController

    init() {
        recorder = FakeWorkoutRecorder(clock: clock)
        recorder.holdsCalls = true
        controller = WorkoutController(
            recorder: recorder,
            configuration: RunTracker.Configuration(heartRateZones: HeartRateZones(maxHeartRate: 200)),
            clock: clock)
    }

    /// Starts a workout with the recorder letting the start through at once.
    private func startWorkout() async throws {
        recorder.holdsCalls = false
        try await controller.start()
        recorder.holdsCalls = true
    }

    // MARK: Start

    @Test func aPendingStartIsReported() async throws {
        let start = Task { try await controller.start() }
        await recorder.waitForHeldCall()
        #expect(controller.pendingOperation == .starting)
        #expect(controller.isBusy)
        recorder.releaseHeldCalls()
        try await start.value
        #expect(controller.pendingOperation == nil)
        #expect(!controller.isBusy)
    }

    @Test func endPauseAndResumeAreRejectedWhileTheStartIsPending() async throws {
        let start = Task { try await controller.start() }
        await recorder.waitForHeldCall()
        await #expect(throws: WorkoutControllerError.operationInProgress) {
            try await controller.end()
        }
        #expect(throws: WorkoutControllerError.operationInProgress) { try controller.pause() }
        #expect(throws: WorkoutControllerError.operationInProgress) { try controller.markSegment() }
        recorder.releaseHeldCalls()
        try await start.value
        #expect(controller.state == .running)
        #expect(recorder.calls == [.start(workoutDate(0))])
    }

    @Test func aFailedStartFreesTheController() async throws {
        recorder.startError = .notAuthorized
        let start = Task { try await controller.start() }
        await recorder.waitForHeldCall()
        recorder.releaseHeldCalls()
        await #expect(throws: WorkoutRecorderError.notAuthorized) { try await start.value }
        #expect(!controller.isBusy)
        recorder.startError = nil
        try await startWorkout()
        #expect(controller.state == .running)
    }

    // MARK: End

    @Test func resetAndStartAreRejectedWhileTheEndIsSaving() async throws {
        try await startWorkout()
        clock.advance(by: 60)
        let end = Task { try await controller.end() }
        await recorder.waitForHeldCall()
        #expect(controller.state == .ended)
        #expect(controller.pendingOperation == .ending)
        controller.reset()
        #expect(controller.state == .ended)
        await #expect(throws: WorkoutControllerError.operationInProgress) {
            try await controller.start()
        }
        recorder.releaseHeldCalls()
        let workout = try await end.value
        #expect(workout?.endDate == workoutDate(60))
        #expect(controller.recordedWorkout == workout)
        #expect(recorder.calls == [.start(workoutDate(0)), .end(workoutDate(60))])
        controller.reset()
        #expect(controller.state == .idle)
    }

    @Test func aFailedEndFreesTheControllerAndKeepsTheError() async throws {
        try await startWorkout()
        recorder.endError = .saveFailed("disk full")
        let end = Task { try await controller.end() }
        await recorder.waitForHeldCall()
        recorder.releaseHeldCalls()
        await #expect(throws: WorkoutRecorderError.saveFailed("disk full")) { try await end.value }
        #expect(!controller.isBusy)
        #expect(controller.lastError == .saveFailed("disk full"))
        controller.reset()
        #expect(controller.state == .idle)
    }

    @Test func aSessionThatEndsOnItsOwnHoldsOffResetUntilSaved() async throws {
        try await startWorkout()
        clock.advance(by: 30)
        recorder.emit(.sessionEnded)
        await recorder.waitForHeldCall()
        #expect(controller.pendingOperation == .ending)
        controller.reset()
        #expect(controller.state == .ended)
        await #expect(throws: WorkoutControllerError.operationInProgress) {
            try await controller.start()
        }
        recorder.releaseHeldCalls()
        await controller.endAfterSessionEnded?.value
        #expect(controller.recordedWorkout?.endDate == workoutDate(30))
        #expect(recorder.calls == [.start(workoutDate(0)), .end(workoutDate(30))])
    }

    @Test func aSessionThatEndsDuringTheStartEndsOnceTheStartFinishes() async throws {
        let start = Task { try await controller.start() }
        await recorder.waitForHeldCall()
        clock.advance(by: 5)
        recorder.emit(.sessionEnded)
        recorder.holdsCalls = false
        recorder.releaseHeldCalls()
        try await start.value
        await controller.endAfterSessionEnded?.value
        #expect(controller.state == .ended)
        #expect(recorder.calls == [.start(workoutDate(0)), .end(workoutDate(5))])
    }

    @Test func aSessionThatEndsDuringAFailedStartNeverEndsTheNextWorkout() async throws {
        recorder.startError = .sessionFailed("no session")
        let start = Task { try await controller.start() }
        await recorder.waitForHeldCall()
        recorder.emit(.sessionEnded)
        let deferredEnd = controller.endAfterSessionEnded
        #expect(deferredEnd != nil)
        recorder.releaseHeldCalls()
        _ = try? await start.value
        #expect(controller.endAfterSessionEnded == nil)
        recorder.startError = nil
        try await startWorkout()
        await deferredEnd?.value
        #expect(controller.state == .running)
        #expect(recorder.calls == [.start(workoutDate(0)), .start(workoutDate(0))])
    }

    // MARK: Recovery

    @Test func startIsRejectedWhileRecoveryIsPending() async throws {
        let recovery = Task { try await controller.recover() }
        await recorder.waitForHeldCall()
        #expect(controller.pendingOperation == .recovering)
        await #expect(throws: WorkoutControllerError.operationInProgress) {
            try await controller.start()
        }
        recorder.releaseHeldCalls()
        #expect(try await !recovery.value)
        #expect(!controller.isBusy)
        #expect(recorder.calls == [.recover])
    }

    @Test func aFailedRecoveryFreesTheControllerAndKeepsTheError() async throws {
        recorder.recoverError = .saveFailed("disk full")
        let recovery = Task { try await controller.recover() }
        await recorder.waitForHeldCall()
        recorder.releaseHeldCalls()
        await #expect(throws: WorkoutRecorderError.saveFailed("disk full")) { try await recovery.value }
        #expect(!controller.isBusy)
        #expect(controller.state == .idle)
        #expect(controller.lastError == .saveFailed("disk full"))
    }

    @Test func recoveryIsSkippedWhileAStartIsPending() async throws {
        let start = Task { try await controller.start() }
        await recorder.waitForHeldCall()
        #expect(try await !controller.recover())
        recorder.releaseHeldCalls()
        try await start.value
        #expect(recorder.calls == [.start(workoutDate(0))])
    }
}

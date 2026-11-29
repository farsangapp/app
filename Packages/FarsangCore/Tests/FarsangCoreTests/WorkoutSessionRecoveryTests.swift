import Foundation
import Testing

@testable import FarsangCore

struct WorkoutSessionRecoveryTests {
    /// A workout that started 100 s before the relaunch and has been running for 70 s of it.
    private func recovered(isPaused: Bool, movingTime: TimeInterval = 70) -> (WorkoutSession, ManualClock) {
        let clock = ManualClock()
        clock.advance(by: 100)
        let session = WorkoutSession(
            recoveringFrom: workoutDate(0), movingTime: movingTime, isPaused: isPaused, clock: clock)
        return (session, clock)
    }

    @Test func recoveredRunningSessionKeepsItsStartAndTimes() {
        let (session, _) = recovered(isPaused: false)
        #expect(session.state == .running)
        #expect(session.startedAt == workoutDate(0))
        #expect(session.elapsedTime == 100)
        #expect(session.movingTime == 70)
        #expect(session.movingTime(at: workoutDate(100)) == 70)
        #expect(session.segments.isEmpty)
    }

    @Test func recoveredRunningSessionKeepsCounting() throws {
        var (session, clock) = recovered(isPaused: false)
        clock.advance(by: 10)
        #expect(session.elapsedTime == 110)
        #expect(session.movingTime == 80)
        try session.handle(.pause)
        clock.advance(by: 5)
        #expect(session.movingTime == 80)
        try session.handle(.resume)
        clock.advance(by: 5)
        try session.handle(.end)
        #expect(session.state == .ended)
        #expect(session.movingTime == 85)
        #expect(session.elapsedTime == 120)
    }

    @Test func recoveredPausedSessionStaysPausedUntilResumed() throws {
        var (session, clock) = recovered(isPaused: true)
        #expect(session.state == .paused)
        #expect(session.canHandle(.resume))
        #expect(!session.canHandle(.pause))
        clock.advance(by: 20)
        #expect(session.movingTime == 70)
        #expect(session.elapsedTime == 120)
        try session.handle(.resume)
        clock.advance(by: 10)
        #expect(session.movingTime == 80)
    }

    @Test func recoveredPausedSessionHasOneOpenPauseCoveringTheTimeNotMoving() throws {
        var (session, clock) = recovered(isPaused: true)
        #expect(session.pauses == [PauseInterval(start: workoutDate(70))])
        clock.advance(by: 20)
        try session.handle(.resume)
        #expect(session.pauses == [PauseInterval(start: workoutDate(70), duration: 50)])
    }

    @Test func recoveredRunningSessionFoldsEarlierPausesIntoOneClosedPause() {
        let (session, _) = recovered(isPaused: false)
        #expect(session.pauses == [PauseInterval(start: workoutDate(70), duration: 30)])
    }

    @Test func recoveredSessionWithoutPausedTimeHasNoPauses() {
        let (session, _) = recovered(isPaused: false, movingTime: 100)
        #expect(session.pauses.isEmpty)
        #expect(session.movingTime == 100)
    }

    @Test func movingTimeLongerThanTheWallTimeIsCappedAtIt() {
        let (session, _) = recovered(isPaused: false, movingTime: 500)
        #expect(session.movingTime == 100)
        #expect(session.pauses.isEmpty)
    }

    @Test func negativeMovingTimeCountsAsZero() {
        let (session, _) = recovered(isPaused: true, movingTime: -5)
        #expect(session.movingTime == 0)
        #expect(session.pauses == [PauseInterval(start: workoutDate(0))])
    }

    @Test func startDateInTheFutureCountsAsNow() {
        let clock = ManualClock()
        let session = WorkoutSession(
            recoveringFrom: workoutDate(50), movingTime: 0, isPaused: false, clock: clock)
        #expect(session.elapsedTime == 0)
        #expect(session.movingTime == 0)
        clock.advance(by: 10)
        #expect(session.elapsedTime == 10)
        #expect(session.movingTime == 10)
    }
}

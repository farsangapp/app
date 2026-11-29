import Foundation
import Testing

@testable import FarsangCore

struct RunTrackerRestoreTests {
    @Test func restoredRunningTrackerContinuesFromTheRecoveredTotals() {
        var tracker = makeTracker()
        tracker.restore(distance: Distance(meters: 2_000), movingTime: 600, isPaused: false, at: at(0))
        #expect(tracker.state == .running)
        let snapshot = tracker.snapshot(at: at(30))
        #expect(snapshot.elapsedTime == 630)
        #expect(snapshot.distance == Distance(meters: 2_000))
        #expect(snapshot.averagePace == Pace(duration: 630, distance: Distance(meters: 2_000)))
    }

    @Test func fixesAfterARestoreAddToTheRecoveredDistance() {
        var tracker = makeTracker()
        tracker.restore(distance: Distance(meters: 2_000), movingTime: 600, isPaused: false, at: at(0))
        feed(recordedFixes(from: 0, to: 10, startMeters: 0, speed: 3), into: &tracker)
        let snapshot = tracker.snapshot(at: at(10))
        #expect(abs(snapshot.distance.meters - 2_030) < 0.01)
    }

    @Test func rollingPaceWaitsForAFullWindowAfterTheRestore() {
        var tracker = makeTracker()
        tracker.restore(distance: Distance(meters: 2_000), movingTime: 600, isPaused: false, at: at(0))
        feed(recordedFixes(from: 0, to: 100, startMeters: 0, speed: 3), into: &tracker)
        #expect(tracker.snapshot(at: at(100)).rollingPace == nil)
        feed(recordedFixes(from: 101, to: 400, startMeters: 303, speed: 3), into: &tracker)
        #expect(tracker.snapshot(at: at(400)).rollingPace != nil)
    }

    @Test func restoredPausedTrackerHoldsTimeAndIgnoresFixesUntilResumed() {
        var tracker = makeTracker()
        tracker.restore(distance: Distance(meters: 1_000), movingTime: 300, isPaused: true, at: at(0))
        #expect(tracker.state == .paused)
        feed(recordedFixes(from: 0, to: 10, startMeters: 0, speed: 3), into: &tracker)
        let paused = tracker.snapshot(at: at(60))
        #expect(paused.elapsedTime == 300)
        #expect(paused.distance == Distance(meters: 1_000))
        tracker.resume(at: at(60))
        #expect(tracker.snapshot(at: at(70)).elapsedTime == 310)
    }

    @Test func restoreIsIgnoredOnceTheRunHasStarted() {
        var tracker = makeTracker()
        tracker.start(at: at(0))
        tracker.restore(distance: Distance(meters: 5_000), movingTime: 900, isPaused: false, at: at(1))
        let snapshot = tracker.snapshot(at: at(10))
        #expect(snapshot.distance == .zero)
        #expect(snapshot.elapsedTime == 10)
    }

    @Test func negativeOrInvalidTotalsCountAsZero() {
        var tracker = makeTracker()
        tracker.restore(distance: Distance(meters: -10), movingTime: .nan, isPaused: true, at: at(0))
        let snapshot = tracker.snapshot(at: at(0))
        #expect(snapshot.distance == .zero)
        #expect(snapshot.elapsedTime == 0)
    }

    @Test func endingARestoredRunClosesOneSegmentWithTheRecoveredTotals() {
        var tracker = makeTracker()
        tracker.restore(distance: Distance(meters: 2_000), movingTime: 600, isPaused: false, at: at(0))
        tracker.end(at: at(60))
        let snapshot = tracker.snapshot(at: at(60))
        #expect(snapshot.completedSegments.count == 1)
        #expect(snapshot.completedSegments.first?.duration == 660)
        #expect(snapshot.completedSegments.first?.distance == Distance(meters: 2_000))
    }
}

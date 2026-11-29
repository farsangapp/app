import Foundation
import Observation

/// Runs one workout on the watch: the session state machine decides, the recorder records to Health, and the samples
/// it delivers feed the metrics calculator.
///
/// Every lifecycle call goes through `WorkoutSession` first, so an invalid transition throws
/// `WorkoutSessionError.invalidTransition` without reaching the recorder. The date the session accepted the event at
/// is the one given to the tracker and the recorder, so the screens and the saved workout agree.
@MainActor
@Observable
public final class WorkoutController {
    public private(set) var session: WorkoutSession
    public private(set) var tracker: RunTracker
    /// The recorder's own running totals, such as HealthKit's distance and active energy.
    public private(set) var totals = LiveWorkoutTotals()
    /// The workout saved by the last `end`, until `reset`.
    public private(set) var recordedWorkout: RecordedWorkout?
    /// The last recorder failure, cleared by the next successful start.
    public private(set) var lastError: WorkoutRecorderError?
    /// Whether the current workout was picked up after a relaunch.
    public private(set) var isRecovered = false

    /// Called with every notice the session reports, for the alert engine.
    @ObservationIgnored public var onNotice: ((WorkoutSessionNotice) -> Void)?

    /// The end started because the recorder's session ended on its own, kept so tests can wait for it.
    @ObservationIgnored private(set) var endAfterSessionEnded: Task<Void, Never>?

    @ObservationIgnored private let recorder: any WorkoutRecorder
    @ObservationIgnored private let configuration: RunTracker.Configuration
    @ObservationIgnored private let clock: any WorkoutClock

    public init(
        recorder: any WorkoutRecorder, configuration: RunTracker.Configuration,
        clock: any WorkoutClock = SystemWorkoutClock()
    ) {
        self.recorder = recorder
        self.configuration = configuration
        self.clock = clock
        session = WorkoutSession(clock: clock)
        tracker = RunTracker(configuration: configuration)
        recorder.eventHandler = { [weak self] event in self?.receive(event) }
    }

    public var state: WorkoutSessionState { session.state }

    public func snapshot(at date: Date) -> RunSnapshot {
        tracker.snapshot(at: date)
    }

    // MARK: Authorization

    public func authorization() async -> RecordingAuthorization {
        await recorder.currentAuthorization()
    }

    public func requestAuthorization() async -> RecordingAuthorization {
        await recorder.requestAuthorization()
    }

    // MARK: Lifecycle

    /// Starts the workout. The session runs at once, so the screen responds, but the started notice waits until the
    /// recorder has started. If it cannot, the controller goes back to idle, keeps the error and rethrows it.
    public func start() async throws {
        let notice = try session.handle(.start)
        tracker.start(at: notice.timestamp)
        do {
            try await recorder.start(at: notice.timestamp)
            lastError = nil
            onNotice?(notice)
        } catch {
            startOver()
            lastError = error
            throw error
        }
    }

    public func pause() throws {
        let timestamp = try apply(.pause)
        tracker.pause(at: timestamp)
        recorder.pause(at: timestamp)
    }

    public func resume() throws {
        let timestamp = try apply(.resume)
        tracker.resume(at: timestamp)
        recorder.resume(at: timestamp)
    }

    /// Marks a segment. Segments live in the session and the tracker only; the recorder is not told.
    public func markSegment() throws {
        let timestamp = try apply(.markSegment)
        tracker.markSegment(at: timestamp)
    }

    /// Ends the workout and saves it. The session stays ended even if saving fails; the error is kept and rethrown.
    @discardableResult
    public func end() async throws -> RecordedWorkout? {
        let timestamp = try apply(.end)
        tracker.end(at: timestamp)
        do {
            let workout = try await recorder.end(at: timestamp)
            recordedWorkout = workout
            lastError = nil
            return workout
        } catch {
            lastError = error
            throw error
        }
    }

    /// Clears an ended workout so a new one can start. Ignored before the end.
    public func reset() {
        guard session.state == .ended else { return }
        startOver()
        lastError = nil
    }

    /// Picks up a workout that was in progress when the app quit. Returns whether one was recovered. Only an idle
    /// controller recovers, so a workout already on screen is never replaced.
    @discardableResult
    public func recover() async throws -> Bool {
        guard session.state == .idle else { return false }
        let recovered: RecoveredWorkout?
        do {
            recovered = try await recorder.recoverActiveWorkout()
        } catch {
            lastError = error
            throw error
        }
        // A start may have begun while the recorder was looking.
        guard let recovered, session.state == .idle else { return false }
        session = WorkoutSession(
            recoveringFrom: recovered.startedAt, movingTime: recovered.movingTime, isPaused: recovered.isPaused,
            clock: clock)
        tracker = RunTracker(configuration: configuration)
        tracker.restore(
            distance: recovered.distance, movingTime: session.movingTime, isPaused: recovered.isPaused,
            at: clock.now())
        totals = LiveWorkoutTotals(distance: recovered.distance)
        isRecovered = true
        return true
    }

    // MARK: Internals

    private func apply(_ event: WorkoutSessionEvent) throws(WorkoutSessionError) -> Date {
        let notice = try session.handle(event)
        onNotice?(notice)
        return notice.timestamp
    }

    private func startOver() {
        session = WorkoutSession(clock: clock)
        tracker = RunTracker(configuration: configuration)
        totals = LiveWorkoutTotals()
        recordedWorkout = nil
        isRecovered = false
    }

    private func receive(_ event: WorkoutRecorderEvent) {
        switch event {
        case .locations(let fixes):
            for fix in fixes { tracker.add(fix) }
        case .heartRate(let sample):
            tracker.add(sample)
        case .totals(let latest):
            totals = latest
        case .failed(let error):
            lastError = error
        case .sessionEnded:
            guard session.canHandle(.end) else { return }
            // Failures are kept in `lastError` by `end`.
            endAfterSessionEnded = Task { _ = try? await self.end() }
        }
    }
}

extension WorkoutSessionNotice {
    /// The wall date the session accepted the event at.
    public var timestamp: Date {
        switch self {
        case .started(let date), .paused(let date), .resumed(let date), .ended(let date):
            date
        case .segmentMarked(_, let date):
            date
        }
    }
}

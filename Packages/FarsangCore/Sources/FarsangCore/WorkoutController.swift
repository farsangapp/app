import Foundation
import Observation

/// A lifecycle call that waits on the recorder.
public enum WorkoutOperation: Sendable, Hashable {
    case starting
    case ending
    case recovering
}

public enum WorkoutControllerError: Error, Sendable, Hashable {
    /// A start, end or recovery is still waiting on the recorder, so no other lifecycle call is taken until it
    /// finishes.
    case operationInProgress
}

/// Runs one workout on the watch: the session state machine decides, the recorder records to Health, and the samples
/// it delivers feed the metrics calculator.
///
/// Every lifecycle call goes through `WorkoutSession` first, so an invalid transition throws
/// `WorkoutSessionError.invalidTransition` without reaching the recorder. The date the session accepted the event at
/// is the one given to the tracker and the recorder, so the screens and the saved workout agree.
///
/// Starting, ending and recovering wait on the recorder. While one of them is in flight, `pendingOperation` says
/// which, and every other lifecycle call is turned away with `WorkoutControllerError.operationInProgress` (`reset`
/// and `recover` are ignored instead). So End cannot overlap a Start, and a new workout cannot reach the recorder
/// before the previous one is saved.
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
    /// The start, end or recovery waiting on the recorder, if any. Screens disable their controls while it is set.
    public private(set) var pendingOperation: WorkoutOperation?

    /// Called with every notice the session reports, for the alert engine.
    @ObservationIgnored public var onNotice: ((WorkoutSessionNotice) -> Void)?

    /// The end started because the recorder's session ended on its own, kept so tests can wait for it.
    @ObservationIgnored private(set) var endAfterSessionEnded: Task<Void, Never>?

    /// Calls waiting for `pendingOperation` to clear.
    @ObservationIgnored private var operationWaiters: [CheckedContinuation<Void, Never>] = []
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

    /// Whether a start, end or recovery is waiting on the recorder.
    public var isBusy: Bool { pendingOperation != nil }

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
        try ensureNoOperation()
        let notice = try session.handle(.start)
        begin(.starting)
        defer { finishOperation() }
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
        try ensureNoOperation()
        let timestamp = try apply(.pause)
        tracker.pause(at: timestamp)
        recorder.pause(at: timestamp)
    }

    public func resume() throws {
        try ensureNoOperation()
        let timestamp = try apply(.resume)
        tracker.resume(at: timestamp)
        recorder.resume(at: timestamp)
    }

    /// Marks a segment. Segments live in the session and the tracker only; the recorder is not told.
    public func markSegment() throws {
        try ensureNoOperation()
        let timestamp = try apply(.markSegment)
        tracker.markSegment(at: timestamp)
    }

    /// Ends the workout and saves it. The session stays ended even if saving fails; the error is kept and rethrown.
    /// The controller stays busy until the save is done; until then `reset` is ignored and `start` is turned away.
    @discardableResult
    public func end() async throws -> RecordedWorkout? {
        try ensureNoOperation()
        let timestamp = try apply(.end)
        begin(.ending)
        defer { finishOperation() }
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

    /// Clears an ended workout so a new one can start. Ignored before the end and while it is still being saved.
    public func reset() {
        guard session.state == .ended, pendingOperation == nil else { return }
        startOver()
        lastError = nil
    }

    /// Picks up a workout that was in progress when the app quit. Returns whether one was recovered. Only an idle
    /// controller with nothing pending recovers, so a workout already on screen is never replaced, and no start
    /// reaches the recorder while it is still looking or saving a workout the user had already ended. A failure,
    /// such as that save failing, is kept in `lastError` and rethrown.
    @discardableResult
    public func recover() async throws -> Bool {
        guard session.state == .idle, pendingOperation == nil else { return false }
        begin(.recovering)
        defer { finishOperation() }
        let recovered: RecoveredWorkout?
        do {
            recovered = try await recorder.recoverActiveWorkout()
        } catch {
            lastError = error
            throw error
        }
        guard let recovered else { return false }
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

    private func ensureNoOperation() throws(WorkoutControllerError) {
        guard pendingOperation == nil else { throw .operationInProgress }
    }

    private func begin(_ operation: WorkoutOperation) {
        pendingOperation = operation
    }

    private func finishOperation() {
        pendingOperation = nil
        let waiters = operationWaiters
        operationWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func waitForPendingOperation() async {
        while pendingOperation != nil {
            await withCheckedContinuation { operationWaiters.append($0) }
        }
    }

    private func startOver() {
        // A deferred end belongs to the workout being cleared, never to the next one.
        endAfterSessionEnded?.cancel()
        endAfterSessionEnded = nil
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
            guard session.canHandle(.end), endAfterSessionEnded == nil else { return }
            // A start still waiting on the recorder finishes first; if it fails, `startOver` cancels this end.
            // Failures of the end itself are kept in `lastError` by `end`.
            endAfterSessionEnded = Task {
                await self.waitForPendingOperation()
                guard !Task.isCancelled, self.session.canHandle(.end) else { return }
                _ = try? await self.end()
            }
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

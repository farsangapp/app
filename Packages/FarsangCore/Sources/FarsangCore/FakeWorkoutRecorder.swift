import Foundation

/// A `WorkoutRecorder` without HealthKit, for the simulator and tests.
///
/// It records every call, returns the permissions and errors it is configured with, and delivers only the samples
/// passed to `emit`. Ending returns a workout built from the start and end dates, the pauses in between and the
/// fixes emitted while running.
///
/// Set `holdsCalls` to keep `start`, `end` and `recoverActiveWorkout` waiting until `releaseHeldCalls`, so a test can
/// act while one of them is still in flight.
@MainActor
public final class FakeWorkoutRecorder: WorkoutRecorder {
    public enum Call: Sendable, Hashable {
        case requestAuthorization
        case start(Date)
        case pause(Date)
        case resume(Date)
        case end(Date)
        case recover
    }

    public var eventHandler: ((WorkoutRecorderEvent) -> Void)?

    public private(set) var calls: [Call] = []
    /// What `currentAuthorization` returns. A request moves it to `authorizationAfterRequest`.
    public var authorization: RecordingAuthorization
    public var authorizationAfterRequest: RecordingAuthorization
    public var startError: WorkoutRecorderError?
    public var endError: WorkoutRecorderError?
    public var recoverError: WorkoutRecorderError?
    /// What `recoverActiveWorkout` returns.
    public var recoverable: RecoveredWorkout?
    /// Whether `start`, `end` and `recoverActiveWorkout` wait for `releaseHeldCalls` before finishing.
    public var holdsCalls = false
    /// How many calls are waiting for `releaseHeldCalls`.
    public var heldCallCount: Int { heldCalls.count }

    private let clock: any WorkoutClock
    private var startDate: Date?
    /// Moving time of the running intervals already closed by a pause.
    private var movingTime: TimeInterval = 0
    /// Start of the running interval in progress, nil while paused or not recording.
    private var runningSince: Date?
    private var routePointCount = 0
    private var latestTotals = LiveWorkoutTotals()
    private var heldCalls: [CheckedContinuation<Void, Never>] = []

    public init(
        authorization: RecordingAuthorization = RecordingAuthorization(health: .granted, location: .granted),
        authorizationAfterRequest: RecordingAuthorization? = nil,
        clock: any WorkoutClock = SystemWorkoutClock()
    ) {
        self.clock = clock
        self.authorization = authorization
        self.authorizationAfterRequest = authorizationAfterRequest ?? authorization
    }

    /// Delivers an event as the real recorder would. Fixes count toward the route only while running.
    public func emit(_ event: WorkoutRecorderEvent) {
        switch event {
        case .locations(let fixes) where runningSince != nil:
            routePointCount += fixes.count
        case .totals(let totals):
            latestTotals = totals
        default:
            break
        }
        eventHandler?(event)
    }

    /// Lets every held call finish.
    public func releaseHeldCalls() {
        let held = heldCalls
        heldCalls = []
        for call in held { call.resume() }
    }

    /// Waits until at least one call is held.
    public func waitForHeldCall() async {
        while heldCalls.isEmpty { await Task.yield() }
    }

    private func holdIfAsked() async {
        guard holdsCalls else { return }
        await withCheckedContinuation { heldCalls.append($0) }
    }

    public func currentAuthorization() async -> RecordingAuthorization {
        authorization
    }

    public func requestAuthorization() async -> RecordingAuthorization {
        calls.append(.requestAuthorization)
        authorization = authorizationAfterRequest
        return authorization
    }

    public func start(at date: Date) async throws(WorkoutRecorderError) {
        calls.append(.start(date))
        await holdIfAsked()
        if let startError { throw startError }
        startDate = date
        runningSince = date
        movingTime = 0
        routePointCount = 0
        latestTotals = LiveWorkoutTotals()
    }

    public func pause(at date: Date) {
        calls.append(.pause(date))
        guard let runningSince else { return }
        movingTime += max(0, date.timeIntervalSince(runningSince))
        self.runningSince = nil
    }

    public func resume(at date: Date) {
        calls.append(.resume(date))
        guard startDate != nil, runningSince == nil else { return }
        runningSince = date
    }

    public func end(at date: Date) async throws(WorkoutRecorderError) -> RecordedWorkout? {
        calls.append(.end(date))
        await holdIfAsked()
        if let endError { throw endError }
        guard let startDate else { return nil }
        if let runningSince { movingTime += max(0, date.timeIntervalSince(runningSince)) }
        self.startDate = nil
        runningSince = nil
        return RecordedWorkout(
            startDate: startDate,
            endDate: date,
            duration: movingTime,
            distance: latestTotals.distance,
            activeEnergyKilocalories: latestTotals.activeEnergyKilocalories,
            routePointCount: routePointCount
        )
    }

    public func recoverActiveWorkout() async throws(WorkoutRecorderError) -> RecoveredWorkout? {
        calls.append(.recover)
        await holdIfAsked()
        if let recoverError { throw recoverError }
        guard let recoverable else { return nil }
        startDate = recoverable.startedAt
        movingTime = max(0, recoverable.movingTime)
        runningSince = recoverable.isPaused ? nil : clock.now()
        routePointCount = 0
        latestTotals = LiveWorkoutTotals(distance: recoverable.distance)
        return recoverable
    }
}

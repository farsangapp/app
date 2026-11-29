import Foundation

/// Whether one permission the recording needs has been granted.
public enum PermissionStatus: Sendable, Hashable {
    case notDetermined
    case granted
    case denied
}

/// What the watch can record with the permissions it has.
public enum RecordingReadiness: Sendable, Hashable {
    /// A permission has not been asked yet: show the explanation, then ask.
    case needsRequest
    /// Health and location are allowed: the run is saved with its route.
    case ready
    /// Health is allowed but location is not: the run is saved without a route.
    case readyWithoutRoute
    /// Health may not save workouts, so nothing can be recorded until the user allows it in Settings.
    case healthDenied

    public var canRecord: Bool { self == .ready || self == .readyWithoutRoute }
}

/// The Health (save workouts) and location permissions the recording needs.
public struct RecordingAuthorization: Sendable, Hashable {
    public var health: PermissionStatus
    public var location: PermissionStatus

    public init(health: PermissionStatus, location: PermissionStatus) {
        self.health = health
        self.location = location
    }

    /// A denied Health permission blocks recording even if location was never asked, since asking would not help.
    public var readiness: RecordingReadiness {
        switch (health, location) {
        case (.denied, _): .healthDenied
        case (.notDetermined, _), (_, .notDetermined): .needsRequest
        case (.granted, .granted): .ready
        case (.granted, .denied): .readyWithoutRoute
        }
    }
}

public enum WorkoutRecorderError: Error, Sendable, Hashable {
    /// Health data is not available on this device.
    case healthDataUnavailable
    /// Health may not save workouts.
    case notAuthorized
    /// The workout session or its builder failed, with the system's description.
    case sessionFailed(String)
    /// The workout or its route could not be saved, with the system's description.
    case saveFailed(String)
}

/// Running totals the recorder's own data collection reports, such as HealthKit's live builder.
public struct LiveWorkoutTotals: Sendable, Hashable {
    public var distance: Distance?
    public var activeEnergyKilocalories: Double?

    public init(distance: Distance? = nil, activeEnergyKilocalories: Double? = nil) {
        self.distance = distance
        self.activeEnergyKilocalories = activeEnergyKilocalories
    }
}

/// What the recorder delivers while a workout is recorded.
public enum WorkoutRecorderEvent: Sendable, Hashable {
    /// New GPS fixes, oldest first.
    case locations([LocationSample])
    case heartRate(HeartRateSample)
    case totals(LiveWorkoutTotals)
    /// Something went wrong while recording; the session may carry on.
    case failed(WorkoutRecorderError)
    /// The session ended without `end` being called, for example by the system. Nothing more is recorded, so the
    /// controller ends the workout and saves what was recorded.
    case sessionEnded
}

/// A workout that was still in progress when the app quit, as the recorder found it after the relaunch.
public struct RecoveredWorkout: Sendable, Hashable {
    public let startedAt: Date
    public let isPaused: Bool
    /// Time spent moving so far, paused time excluded.
    public let movingTime: TimeInterval
    public let distance: Distance

    public init(startedAt: Date, isPaused: Bool, movingTime: TimeInterval, distance: Distance) {
        self.startedAt = startedAt
        self.isPaused = isPaused
        self.movingTime = movingTime
        self.distance = distance
    }
}

/// A finished workout as saved by the recorder.
public struct RecordedWorkout: Sendable, Hashable {
    public let startDate: Date
    public let endDate: Date
    /// Time spent moving, paused time excluded.
    public let duration: TimeInterval
    public let distance: Distance?
    public let activeEnergyKilocalories: Double?
    /// GPS fixes saved with the route; zero when the workout was saved without one.
    public let routePointCount: Int

    public init(
        startDate: Date, endDate: Date, duration: TimeInterval, distance: Distance?,
        activeEnergyKilocalories: Double?, routePointCount: Int
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.duration = duration
        self.distance = distance
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.routePointCount = routePointCount
    }
}

/// Records a workout to Health on the watch: the session, live sample collection and the GPS route.
///
/// The watch app implements it with HealthKit and Core Location; `FakeWorkoutRecorder` stands in on the simulator
/// and in tests. The recorder does not decide what happens next: `WorkoutController` drives it from the session
/// state machine and feeds what it delivers through `eventHandler` to the metrics.
@MainActor
public protocol WorkoutRecorder: AnyObject {
    /// Receives samples and failures on the main actor. Set by `WorkoutController`.
    var eventHandler: ((WorkoutRecorderEvent) -> Void)? { get set }

    /// The current permissions, without asking for any.
    func currentAuthorization() async -> RecordingAuthorization

    /// Asks for the permissions not asked yet and returns the result.
    func requestAuthorization() async -> RecordingAuthorization

    /// Starts an outdoor run session and its collection at `date`.
    func start(at date: Date) async throws(WorkoutRecorderError)

    func pause(at date: Date)

    func resume(at date: Date)

    /// Ends the session at `date` and saves the workout with its route. Returns nil when it was saved but cannot be
    /// read back, for example while the watch is locked.
    func end(at date: Date) async throws(WorkoutRecorderError) -> RecordedWorkout?

    /// Reattaches to a workout that was in progress when the app quit, or returns nil when there is none.
    func recoverActiveWorkout() async throws(WorkoutRecorderError) -> RecoveredWorkout?
}

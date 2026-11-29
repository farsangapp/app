import CoreLocation
import FarsangCore
import Foundation
import HealthKit

/// Records an outdoor run to Health: an `HKWorkoutSession` with its `HKLiveWorkoutBuilder` collecting distance,
/// heart rate and active energy, and an `HKWorkoutRouteBuilder` fed from Core Location.
///
/// The active session keeps the app running with the screen off (`workout-processing` background mode), and a
/// stopped one still does, so `end` saves the workout and its route before it ends the session. Every fix
/// added to the route is also written to a `RouteJournal`, because HealthKit recovers the session after a relaunch
/// but not the route builder; recovery replays the journal into a new one.
@MainActor
final class HealthKitWorkoutRecorder: NSObject, WorkoutRecorder {
    var eventHandler: ((WorkoutRecorderEvent) -> Void)?

    /// Fixes less accurate than this, in meters, are left out of the saved route.
    private static let maxRouteAccuracy: CLLocationAccuracy = 50

    private let healthStore = HKHealthStore()
    private let locationManager = CLLocationManager()
    private let journal: RouteJournal

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?
    /// The last route insertion; each one waits for the one before, so the route is finished only after all of them.
    private var routeInsertion: Task<Void, Never>?
    private var routePointCount = 0
    private var isPaused = false
    private var isEnding = false
    /// Requests waiting for the user to answer the location prompt. Any authorization callback after the request
    /// releases them, even one that is still undetermined, so a dismissed prompt cannot leave the screen waiting.
    private var locationAuthorizationWaiters: [CheckedContinuation<Void, Never>] = []
    private var stopWaiter: CheckedContinuation<Void, Never>?

    init(journal: RouteJournal) {
        self.journal = journal
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = kCLDistanceFilterNone
    }

    // MARK: Authorization

    func currentAuthorization() async -> RecordingAuthorization {
        RecordingAuthorization(health: await healthStatus(), location: locationStatus())
    }

    func requestAuthorization() async -> RecordingAuthorization {
        if HKHealthStore.isHealthDataAvailable() {
            // A failure leaves the status as it was; the caller reads it back below.
            try? await healthStore.requestAuthorization(
                toShare: HealthKitMapping.shareTypes, read: HealthKitMapping.readTypes)
        }
        await requestLocationAuthorization()
        return await currentAuthorization()
    }

    /// Health can only say whether the app may save workouts; read access is never revealed.
    private func healthStatus() async -> PermissionStatus {
        guard HKHealthStore.isHealthDataAvailable() else { return .denied }
        switch healthStore.authorizationStatus(for: HKObjectType.workoutType()) {
        case .sharingDenied:
            return .denied
        case .sharingAuthorized:
            let request = try? await healthStore.statusForAuthorizationRequest(
                toShare: HealthKitMapping.shareTypes, read: HealthKitMapping.readTypes)
            return request == .shouldRequest ? .notDetermined : .granted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    private func locationStatus() -> PermissionStatus {
        switch locationManager.authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: .granted
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    private func requestLocationAuthorization() async {
        guard locationManager.authorizationStatus == .notDetermined else { return }
        await withCheckedContinuation { continuation in
            locationAuthorizationWaiters.append(continuation)
            locationManager.requestWhenInUseAuthorization()
        }
    }

    // MARK: Lifecycle

    func start(at date: Date) async throws(WorkoutRecorderError) {
        guard HKHealthStore.isHealthDataAvailable() else { throw .healthDataUnavailable }
        guard healthStore.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
            throw .notAuthorized
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = .outdoor
        let session: HKWorkoutSession
        do {
            session = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
        } catch {
            throw .sessionFailed(error.localizedDescription)
        }
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
        attach(session: session, builder: builder)
        journal.clear()
        startRoute(replaying: [])
        isPaused = false
        session.startActivity(with: date)
        do {
            try await builder.beginCollection(at: date)
        } catch {
            session.end()
            builder.discardWorkout()
            detach()
            throw .sessionFailed(error.localizedDescription)
        }
        startLocationUpdates()
    }

    func pause(at date: Date) {
        guard let session else { return }
        isPaused = true
        session.pause()
    }

    func resume(at date: Date) {
        guard let session else { return }
        isPaused = false
        session.resume()
    }

    func end(at date: Date) async throws(WorkoutRecorderError) -> RecordedWorkout? {
        guard let session, let builder else { return nil }
        isEnding = true
        locationManager.stopUpdatingLocation()
        defer { detach() }
        if session.state == .running || session.state == .paused {
            await withCheckedContinuation { continuation in
                stopWaiter = continuation
                session.stopActivity(with: date)
            }
        }
        let workout: HKWorkout?
        do {
            try await builder.endCollection(at: date)
            workout = try await builder.finishWorkout()
        } catch {
            // Nothing can retry once the builder is released, so discard it; the samples already saved stay.
            session.end()
            builder.discardWorkout()
            journal.clear()
            throw .saveFailed(error.localizedDescription)
        }
        await routeInsertion?.value
        var savedRoutePoints = 0
        if let workout, let routeBuilder, routePointCount > 0 {
            // The workout is already saved; a route that fails to save leaves it without one.
            if (try? await routeBuilder.finishRoute(with: workout, metadata: nil)) != nil {
                savedRoutePoints = routePointCount
            }
        }
        // Only now: an ended session no longer keeps the app running in the background, and the route is saved.
        session.end()
        journal.clear()
        guard let workout else { return nil }
        return RecordedWorkout(
            startDate: workout.startDate,
            endDate: workout.endDate,
            duration: workout.duration,
            distance: HealthKitMapping.distance(in: workout.statistics(for:)),
            activeEnergyKilocalories: HealthKitMapping.activeEnergyKilocalories(in: workout.statistics(for:)),
            routePointCount: savedRoutePoints
        )
    }

    func recoverActiveWorkout() async throws(WorkoutRecorderError) -> RecoveredWorkout? {
        let recovered: HKWorkoutSession?
        do {
            recovered = try await healthStore.recoverActiveWorkoutSession()
        } catch {
            throw .sessionFailed(error.localizedDescription)
        }
        // A workout started while HealthKit was looking keeps the recorder; it is never replaced.
        guard let session = recovered, self.session == nil else { return nil }
        let builder = session.associatedWorkoutBuilder()
        if builder.dataSource == nil {
            builder.dataSource = HKLiveWorkoutDataSource(
                healthStore: healthStore, workoutConfiguration: session.workoutConfiguration)
        }
        attach(session: session, builder: builder)
        startRoute(replaying: journal.load())
        switch session.state {
        case .running, .paused:
            break
        case .stopped:
            // The user had ended the run but the app quit before saving it: finish saving now, nothing to resume. A
            // failed save is rethrown so the controller can show it.
            _ = try await end(at: session.endDate ?? Date())
            return nil
        default:
            // A session that never started has nothing worth keeping.
            session.end()
            builder.discardWorkout()
            journal.clear()
            detach()
            return nil
        }
        isPaused = session.state == .paused
        startLocationUpdates()
        return RecoveredWorkout(
            startedAt: session.startDate ?? builder.startDate ?? Date(),
            isPaused: isPaused,
            movingTime: builder.elapsedTime,
            distance: HealthKitMapping.distance(in: builder.statistics(for:)) ?? .zero
        )
    }

}

// MARK: Session and route

extension HealthKitWorkoutRecorder {

    private func attach(session: HKWorkoutSession, builder: HKLiveWorkoutBuilder) {
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        isEnding = false
    }

    private func detach() {
        locationManager.stopUpdatingLocation()
        session = nil
        builder = nil
        routeBuilder = nil
        routeInsertion = nil
        routePointCount = 0
        isEnding = false
        resumeStopWaiter()
    }

    private func resumeStopWaiter() {
        stopWaiter?.resume()
        stopWaiter = nil
    }

    /// Whether a delegate callback came from the session or builder in use, not one from an earlier workout.
    private func isCurrent(session id: ObjectIdentifier) -> Bool {
        session.map(ObjectIdentifier.init) == id
    }

    private func isCurrent(builder id: ObjectIdentifier) -> Bool {
        builder.map(ObjectIdentifier.init) == id
    }

    fileprivate func sessionDidChange(_ id: ObjectIdentifier, to state: HKWorkoutSessionState) {
        guard isCurrent(session: id) else { return }
        switch state {
        case .stopped, .ended:
            resumeStopWaiter()
            if state == .ended, !isEnding {
                locationManager.stopUpdatingLocation()
                eventHandler?(.sessionEnded)
            }
        default:
            break
        }
    }

    fileprivate func sessionDidFail(_ id: ObjectIdentifier, message: String) {
        guard isCurrent(session: id) else { return }
        resumeStopWaiter()
        eventHandler?(.failed(.sessionFailed(message)))
    }

    fileprivate func builderDidCollect(
        _ id: ObjectIdentifier, heartRate: HeartRateSample?, totals: LiveWorkoutTotals
    ) {
        guard isCurrent(builder: id) else { return }
        if let heartRate { eventHandler?(.heartRate(heartRate)) }
        eventHandler?(.totals(totals))
    }

    private func startLocationUpdates() {
        guard locationStatus() == .granted else { return }
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.startUpdatingLocation()
    }

    private func startRoute(replaying points: [RoutePoint]) {
        routeBuilder = HKWorkoutRouteBuilder(healthStore: healthStore, device: nil)
        routeInsertion = nil
        routePointCount = 0
        insertIntoRoute(points.map(HealthKitMapping.location(from:)))
    }

    private func insertIntoRoute(_ fixes: [CLLocation]) {
        guard let routeBuilder, !fixes.isEmpty else { return }
        let previous = routeInsertion
        routeInsertion = Task {
            await previous?.value
            do {
                try await routeBuilder.insertRouteData(fixes)
                // Only count fixes for the builder still in use; a later workout has its own.
                if routeBuilder === self.routeBuilder { routePointCount += fixes.count }
            } catch {
                // A rejected batch only leaves a gap in the route; the workout itself is unaffected.
            }
        }
    }

    fileprivate func locationsDidUpdate(_ locations: [CLLocation]) {
        guard session != nil, !isEnding else { return }
        eventHandler?(.locations(locations.map(HealthKitMapping.sample(from:))))
        guard !isPaused else { return }
        let routeFixes = locations.filter { (0...Self.maxRouteAccuracy).contains($0.horizontalAccuracy) }
        guard !routeFixes.isEmpty else { return }
        // Losing the journal only matters if the app quits mid-run; the live route is unaffected.
        try? journal.append(routeFixes.map(HealthKitMapping.point(from:)))
        insertIntoRoute(routeFixes)
    }

    fileprivate func locationAuthorizationDidChange() {
        let waiters = locationAuthorizationWaiters
        locationAuthorizationWaiters = []
        for waiter in waiters { waiter.resume() }
    }
}

// HealthKit calls these on its own queues, so they hop to the main actor with values copied out first.
extension HealthKitWorkoutRecorder: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        let id = ObjectIdentifier(workoutSession)
        Task { @MainActor in self.sessionDidChange(id, to: toState) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        let id = ObjectIdentifier(workoutSession)
        let message = error.localizedDescription
        Task { @MainActor in self.sessionDidFail(id, message: message) }
    }
}

extension HealthKitWorkoutRecorder: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        let heartRate = HealthKitMapping.heartRate(in: workoutBuilder, collected: collectedTypes)
        let totals = HealthKitMapping.totals(of: workoutBuilder)
        let id = ObjectIdentifier(workoutBuilder)
        Task { @MainActor in self.builderDidCollect(id, heartRate: heartRate, totals: totals) }
    }
}

// Core Location calls these on the main thread, where the manager was created.
extension HealthKitWorkoutRecorder: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        locationAuthorizationDidChange()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        locationsDidUpdate(locations)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // Fixes resume on their own; a run without them is still saved, with a shorter route.
    }
}

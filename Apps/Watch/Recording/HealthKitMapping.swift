import CoreLocation
import FarsangCore
import Foundation
import HealthKit

/// The HealthKit types the recorder asks for, and conversions between HealthKit, Core Location and `FarsangCore`.
enum HealthKitMapping {
    static var heartRateType: HKQuantityType { HKQuantityType(.heartRate) }
    static var distanceType: HKQuantityType { HKQuantityType(.distanceWalkingRunning) }
    static var energyType: HKQuantityType { HKQuantityType(.activeEnergyBurned) }

    /// The workout, its route and the samples the live builder saves with it.
    static var shareTypes: Set<HKSampleType> {
        [HKObjectType.workoutType(), HKSeriesType.workoutRoute(), heartRateType, distanceType, energyType]
    }

    static var readTypes: Set<HKObjectType> {
        [HKObjectType.workoutType(), HKSeriesType.workoutRoute(), heartRateType, distanceType, energyType]
    }

    /// Total distance from a builder's or a workout's `statistics(for:)`.
    static func distance(in statistics: (HKQuantityType) -> HKStatistics?) -> Distance? {
        statistics(distanceType)?.sumQuantity().map { Distance(meters: $0.doubleValue(for: .meter())) }
    }

    /// Total active energy in kilocalories from a builder's or a workout's `statistics(for:)`.
    static func activeEnergyKilocalories(in statistics: (HKQuantityType) -> HKStatistics?) -> Double? {
        statistics(energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
    }

    /// The latest heart rate the builder collected, if this batch had one.
    static func heartRate(in builder: HKLiveWorkoutBuilder, collected types: Set<HKSampleType>) -> HeartRateSample? {
        guard types.contains(heartRateType),
            let statistics = builder.statistics(for: heartRateType),
            let quantity = statistics.mostRecentQuantity(),
            let interval = statistics.mostRecentQuantityDateInterval()
        else { return nil }
        let beatsPerMinute = quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        return HeartRateSample(timestamp: interval.end, beatsPerMinute: beatsPerMinute)
    }

    static func totals(of builder: HKLiveWorkoutBuilder) -> LiveWorkoutTotals {
        LiveWorkoutTotals(
            distance: distance(in: builder.statistics(for:)),
            activeEnergyKilocalories: activeEnergyKilocalories(in: builder.statistics(for:))
        )
    }

    static func sample(from location: CLLocation) -> LocationSample {
        LocationSample(
            timestamp: location.timestamp,
            coordinate: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            horizontalAccuracy: location.horizontalAccuracy
        )
    }

    static func point(from location: CLLocation) -> RoutePoint {
        RoutePoint(
            timestamp: location.timestamp,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            altitude: location.altitude,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: location.verticalAccuracy,
            course: location.course,
            speed: location.speed
        )
    }

    static func location(from point: RoutePoint) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude),
            altitude: point.altitude,
            horizontalAccuracy: point.horizontalAccuracy,
            verticalAccuracy: point.verticalAccuracy,
            course: point.course,
            speed: point.speed,
            timestamp: point.timestamp
        )
    }
}

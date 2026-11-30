/// Turns the raw elevations along a path into a profile that climb can be measured on.
///
/// GPS and barometer noise adds a small rise at almost every point, so summing raw rises overstates climb badly. Two
/// steps remove it: a moving average over distance, then only counting a change of direction once it is larger than
/// a threshold. The average has little to work with at the two ends of a path, so outliers there are replaced first.
enum ElevationProfile {
    /// How far to each side of a point the average reaches.
    static let smoothingRadiusMeters = 40.0
    /// A rise or fall smaller than this, against the trend before it, is noise.
    static let noiseThresholdMeters = 3.0
    /// How far from an end of the path outliers are looked for, and over what the trend there is measured.
    private static let endStretchMeters = 100.0
    /// The trend is measured on one sample for each of these lengths of path, so that many fixes close together, as
    /// while waiting at the start, count no more than one.
    private static let trendSampleMeters = 8.0
    /// An elevation this far from the trend at an end of the path is an error, such as a poor first GPS fix.
    private static let endOutlierMeters = 5.0
    /// With fewer samples than this, a wrong elevation cannot be told from steep ground.
    private static let fewestTrendSamples = 5

    /// Fills gaps and smooths. `distances` is the distance along the path of each elevation, never decreasing.
    /// Returns `nil` with fewer than two elevations.
    static func smoothed(_ elevations: [Double?], at distances: [Double]) -> [Double]? {
        guard var profile = filled(elevations, at: distances), let total = distances.last else { return nil }
        replaceOutliers(in: &profile, at: distances, over: distances.prefix { $0 <= endStretchMeters }.indices)
        let tail = distances.reversed().prefix { total - $0 <= endStretchMeters }.count
        replaceOutliers(in: &profile, at: distances, over: (distances.count - tail)..<distances.count)
        return averaged(profile, at: distances)
    }

    /// Climb and descent between the turning points of the profile. A turning point counts once the profile has come
    /// back from it by the noise threshold, so a steady slope is measured in full.
    static func change(over profile: [Double]) -> Route.ElevationChange {
        var climb = 0.0
        var descent = 0.0
        if let first = profile.first {
            // The last turning point, and the furthest the profile has gone from it since.
            var turn = first
            var extreme = first
            var direction = 0.0
            var lowest = first
            var highest = first

            func count(_ change: Double) {
                if change > 0 { climb += change } else { descent -= change }
            }

            for elevation in profile.dropFirst() {
                if direction == 0 {
                    lowest = min(lowest, elevation)
                    highest = max(highest, elevation)
                    if elevation - lowest >= noiseThresholdMeters {
                        (turn, extreme, direction) = (lowest, elevation, 1)
                    } else if highest - elevation >= noiseThresholdMeters {
                        (turn, extreme, direction) = (highest, elevation, -1)
                    }
                } else if (elevation - extreme) * direction > 0 {
                    extreme = elevation
                } else if (extreme - elevation) * direction >= noiseThresholdMeters {
                    count(extreme - turn)
                    (turn, extreme, direction) = (extreme, elevation, -direction)
                }
            }
            if direction != 0 { count(extreme - turn) }
        }
        return Route.ElevationChange(
            climb: Distance(meters: RouteResolution.roundedMeters(climb)),
            descent: Distance(meters: RouteResolution.roundedMeters(descent)))
    }

    /// Interpolates missing elevations along the distance, holding the first and last known ones out to the ends.
    private static func filled(_ elevations: [Double?], at distances: [Double]) -> [Double]? {
        let known = elevations.indices.filter { elevations[$0] != nil }
        guard known.count > 1, let first = known.first, let last = known.last else { return nil }
        var result = elevations.map { $0 ?? 0 }
        for index in 0..<first { result[index] = result[first] }
        for index in last..<result.count { result[index] = result[last] }
        for (before, after) in zip(known, known.dropFirst()) {
            let length = distances[after] - distances[before]
            for index in (before + 1)..<after {
                let fraction = length > 0 ? (distances[index] - distances[before]) / length : 0
                result[index] = result[before] + (result[after] - result[before]) * fraction
            }
        }
        return result
    }

    /// Puts the points that stray from the trend of a stretch back on it. The trend is a Theil-Sen line, with the
    /// median of the slopes between pairs of samples: a few wrong values cannot move it, and it follows a steady slope
    /// exactly. No point is moved beyond the highest or lowest sample, so a poor line cannot invent a hill.
    private static func replaceOutliers(in profile: inout [Double], at distances: [Double], over stretch: Range<Int>) {
        let samples = Dictionary(grouping: stretch) { Int(distances[$0] / trendSampleMeters) }
            .sorted { $0.key < $1.key }
            .map { _, indices in
                (distance: median(indices.map { distances[$0] }), elevation: median(indices.map { profile[$0] }))
            }
        guard samples.count >= fewestTrendSamples,
            let lowest = samples.map(\.elevation).min(), let highest = samples.map(\.elevation).max()
        else { return }
        var slopes: [Double] = []
        for (position, first) in samples.enumerated() {
            // Two samples close together say nothing about the slope, only about the noise.
            for second in samples.dropFirst(position + 1) where second.distance - first.distance >= trendSampleMeters {
                slopes.append((second.elevation - first.elevation) / (second.distance - first.distance))
            }
        }
        let slope = median(slopes)
        let base = median(samples.map { $0.elevation - slope * $0.distance })
        for index in stretch {
            let expected = base + slope * distances[index]
            if abs(profile[index] - expected) > endOutlierMeters {
                profile[index] = min(max(expected, lowest), highest)
            }
        }
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// The mean of the points within the radius of each point. The window narrows toward either end of the path to
    /// stay centered, because a one-sided average would flatten a slope there and lose climb.
    private static func averaged(_ elevations: [Double], at distances: [Double]) -> [Double] {
        guard let total = distances.last else { return elevations }
        var sums = [0.0]
        sums.reserveCapacity(elevations.count + 1)
        for elevation in elevations { sums.append(sums[sums.count - 1] + elevation) }

        // Both ends of the window only ever move forward, which keeps this linear.
        var start = 0
        var end = 0
        return elevations.indices.map { index in
            let center = distances[index]
            let radius = max(0, min(smoothingRadiusMeters, center, total - center))
            while start < index, distances[start] < center - radius { start += 1 }
            end = max(end, index)
            while end + 1 < elevations.count, distances[end + 1] <= center + radius { end += 1 }
            return (sums[end + 1] - sums[start]) / Double(end + 1 - start)
        }
    }
}

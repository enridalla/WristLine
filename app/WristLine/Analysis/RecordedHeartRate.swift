import Foundation

/// Heart rate of the session, for display only, not part of the score.
struct RecordedHeartRate {
    /// In bpm, over the distinct HealthKit readings.
    let average: Double?
    let maximum: Double?
    let series: DrivingSession.HeartRateSeries?

    private struct HeartRateMeasurement {
        let elapsedSeconds: Double
        let bpm: Double
    }

    /// Median every 5 s (HealthKit updates roughly every 5 s), with a wider step in long sessions.
    ///
    /// Keeps the series under 720 points. The peak always stays visible.
    static func capture(
        from data: SensorCSV.Parsed
    ) -> RecordedHeartRate {
        guard let firstTimestamp = data.timestamps.first,
              let lastTimestamp = data.timestamps.last,
              lastTimestamp >= firstTimestamp else {
            return RecordedHeartRate(average: nil, maximum: nil, series: nil)
        }

        let measurements = heartRateMeasurements(
            from: data,
            firstTimestamp: firstTimestamp
        )
        guard !measurements.isEmpty else {
            return RecordedHeartRate(average: nil, maximum: nil, series: nil)
        }

        let values = measurements.map(\.bpm)
        let peakMeasurement = measurements.max { lhs, rhs in
            lhs.bpm < rhs.bpm
        }
        let average = values.reduce(0, +) / Double(values.count)
        let maximum = peakMeasurement?.bpm
        let duration = max(0, lastTimestamp - firstTimestamp)
        let maximumPointCount = 720
        let bucketWidth = max(
            5,
            ceil(duration / Double(maximumPointCount - 1))
        )
        let bucketCount = max(1, Int(floor(duration / bucketWidth)) + 1)

        var valueBuckets = Array(repeating: [Double](), count: bucketCount)
        var elapsedSums = Array(repeating: 0.0, count: bucketCount)
        var elapsedCounts = Array(repeating: 0, count: bucketCount)

        for measurement in measurements {
            let bucket = min(
                bucketCount - 1,
                Int(floor(measurement.elapsedSeconds / bucketWidth))
            )
            valueBuckets[bucket].append(measurement.bpm)
            elapsedSums[bucket] += measurement.elapsedSeconds
            elapsedCounts[bucket] += 1
        }

        var points: [DrivingSession.HeartRatePoint] = []
        points.reserveCapacity(bucketCount)
        for bucket in valueBuckets.indices where !valueBuckets[bucket].isEmpty {
            let ordered = valueBuckets[bucket].sorted()
            let middle = ordered.count / 2
            let median: Double
            if ordered.count.isMultiple(of: 2) {
                median = (ordered[middle - 1] + ordered[middle]) / 2
            } else {
                median = ordered[middle]
            }
            let bucketElapsed = elapsedSums[bucket] / Double(elapsedCounts[bucket])
            let peakBelongsToBucket = peakMeasurement.map {
                min(
                    bucketCount - 1,
                    Int(floor($0.elapsedSeconds / bucketWidth))
                ) == bucket
            } ?? false
            // A median would hide the peak and the chart wouldn't reach the maximum written above it.
            let displayedValue = peakBelongsToBucket
                ? (peakMeasurement?.bpm ?? median)
                : median
            let displayedElapsed = peakBelongsToBucket
                ? (peakMeasurement?.elapsedSeconds ?? bucketElapsed)
                : bucketElapsed
            points.append(
                DrivingSession.HeartRatePoint(
                    index: bucket,
                    elapsedSeconds: displayedElapsed,
                    bpm: displayedValue
                )
            )
        }

        let series = points.isEmpty ? nil : DrivingSession.HeartRateSeries(points: points)
        return RecordedHeartRate(
            average: average,
            maximum: maximum,
            series: series
        )
    }

    /// Same range as the Watch, anything outside is a wrong reading.
    private static func isValidHeartRate(_ value: Double) -> Bool {
        value.isFinite && value > 30 && value < 240
    }

    /// The CSV repeats the heart rate on every row, `heartRateUpdatedAt` lets each reading be kept only once.
    ///
    /// If the column is missing, all valid rows are used.
    private static func heartRateMeasurements(
        from data: SensorCSV.Parsed,
        firstTimestamp: Double
    ) -> [HeartRateMeasurement] {
        let hasUpdateTimestamps = data.heartRateUpdatedAt.contains {
            $0.isFinite && $0 > 0
        }

        if !hasUpdateTimestamps {
            return data.timestamps.indices.compactMap { index in
                let value = data.heartRate[index]
                guard isValidHeartRate(value) else { return nil }
                return HeartRateMeasurement(
                    elapsedSeconds: max(0, data.timestamps[index] - firstTimestamp),
                    bpm: value
                )
            }
        }

        var seenUpdates: Set<Double> = []
        var measurements: [HeartRateMeasurement] = []
        measurements.reserveCapacity(min(data.count, 1_000))
        for index in data.timestamps.indices {
            let value = data.heartRate[index]
            let updatedAt = data.heartRateUpdatedAt[index]
            let age = data.timestamps[index] - updatedAt
            guard isValidHeartRate(value),
                  updatedAt.isFinite,
                  updatedAt > 0,
                  age >= -1,
                  age <= 30,
                  seenUpdates.insert(updatedAt).inserted else { continue }
            measurements.append(
                HeartRateMeasurement(
                    elapsedSeconds: max(0, updatedAt - firstTimestamp),
                    bpm: value
                )
            )
        }
        return measurements
    }
}

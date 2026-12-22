import Foundation

enum SensorCSV {
    /// One array per CSV column, all the same length and sorted by time (g, rad/s, rad).
    struct Parsed {
        /// Seconds since the Watch booted.
        let timestamps: [Double]
        let userAccelX: [Double]
        let userAccelY: [Double]
        let userAccelZ: [Double]
        let gyroX: [Double]
        let gyroY: [Double]
        let gyroZ: [Double]
        /// The only attitude column used by the analysis.
        let roll: [Double]
        let gravityX: [Double]
        let gravityY: [Double]
        let gravityZ: [Double]
        /// Heart rate in bpm, NaN if the column is missing.
        let heartRate: [Double]
        let heartRateUpdatedAt: [Double]
        /// 0 driving, 1 straight, 2 quarter turn right, 3 quarter turn left.
        var calibrationPhase: [Int] = []
        /// From the first row that has it, nil if the column is missing.
        var steerRatio: Int? = nil

        var count: Int { timestamps.count }

        var hasCalibration: Bool { calibrationPhase.contains { $0 > 0 } }

        /// Copy with only the given rows, for example without the calibration.
        func subset(_ indices: [Int]) -> Parsed {
            func pick(_ values: [Double]) -> [Double] { indices.map { values[$0] } }
            return Parsed(
                timestamps: pick(timestamps),
                userAccelX: pick(userAccelX), userAccelY: pick(userAccelY), userAccelZ: pick(userAccelZ),
                gyroX: pick(gyroX), gyroY: pick(gyroY), gyroZ: pick(gyroZ),
                roll: pick(roll),
                gravityX: pick(gravityX), gravityY: pick(gravityY), gravityZ: pick(gravityZ),
                heartRate: pick(heartRate), heartRateUpdatedAt: pick(heartRateUpdatedAt),
                calibrationPhase: calibrationPhase.isEmpty ? [] : indices.map { calibrationPhase[$0] },
                steerRatio: steerRatio
            )
        }
    }

    /// Reads the Watch CSV and drops incomplete or non-numeric rows.
    ///
    /// Columns are looked up by name, so their order in the file doesn't matter.
    /// - Returns: `nil` if the file can't be read, if a required column is missing
    ///   or if fewer than 50 valid rows are left (half a second at 100 Hz).
    static func parse(fileURL: URL) -> Parsed? {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return nil
        }
        var lines = content.split(whereSeparator: \.isNewline)
        guard let headerLine = lines.first else { return nil }
        lines.removeFirst()

        let header = headerLine.split(separator: ",", omittingEmptySubsequences: false)
            .map(String.init)
        // If a header is duplicated, the first one wins.
        var index: [String: Int] = [:]
        for (offset, name) in header.enumerated() where index[name] == nil {
            index[name] = offset
        }

        guard let timestampIndex = index["timestamp"],
              let userAccelXIndex = index["userAccelX"],
              let userAccelYIndex = index["userAccelY"],
              let userAccelZIndex = index["userAccelZ"],
              let gyroXIndex = index["gyroX"],
              let gyroYIndex = index["gyroY"],
              let gyroZIndex = index["gyroZ"],
              let rollIndex = index["attRoll"],
              let gravityXIndex = index["gravityX"],
              let gravityYIndex = index["gravityY"],
              let gravityZIndex = index["gravityZ"] else { return nil }

        let heartRateIndex = index["heartRate"]
        let heartRateUpdatedAtIndex = index["heartRateUpdatedAt"]
        let calibrationPhaseIndex = index["calibrationPhase"]
        let steerRatioIndex = index["steerRatio"]
        var calibrationPhase: [Int] = []
        var steerRatio: Int? = nil

        var timestamps: [Double] = []
        var userAccelX: [Double] = []
        var userAccelY: [Double] = []
        var userAccelZ: [Double] = []
        var gyroX: [Double] = []
        var gyroY: [Double] = []
        var gyroZ: [Double] = []
        var roll: [Double] = []
        var gravityX: [Double] = [], gravityY: [Double] = [], gravityZ: [Double] = []
        var heartRate: [Double] = []
        var heartRateUpdatedAt: [Double] = []

        // A session has hundreds of thousands of rows.
        let capacity = lines.count
        timestamps.reserveCapacity(capacity)
        userAccelX.reserveCapacity(capacity); userAccelY.reserveCapacity(capacity); userAccelZ.reserveCapacity(capacity)
        gyroX.reserveCapacity(capacity); gyroY.reserveCapacity(capacity); gyroZ.reserveCapacity(capacity)
        roll.reserveCapacity(capacity)
        gravityX.reserveCapacity(capacity); gravityY.reserveCapacity(capacity); gravityZ.reserveCapacity(capacity)
        heartRate.reserveCapacity(capacity)
        heartRateUpdatedAt.reserveCapacity(capacity)

        func value(_ parts: [Substring], at column: Int?) -> Double {
            guard let column, column < parts.count else { return .nan }
            return Double(parts[column]) ?? .nan
        }

        let requiredColumns = [timestampIndex, userAccelXIndex, userAccelYIndex, userAccelZIndex,
                               gyroXIndex, gyroYIndex, gyroZIndex, rollIndex,
                               gravityXIndex, gravityYIndex, gravityZIndex]
        for line in lines {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false)
            guard requiredColumns.allSatisfy({ $0 < parts.count }),
                  let timestamp = Double(parts[timestampIndex]),
                  let ax = Double(parts[userAccelXIndex]),
                  let ay = Double(parts[userAccelYIndex]),
                  let az = Double(parts[userAccelZIndex]),
                  let gx = Double(parts[gyroXIndex]),
                  let gy = Double(parts[gyroYIndex]),
                  let gz = Double(parts[gyroZIndex]),
                  let r = Double(parts[rollIndex]),
                  let qx = Double(parts[gravityXIndex]),
                  let qy = Double(parts[gravityYIndex]),
                  let qz = Double(parts[gravityZIndex]),
                  [timestamp, ax, ay, az, gx, gy, gz, r, qx, qy, qz]
                    .allSatisfy(\.isFinite) else { continue }

            timestamps.append(timestamp)
            userAccelX.append(ax); userAccelY.append(ay); userAccelZ.append(az)
            gyroX.append(gx); gyroY.append(gy); gyroZ.append(gz)
            roll.append(r)
            gravityX.append(qx); gravityY.append(qy); gravityZ.append(qz)
            heartRate.append(value(parts, at: heartRateIndex))
            heartRateUpdatedAt.append(value(parts, at: heartRateUpdatedAtIndex))
            let phase = value(parts, at: calibrationPhaseIndex)
            calibrationPhase.append(phase.isFinite ? Int(phase) : 0)
            if steerRatio == nil {
                let ratio = value(parts, at: steerRatioIndex)
                if ratio.isFinite, ratio > 0 { steerRatio = Int(ratio) }
            }
        }

        guard timestamps.count >= 50 else { return nil }

        // The interpolation downstream needs strictly increasing times.
        let order = timestamps.indices.sorted { timestamps[$0] < timestamps[$1] }
        var keep: [Int] = []
        var previous = -Double.infinity
        for index in order where timestamps[index] > previous {
            keep.append(index)
            previous = timestamps[index]
        }
        guard keep.count >= 50 else { return nil }
        func selected(_ values: [Double]) -> [Double] { keep.map { values[$0] } }
        return Parsed(
            timestamps: selected(timestamps),
            userAccelX: selected(userAccelX), userAccelY: selected(userAccelY), userAccelZ: selected(userAccelZ),
            gyroX: selected(gyroX), gyroY: selected(gyroY), gyroZ: selected(gyroZ),
            roll: selected(roll),
            gravityX: selected(gravityX), gravityY: selected(gravityY), gravityZ: selected(gravityZ),
            heartRate: selected(heartRate),
            heartRateUpdatedAt: selected(heartRateUpdatedAt),
            calibrationPhase: keep.map { calibrationPhase[$0] },
            steerRatio: steerRatio
        )
    }
}

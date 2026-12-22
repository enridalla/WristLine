import Foundation
import CoreMotion
import HealthKit

/// Records the sensors to CSV.
///
/// CoreMotion runs on `motionQueue` and HealthKit on another queue, so heart rate and calibration
/// live in classes with a lock and the sensor callback never touches the main actor.
/// The workout session keeps the app alive with the wrist down, otherwise watchOS suspends it.
@MainActor
final class MotionRecorder: NSObject, HKLiveWorkoutBuilderDelegate {
    /// On the main actor, once per second (when the file is flushed).
    var onHeartRate: ((Double) -> Void)?

    /// 100 Hz, like the training set sessions.
    private static let samplesPerSecond = 100
    private let motion = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "WristLine.Motion"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let healthStore = HKHealthStore()
    private var workoutSession: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?
    private var output: RecordingFile?
    private nonisolated let heartRate = LatestHeartRate()
    private nonisolated let calibration = CalibrationState()

    // MARK: - Calibration

    /// Phase written in every CSV row, 0 driving, 1 straight, 2 right, 3 left.
    ///
    /// The pipeline computes the wrist gain from these rows.
    func setCalibrationPhase(_ phase: Int) { calibration.setPhase(phase) }

    /// How many seconds the wrist has been still.
    func secondsStill() -> Double { calibration.secondsStill() }

    // MARK: - Recording

    /// Permission to write workouts is only needed to start the workout session.
    func requestAuthorization() {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return }
        healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()],
                                          read: [type]) { _, _ in }
    }

    /// Starts the workout session and the sensor recording.
    ///
    /// - Parameter steerRatio: steering ratio of the ACC setup, written in every CSV row.
    func start(steerRatio: Int) throws {
        guard motion.isDeviceMotionAvailable else { throw RecorderError.motionUnavailable }
        let file = try RecordingFile(flushEvery: Self.samplesPerSecond)
        heartRate.update(0, at: 0)
        calibration.reset()
        // Local copies, the closure runs outside the main actor.
        let calibration = self.calibration
        do {
            try startWorkout()
        } catch {
            file.discard()
            throw error
        }
        output = file
        let heartRate = self.heartRate
        motion.deviceMotionUpdateInterval = 1.0 / Double(Self.samplesPerSecond)
        motion.startDeviceMotionUpdates(to: motionQueue) { [weak self] reading, _ in
            guard let self, let reading else { return }
            let snapshot = heartRate.current()
            let rotation = reading.rotationRate
            let phase = calibration.observe(
                rotation: (rotation.x * rotation.x + rotation.y * rotation.y + rotation.z * rotation.z).squareRoot(),
                at: reading.timestamp)
            let sample = SensorSample(
                timestamp: reading.timestamp,
                userAccelX: reading.userAcceleration.x,
                userAccelY: reading.userAcceleration.y,
                userAccelZ: reading.userAcceleration.z,
                gravityX: reading.gravity.x,
                gravityY: reading.gravity.y,
                gravityZ: reading.gravity.z,
                gyroX: reading.rotationRate.x,
                gyroY: reading.rotationRate.y,
                gyroZ: reading.rotationRate.z,
                attRoll: reading.attitude.roll,
                attPitch: reading.attitude.pitch,
                attYaw: reading.attitude.yaw,
                heartRate: snapshot.value,
                heartRateUpdatedAt: snapshot.updatedAt,
                calibrationPhase: phase,
                steerRatio: steerRatio
            )
            // Only on flush, so once per second.
            if file.append(sample) {
                let value = snapshot.liveValue(at: reading.timestamp)
                Task { @MainActor in self.onHeartRate?(value) }
            }
        }
    }

    /// Stops recording and writes the CSV.
    ///
    /// The workout is discarded, so it doesn't end up in Health.
    /// - Returns: URL of the CSV in the temporary folder.
    func stopAndWriteCSV() throws -> URL {
        motion.stopDeviceMotionUpdates()
        // Let the samples already queued reach the file.
        motionQueue.waitUntilAllOperationsAreFinished()
        let file = output
        output = nil
        defer {
            workoutSession?.end()
            workoutBuilder?.discardWorkout()
            workoutBuilder = nil
            workoutSession = nil
        }
        guard let file else { throw RecorderError.fileUnavailable }
        return try file.finish()
    }

    // MARK: - HealthKit

    private func startWorkout() throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .other
        configuration.locationType = .indoor
        let session = try HKWorkoutSession(healthStore: healthStore,
                                            configuration: configuration)
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore,
                                                     workoutConfiguration: configuration)
        builder.delegate = self
        session.startActivity(with: Date())
        builder.beginCollection(withStart: Date()) { _, _ in }
        workoutSession = session
        workoutBuilder = builder
    }

    nonisolated func workoutBuilder(_ builder: HKLiveWorkoutBuilder,
                                    didCollectDataOf types: Set<HKSampleType>) {
        guard let type = HKQuantityType.quantityType(forIdentifier: .heartRate),
              types.contains(type),
              let quantity = builder.statistics(for: type)?.mostRecentQuantity() else { return }
        let bpm = quantity.doubleValue(for: HKUnit(from: "count/min"))
        // Same clock as the CoreMotion timestamps.
        heartRate.update(bpm.isFinite && bpm > 30 && bpm < 240 ? bpm : 0,
                         at: ProcessInfo.processInfo.systemUptime)
    }

    nonisolated func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}

    enum RecorderError: Error {
        case motionUnavailable
        case fileUnavailable
        case writeFailed
    }
}

// MARK: - State shared between queues

/// Last heart rate. HealthKit writes it and CoreMotion reads it, the lock keeps value and time together (hence `@unchecked Sendable`).
private final class LatestHeartRate: @unchecked Sendable {
    struct Snapshot {
        /// Heart rate in bpm, 0 if there is no valid reading.
        let value: Double
        /// System uptime in seconds, 0 if no reading has arrived yet.
        let updatedAt: Double

        /// Readings older than 30 s are not shown.
        func liveValue(at timestamp: Double) -> Double {
            let age = timestamp - updatedAt
            return updatedAt > 0 && age >= -1 && age <= 30
                && value.isFinite && value > 30 && value < 240 ? value : 0
        }
    }

    private let lock = NSLock()
    private var snapshot = Snapshot(value: 0, updatedAt: 0)

    func current() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    func update(_ value: Double, at timestamp: Double) {
        lock.lock()
        defer { lock.unlock() }
        snapshot = Snapshot(value: value, updatedAt: timestamp)
    }
}

/// Calibration phase and wrist stillness. The phase comes from the main actor, the rotation from the sensors.
private final class CalibrationState: @unchecked Sendable {
    /// Threshold in rad/s (about 17°/s), above it the wrist is moving.
    private static let movingRate = 0.3

    private let lock = NSLock()
    private var phase = 0
    private var lastMoving = 0.0
    private var lastTimestamp = 0.0

    func reset() {
        lock.lock(); defer { lock.unlock() }
        phase = 0; lastMoving = 0; lastTimestamp = 0
    }

    func setPhase(_ value: Int) {
        lock.lock(); defer { lock.unlock() }
        phase = value
        lastMoving = lastTimestamp
    }

    func observe(rotation: Double, at timestamp: Double) -> Int {
        lock.lock(); defer { lock.unlock() }
        if lastTimestamp == 0 || rotation > Self.movingRate { lastMoving = timestamp }
        lastTimestamp = timestamp
        return phase
    }

    func secondsStill() -> Double {
        lock.lock(); defer { lock.unlock() }
        return max(lastTimestamp - lastMoving, 0)
    }
}

// MARK: - File

/// CSV written in blocks of `flushEvery` rows instead of one write every 10 ms.
///
/// Only used by the sensor queue (and by `finish` once the queue is empty), so no lock is needed.
/// After the first error it stops writing and `finish` throws the error.
private final class RecordingFile: @unchecked Sendable {
    private let url: URL
    private let handle: FileHandle
    private let flushEvery: Int
    private var buffer = ""
    private var count = 0
    private var writeFailed = false

    init(flushEvery: Int) throws {
        self.flushEvery = flushEvery
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("session_\(UUID().uuidString).csv")
        guard FileManager.default.createFile(atPath: url.path,
                                             contents: Data((SensorSample.csvHeader + "\n").utf8)) else {
            throw MotionRecorder.RecorderError.fileUnavailable
        }
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    /// Adds a sample and writes to disk every `flushEvery` rows.
    ///
    /// - Returns: `true` if it wrote to disk.
    func append(_ sample: SensorSample) -> Bool {
        guard !writeFailed else { return false }
        buffer += sample.csvLine
        buffer += "\n"
        count += 1
        guard count.isMultiple(of: flushEvery) else { return false }
        flush()
        return true
    }

    private func flush() {
        guard !buffer.isEmpty, !writeFailed else { return }
        do {
            try handle.write(contentsOf: Data(buffer.utf8))
            buffer.removeAll(keepingCapacity: true)
        } catch {
            writeFailed = true
        }
    }

    func finish() throws -> URL {
        flush()
        do {
            try handle.synchronize()
            try handle.close()
        } catch {
            writeFailed = true
        }
        guard !writeFailed else { throw MotionRecorder.RecorderError.writeFailed }
        return url
    }

    func discard() {
        try? handle.close()
        try? FileManager.default.removeItem(at: url)
    }
}

/// CSV row. The columns must stay the ones read by the Python pipeline and by `SensorCSV`.
private struct SensorSample {
    /// Seconds since the Watch booted, like `CMDeviceMotion.timestamp`.
    let timestamp: Double
    /// Acceleration without gravity, in g.
    let userAccelX: Double
    let userAccelY: Double
    let userAccelZ: Double
    /// Gravity vector in g, gives the wrist tilt.
    let gravityX: Double
    let gravityY: Double
    let gravityZ: Double
    /// Gyroscope angular velocity, in rad/s.
    let gyroX: Double
    let gyroY: Double
    let gyroZ: Double
    /// Watch attitude, in radians.
    let attRoll: Double
    let attPitch: Double
    let attYaw: Double
    /// Heart rate in bpm, 0 if unavailable.
    let heartRate: Double
    /// Uptime of the last heart rate reading, so the iPhone can spot repeated readings. 0 = none.
    let heartRateUpdatedAt: Double
    let calibrationPhase: Int
    let steerRatio: Int

    static let csvHeader = [
        "timestamp",
        "userAccelX", "userAccelY", "userAccelZ",
        "gravityX", "gravityY", "gravityZ",
        "gyroX", "gyroY", "gyroZ",
        "attRoll", "attPitch", "attYaw",
        "heartRate", "heartRateUpdatedAt",
        "calibrationPhase", "steerRatio"
    ].joined(separator: ",")

    // The POSIX locale keeps the decimal separator a dot.
    var csvLine: String {
        String(
            format: "%.6f,%.7f,%.7f,%.7f,%.7f,%.7f,%.7f,%.7f,%.7f,%.7f,%.7f,%.7f,%.7f,%.1f,%.6f,%ld,%ld",
            locale: Locale(identifier: "en_US_POSIX"),
            timestamp,
            userAccelX, userAccelY, userAccelZ,
            gravityX, gravityY, gravityZ,
            gyroX, gyroY, gyroZ,
            attRoll, attPitch, attYaw,
            heartRate,
            heartRateUpdatedAt,
            calibrationPhase,
            steerRatio
        )
    }
}

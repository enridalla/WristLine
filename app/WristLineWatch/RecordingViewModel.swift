import Foundation
import Observation
import WatchKit

/// Recording state on the Watch. The sensors are in `MotionRecorder`, the iPhone in `PhoneTransfer`, the guided calibration is here. It can be started from the Watch or the iPhone.
@MainActor
@Observable
final class RecordingViewModel {
    /// Singleton because a command from the iPhone can arrive before the screen exists.
    static let shared = RecordingViewModel()

    private(set) var isRecording = false
    private(set) var heartRate: Double = 0
    private(set) var elapsed: TimeInterval = 0
    private(set) var statusMessage = "Ready"
    private(set) var isSending = false
    private(set) var sendProgress: Double = 0
    /// "Sent" for two seconds, then back to the start screen.
    private(set) var justSent = false

    // Last values sent, to skip repeated messages.
    private var sentHeartRate = 0
    private var sentHeartRateAt = Date.distantPast
    private var sentHold = -1.0
    private var sentSendProgress = -1.0
    /// Recording needs a setup.
    private(set) var configuration: RecordingConfiguration?

    // MARK: - Calibration

    /// The three calibration poses, the raw value is the phase written in the CSV.
    enum CalibrationStep: Int, CaseIterable {
        case straight = 1, right = 2, left = 3

        var title: String {
            switch self {
            case .straight: "Wheel straight"
            case .right: "Quarter turn right"
            case .left: "Quarter turn left"
            }
        }
        var shortTitle: String {
            switch self {
            case .straight: "Straight"
            case .right: "Quarter turn right"
            case .left: "Quarter turn left"
            }
        }
        var wheelAngle: Double {
            switch self {
            case .straight: 0
            case .right: 90
            case .left: -90
            }
        }
        /// Name of the state sent to the iPhone.
        var stateName: String {
            switch self {
            case .straight: "straight"
            case .right: "right"
            case .left: "left"
            }
        }
    }
    private(set) var countdown: Int?
    /// `nil` before the countdown and while driving.
    private(set) var calibrationStep: CalibrationStep?
    /// 0-1, progress of the current pose.
    private(set) var holdProgress: Double = 0
    var isCalibrating: Bool { countdown != nil || calibrationStep != nil }
    private var calibrationTask: Task<Void, Never>?

    /// Calibration timings, in seconds.
    private enum Calibration {
        static let countdown = 3
        /// How long the wrist must stay still for the pose to count.
        static let holdSeconds = 1.5
        /// Minimum time to reach the quarter turn.
        static let turnSeconds = 1.5
        /// After this it moves on anyway. If the pose is wrong the gain falls outside `CALIBRATION_GAIN_RANGE` and the calibration is ignored.
        static let timeoutSeconds = 20.0
    }

    private let recorder = MotionRecorder()
    private let transfer = PhoneTransfer.shared
    private var timer: Timer?
    private var startDate: Date?
    private var driveStart: Date?
    /// Setup at the start, it doesn't change if the iPhone sends another one.
    private var activeRecordingConfiguration: RecordingConfiguration?

    // MARK: - Setup

    private init() {
        recorder.requestAuthorization()
        configuration = transfer.lastRecordingConfiguration()
        transfer.onConfiguration = { [weak self] in self?.configuration = $0 }
        transfer.onCommand = { [weak self] command in
            guard let self else { return }
            if command == "start", !isRecording { start() }
            if command == "stop", isRecording { stop() }
        }
        recorder.onHeartRate = { [weak self] value in
            guard let self else { return }
            heartRate = value
            // At most every 5 s and only if it changes.
            let bpm = Int(value.rounded())
            if isRecording, bpm != sentHeartRate, Date().timeIntervalSince(sentHeartRateAt) >= 5 {
                sentHeartRate = bpm
                sentHeartRateAt = Date()
                transfer.publishLive(LiveKey.heartRate, bpm > 0 ? bpm : nil)
            }
        }
        transfer.onProgress = { [weak self] progress in
            guard let self else { return }
            if progress > 0 || isSending { isSending = true }
            sendProgress = progress
            let step = (progress * 20).rounded(.down) / 20   // 5% steps.
            if step != sentSendProgress {
                sentSendProgress = step
                transfer.publishLive(LiveKey.sendProgress, step)
            }
        }
        transfer.onQueued = { [weak self] in
            // watchOS delivers it later, the Watch is free again.
            guard let self else { return }
            isSending = false
            statusMessage = "Queued, sends when iPhone is near"
        }
        transfer.onFinished = { [weak self] error in
            guard let self else { return }
            isSending = false
            sentSendProgress = -1
            statusMessage = error == nil
                ? "Ready"
                : "Not sent, will retry when iPhone is near"
            if error == nil {
                justSent = true
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    self?.justSent = false
                }
            }
        }
        // WCSession needs a moment to activate.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !isRecording, !isSending else { return }
            transfer.publishState("idle")
        }
    }

    // MARK: - Recording

    func toggle() { isRecording ? stop() : start() }

    private func start() {
        guard configuration != nil else {
            statusMessage = "Choose track and car on iPhone first"
            return
        }
        do {
            activeRecordingConfiguration = configuration
            try recorder.start(steerRatio: configuration?.steerRatio ?? RecordingConfiguration.referenceSteerRatio)
            elapsed = 0
            driveStart = nil
            heartRate = 0
            sentHeartRate = 0
            sentHeartRateAt = .distantPast
            justSent = false
            isRecording = true
            let started = Date()
            startDate = started
            statusMessage = "Recording…"
            transfer.publishState("recording", since: started)
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in
                    guard let started = self.driveStart ?? self.startDate else { return }
                    self.elapsed = Date().timeIntervalSince(started)
                }
            }
            calibrationTask = Task { [weak self] in await self?.calibrate() }
        } catch {
            statusMessage = "Sensors unavailable"
        }
    }

    /// Countdown, then straight, right and left.
    ///
    /// Each pose ends after `holdSeconds` with the wrist still, any movement restarts it.
    /// The progress is sent to the iPhone in quarters, to avoid too many messages.
    private func calibrate() async {
        let device = WKInterfaceDevice.current()
        transfer.publishCalibration("countdown")
        for value in stride(from: Calibration.countdown, through: 1, by: -1) {
            countdown = value
            device.play(.click)
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
        }
        countdown = nil
        for step in CalibrationStep.allCases {
            calibrationStep = step
            holdProgress = 0
            sentHold = -1
            recorder.setCalibrationPhase(step.rawValue)
            transfer.publishCalibration(step.stateName)
            device.play(.directionUp)
            let begin = Date()
            // A quarter turn counts only after the wrist has moved,
            // otherwise the previous pose would be accepted.
            var moved = step == .straight
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                let waited = Date().timeIntervalSince(begin)
                let still = recorder.secondsStill()
                if waited > 0.4 && still < 0.3 { moved = true }
                let minimum = step == .straight ? 0 : Calibration.turnSeconds
                holdProgress = !moved || waited < minimum ? 0 : min(still / Calibration.holdSeconds, 1)
                let quarter = (holdProgress * 4).rounded(.down) / 4
                if quarter != sentHold {
                    sentHold = quarter
                    transfer.publishLive(LiveKey.holdProgress, quarter)
                }
                if holdProgress >= 1 || waited >= Calibration.timeoutSeconds { break }
            }
            if Task.isCancelled { return }
        }
        recorder.setCalibrationPhase(0)
        calibrationStep = nil
        driveStart = Date()
        elapsed = 0
        transfer.publishLive(LiveKey.holdProgress, nil)
        transfer.publishCalibration("")
        device.play(.success)
    }

    /// Also interrupts a calibration in progress.
    private func stop() {
        calibrationTask?.cancel()
        calibrationTask = nil
        countdown = nil
        calibrationStep = nil
        timer?.invalidate()
        isRecording = false
        do {
            let url = try recorder.stopAndWriteCSV()
            transfer.publishState("sending")
            if let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber {
                transfer.publishLive(LiveKey.fileMegabytes, bytes.doubleValue / 1_000_000)
            }
            transfer.sendSession(fileURL: url, configuration: activeRecordingConfiguration,
                                 recordedAt: startDate ?? Date())
            activeRecordingConfiguration = nil
            startDate = nil
            isSending = true
            sendProgress = 0
            statusMessage = "Sending to iPhone…"
            // After 20 s without a transfer it is considered queued.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(20))
                guard let self, isSending, sendProgress == 0 else { return }
                transfer.onQueued?()
            }
        } catch {
            statusMessage = "Couldn't save"
            transfer.publishState("idle")
        }
    }

    // MARK: - UI text

    var displayedConfiguration: RecordingConfiguration? {
        isRecording ? activeRecordingConfiguration : configuration
    }

    var elapsedText: String {
        String(format: "%02d:%02d", Int(elapsed) / 60, Int(elapsed) % 60)
    }

    var hasStatusToShow: Bool { !isRecording && !isSending && statusMessage != "Ready" }

    var hasHeartRate: Bool { heartRate > 0 }
    /// After 30 s without a heart rate it stops showing "measuring…"
    var heartRateUnavailable: Bool { !hasHeartRate && elapsed >= 30 }
    var heartRateText: String {
        if hasHeartRate { return "\(Int(heartRate)) bpm" }
        return heartRateUnavailable ? "unavailable" : "measuring…"
    }
}

import Foundation
import HealthKit
import WatchConnectivity

/// iPhone side of WatchConnectivity, sends setup and commands and receives state and CSV files.
///
/// CSV files end up in Incoming, which acts as a queue and survives the app being closed.
/// The delegate runs on the WCSession queue and hops to the main actor, except `RecordingInbox` which has its own lock.
@MainActor
final class WatchReceiver: NSObject, WCSessionDelegate {
    static let shared = WatchReceiver()

    var onSessionFile: ((URL) -> Void)?
    var onError: ((String) -> Void)?
    /// Watch state ("idle", "recording", "sending") and since when it has been in that state.
    var onWatchState: ((String, Date?) -> Void)?
    /// Calibration phase, "countdown", "straight", "right" or "left". Empty while driving.
    var onCalibration: ((String) -> Void)?
    var onLive: ((WatchLiveValues) -> Void)?

    private let healthStore = HKHealthStore()
    private var configuration: RecordingConfiguration?
    /// Command not delivered yet, expires after 14 s.
    private var pendingCommand: [String: Any]?
    private nonisolated let inbox = RecordingInbox(
        directory: FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
            .appendingPathComponent("Incoming", isDirectory: true)
    )

    private override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: - State read at launch

    /// CSV files received and not analyzed yet, including those from previous launches.
    func pendingFiles() -> [URL] { inbox.pendingFiles() }
    func metadata(for csv: URL) -> RecordingMetadata? { inbox.metadata(for: csv) }
    func removeMetadata(for csv: URL) { inbox.removeMetadata(for: csv) }

    /// Last known state, needed at launch.
    func lastWatchState() -> (state: String, since: Date?) {
        Self.watchState(from: WCSession.default.receivedApplicationContext)
    }

    func lastCalibration() -> String {
        WCSession.default.receivedApplicationContext["calibration"] as? String ?? ""
    }

    func lastLiveValues() -> WatchLiveValues {
        WatchLiveValues(payload: WCSession.default.receivedApplicationContext)
    }

    // MARK: - Setup and commands

    /// The Watch keeps the setup with the highest `updatedAt`, so the order of arrival doesn't matter.
    func updateRecordingConfiguration(track: String, car: String, category: String, steerRatio: Int,
                                      lastScore: Int? = nil, setupName: String = "", setupNotes: String = "") {
        configuration = RecordingConfiguration(track: track, car: car,
                                                category: category,
                                                steerRatio: steerRatio,
                                                lastScore: lastScore,
                                                setupName: setupName,
                                                setupNotes: setupNotes,
                                                updatedAt: Date().timeIntervalSince1970)
        pushRecordingConfiguration()
    }

    private func pushRecordingConfiguration() {
        guard let configuration,
              WCSession.default.activationState == .activated else { return }
        var payload = configuration.payload
        payload["event"] = "recordingConfiguration"
        try? WCSession.default.updateApplicationContext(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    /// Also wakes the Watch app if it is closed.
    func startRecording() {
        sendCommand("start")
        guard !WCSession.default.isReachable else { return }

        // HealthKit only wakes the Watch app, recording starts with the command.
        let workout = HKWorkoutConfiguration()
        workout.activityType = .other
        workout.locationType = .indoor
        healthStore.startWatchApp(with: workout) { _, _ in }
    }

    func stopRecording() { sendCommand("stop") }

    private func sendCommand(_ command: String) {
        var payload = configuration?.payload ?? [:]
        payload["command"] = command
        payload["sentAt"] = Date().timeIntervalSince1970
        pendingCommand = payload
        sendPendingCommand()
    }

    /// Called when the session activates or the Watch becomes reachable again.
    private func sendPendingCommand() {
        guard WCSession.default.activationState == .activated,
              let payload = pendingCommand else { return }
        let sentAt = payload["sentAt"] as? Double ?? 0
        // An old command must not start a recording by surprise.
        guard Date().timeIntervalSince1970 - sentAt <= 14 else {
            pendingCommand = nil
            return
        }

        // No single channel is reliable, so all three are used. The Watch drops duplicates by timestamp.
        try? WCSession.default.updateApplicationContext(payload)
        WCSession.default.transferUserInfo(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
        pendingCommand = nil
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        do {
            // WCSession deletes the file when this method returns, so it is moved here,
            // without hopping to the main actor.
            let url = try inbox.receive(file: file.fileURL,
                                        metadata: RecordingMetadata(metadata: file.metadata))
            Task { @MainActor in onSessionFile?(url) }
        } catch {
            Task { @MainActor in
                onError?("Couldn't receive the session. Send it again from the Watch app.")
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        switch message["event"] as? String {
        case "watchState":
            receiveWatchState(message)
        case "requestRecordingConfiguration":
            Task { @MainActor in pushRecordingConfiguration() }
        default:
            break
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext context: [String: Any]) {
        receiveWatchState(context)
    }

    private nonisolated func receiveWatchState(_ payload: [String: Any]) {
        let state = Self.watchState(from: payload)
        let calibration = payload["calibration"] as? String ?? ""
        let live = WatchLiveValues(payload: payload)
        Task { @MainActor in
            onWatchState?(state.state, state.since)
            onCalibration?(calibration)
            onLive?(live)
        }
    }

    private nonisolated static func watchState(
        from payload: [String: Any]
    ) -> (state: String, since: Date?) {
        (payload["state"] as? String ?? "unknown",
         (payload["since"] as? Double).map { Date(timeIntervalSince1970: $0) })
    }

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in
            pushRecordingConfiguration()
            sendPendingCommand()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in
            pushRecordingConfiguration()
            sendPendingCommand()
        }
    }

    // The user switched to another Watch.
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

// MARK: - Inbox

/// Incoming folder, with a lock because both the WCSession queue and the main actor use it.
///
/// The .metadata.json is written before the CSV, so a queued CSV always has its metadata.
private final class RecordingInbox: @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory,
                                                 withIntermediateDirectories: true)
    }

    func pendingFiles() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return ((try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []).filter { $0.pathExtension == "csv" }
    }

    func metadata(for csv: URL) -> RecordingMetadata? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: metadataURL(for: csv)) else { return nil }
        return try? JSONDecoder().decode(RecordingMetadata.self, from: data)
    }

    func removeMetadata(for csv: URL) {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: metadataURL(for: csv))
    }

    /// Saves the received CSV in Incoming together with its metadata.
    ///
    /// If the file is already there it is left as is.
    /// - Returns: URL of the CSV in Incoming.
    func receive(file: URL, metadata: RecordingMetadata) throws -> URL {
        lock.lock()
        defer { lock.unlock() }

        let files = FileManager.default
        let destination = directory.appendingPathComponent(file.lastPathComponent)
        let sidecar = metadataURL(for: destination)
        if files.fileExists(atPath: destination.path) {
            // watchOS can deliver the same file twice, and the first copy may be under analysis.
            if !files.fileExists(atPath: sidecar.path),
               let data = try? JSONEncoder().encode(metadata) {
                try? data.write(to: sidecar, options: .atomic)
            }
            return destination
        }

        do {
            try JSONEncoder().encode(metadata).write(to: sidecar, options: .atomic)
            do {
                try files.moveItem(at: file, to: destination)
            } catch {
                try files.copyItem(at: file, to: destination)
            }
            return destination
        } catch {
            // Don't leave metadata without its CSV.
            if !files.fileExists(atPath: destination.path) {
                try? files.removeItem(at: sidecar)
            }
            throw error
        }
    }

    private func metadataURL(for csv: URL) -> URL {
        csv.appendingPathExtension("metadata.json")
    }
}

/// Live values from the Watch, nil when it isn't sending them.
struct WatchLiveValues: Equatable, Sendable {
    var holdProgress: Double?
    var heartRate: Int?
    var sendProgress: Double?
    var fileMegabytes: Double?

    init(payload: [String: Any]) {
        holdProgress = (payload[LiveKey.holdProgress] as? NSNumber)?.doubleValue
        heartRate = (payload[LiveKey.heartRate] as? NSNumber)?.intValue
        sendProgress = (payload[LiveKey.sendProgress] as? NSNumber)?.doubleValue
        fileMegabytes = (payload[LiveKey.fileMegabytes] as? NSNumber)?.doubleValue
    }
}

import Foundation
import WatchConnectivity

/// Watch side of WatchConnectivity, receives setup and commands and sends state and CSV files.
///
/// The state goes through both `updateApplicationContext` (kept even if the iPhone app is closed) and `sendMessage` (immediate, if the iPhone is reachable).
/// CSV files go through Outbox in Documents and are deleted only when watchOS confirms delivery, so they aren't lost if the app closes.
/// The delegate runs on the WCSession queue, hence the `nonisolated`.
@MainActor
final class PhoneTransfer: NSObject, WCSessionDelegate {
    static let shared = PhoneTransfer()

    /// 0-1, transfer progress.
    var onProgress: ((Double) -> Void)?
    /// Called when no transfers are left, nil if everything went well.
    var onFinished: ((Error?) -> Void)?
    /// The iPhone is not reachable, watchOS will send the file later.
    var onQueued: (() -> Void)?
    /// Command from the iPhone, "start" or "stop".
    var onCommand: ((String) -> Void)?
    var onConfiguration: ((RecordingConfiguration) -> Void)?

    private var lastState: (name: String, since: Date) = ("idle", Date())
    private var calibrationStep = ""
    private var live: [String: Any] = [:]
    /// `sentAt` of the last command, which can arrive through several channels.
    private var lastCommandAt: Double = 0
    private var progressObservation: NSKeyValueObservation?
    private var transferBatchError: Error?
    private let outbox: URL

    private override init() {
        outbox = FileManager.default.urls(for: .documentDirectory,
                                          in: .userDomainMask)[0]
            .appendingPathComponent("Outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: outbox,
                                                 withIntermediateDirectories: true)
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: - Setup

    /// Between the saved one and the application context, the highest `updatedAt` wins.
    func lastRecordingConfiguration() -> RecordingConfiguration? {
        let persisted = savedConfiguration()
        guard let received = RecordingConfiguration(
            payload: WCSession.default.receivedApplicationContext
        ) else { return persisted }
        if let persisted, received.updatedAt <= persisted.updatedAt { return persisted }
        persist(received)
        return received
    }

    /// Copy in UserDefaults, because the application context is overwritten on every send.
    private func savedConfiguration() -> RecordingConfiguration? {
        let defaults = UserDefaults.standard
        guard let track = defaults.string(forKey: "recordingTrack"),
              let car = defaults.string(forKey: "recordingCar"),
              defaults.object(forKey: "recordingConfigurationUpdatedAt") != nil else { return nil }
        return RecordingConfiguration(
            track: track, car: car,
            category: defaults.string(forKey: "recordingCategory") ?? "",
            steerRatio: defaults.object(forKey: "recordingSteerRatio") as? Int ?? RecordingConfiguration.referenceSteerRatio,
            lastScore: defaults.object(forKey: "recordingLastScore") as? Int,
            setupName: defaults.string(forKey: "recordingSetupName") ?? "",
            setupNotes: defaults.string(forKey: "recordingSetupNotes") ?? "",
            updatedAt: defaults.double(forKey: "recordingConfigurationUpdatedAt")
        )
    }

    private func persist(_ configuration: RecordingConfiguration) {
        let defaults = UserDefaults.standard
        defaults.set(configuration.track, forKey: "recordingTrack")
        defaults.set(configuration.car, forKey: "recordingCar")
        defaults.set(configuration.category, forKey: "recordingCategory")
        defaults.set(configuration.steerRatio, forKey: "recordingSteerRatio")
        defaults.set(configuration.setupName, forKey: "recordingSetupName")
        defaults.set(configuration.setupNotes, forKey: "recordingSetupNotes")
        if let score = configuration.lastScore {
            defaults.set(score, forKey: "recordingLastScore")
        } else {
            defaults.removeObject(forKey: "recordingLastScore")
        }
        defaults.set(configuration.updatedAt, forKey: "recordingConfigurationUpdatedAt")
    }

    private func acceptConfiguration(_ configuration: RecordingConfiguration) {
        if let current = savedConfiguration(),
           configuration.updatedAt <= current.updatedAt { return }
        persist(configuration)
        onConfiguration?(configuration)
    }

    private func requestRecordingConfiguration() {
        guard WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["event": "requestRecordingConfiguration"],
                                      replyHandler: nil, errorHandler: nil)
    }

    // MARK: - State sent to the iPhone

    /// Publishes the recording state to the iPhone.
    ///
    /// When the state changes the old live values are removed.
    /// - Parameter state: "idle", "recording" or "sending".
    func publishState(_ state: String, since: Date = Date()) {
        lastState = (state, since)
        if state != "recording" {
            calibrationStep = ""
            live[LiveKey.holdProgress] = nil
            live[LiveKey.heartRate] = nil
        }
        if state != "sending" {
            live[LiveKey.sendProgress] = nil
            live[LiveKey.fileMegabytes] = nil
        }
        pushState()
    }

    /// A live value (keys in `LiveKey`), nil removes it.
    func publishLive(_ key: String, _ value: Any?) {
        live[key] = value
        pushState()
    }

    /// Calibration is part of the recording, so the state stays recording.
    func publishCalibration(_ step: String) {
        calibrationStep = step
        pushState()
    }

    /// The whole state is always sent, messages can get lost.
    private func pushState() {
        var payload: [String: Any] = ["state": lastState.name,
                                       "since": lastState.since.timeIntervalSince1970,
                                       "calibration": calibrationStep]
        payload.merge(live) { _, new in new }
        // A failure is fine, the next push replaces it.
        try? WCSession.default.updateApplicationContext(payload)
        if WCSession.default.isReachable {
            var message = payload
            message["event"] = "watchState"
            WCSession.default.sendMessage(message, replyHandler: nil, errorHandler: nil)
        }
    }

    // MARK: - File transfer

    /// Moves the CSV to Outbox with its metadata and queues it.
    func sendSession(fileURL: URL, configuration: RecordingConfiguration?, recordedAt: Date) {
        let files = FileManager.default
        let destination = outbox.appendingPathComponent(fileURL.lastPathComponent)
        let metadata = RecordingMetadata(recordedAt: recordedAt.timeIntervalSince1970,
                                          track: configuration?.track, car: configuration?.car,
                                          setupName: configuration?.setupName, setupNotes: configuration?.setupNotes)
        // Already in Outbox when it is being resent.
        if files.fileExists(atPath: destination.path) {
            enqueue(destination)
            return
        }

        do {
            // Metadata first, so a CSV in Outbox always has its setup.
            try JSONEncoder().encode(metadata).write(to: metadataURL(for: destination),
                                                      options: .atomic)
            do {
                try files.moveItem(at: fileURL, to: destination)
            } catch {
                try files.copyItem(at: fileURL, to: destination)
            }
            enqueue(destination, metadata: metadata)
        } catch {
            if !files.fileExists(atPath: destination.path) {
                try? files.removeItem(at: metadataURL(for: destination))
            }
            // Saving to Outbox failed, try to send it anyway.
            enqueue(fileURL, metadata: metadata)
        }
    }

    /// URL of the metadata next to the CSV, `session_x.csv` → `session_x.csv.metadata.json`.
    private func metadataURL(for csv: URL) -> URL {
        csv.appendingPathExtension("metadata.json")
    }

    private func loadMetadata(for csv: URL) -> RecordingMetadata? {
        guard let data = try? Data(contentsOf: metadataURL(for: csv)) else { return nil }
        guard let metadata = try? JSONDecoder().decode(RecordingMetadata.self, from: data),
              metadata.recordedAt != nil else { return nil }
        return metadata
    }

    /// From here watchOS delivers it, even with the app closed.
    private func enqueue(_ url: URL, metadata: RecordingMetadata? = nil) {
        if lastState.name != "recording" { publishState("sending") }
        guard WCSession.default.activationState == .activated else {
            // The file stays in Outbox until the session is active.
            Task { @MainActor in onQueued?() }
            return
        }

        // The metadata was lost, the time of sending is the best guess left.
        let metadata = metadata ?? loadMetadata(for: url) ?? RecordingMetadata(
            recordedAt: Date().timeIntervalSince1970, track: nil, car: nil
        )
        let transfer = WCSession.default.transferFile(url, metadata: metadata.payload)
        // Only the last transfer drives the progress bar.
        progressObservation = transfer.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            guard let self else { return }
            let fraction = progress.fractionCompleted
            Task { @MainActor in self.onProgress?(fraction) }
        }
        Task { @MainActor in
            onProgress?(0)
            if !WCSession.default.isReachable { onQueued?() }
        }
    }

    /// Queues again the CSV files in Outbox that watchOS isn't already sending.
    private func resendPending() {
        let queued = Set(WCSession.default.outstandingFileTransfers.map {
            $0.file.fileURL.lastPathComponent
        })
        let waiting = (try? FileManager.default.contentsOfDirectory(
            at: outbox, includingPropertiesForKeys: nil
        )) ?? []
        for file in waiting where file.pathExtension.lowercased() == "csv"
            && !queued.contains(file.lastPathComponent) {
            enqueue(file)
        }
    }

    private func finish(_ transfer: WCSessionFileTransfer, error: Error?) {
        let url = transfer.file.fileURL
        if error == nil {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: metadataURL(for: url))
        } else {
            transferBatchError = error
        }

        // Report the end only when no other files are left.
        if WCSession.default.outstandingFileTransfers.isEmpty {
            let batchError = transferBatchError ?? error
            transferBatchError = nil
            if lastState.name == "recording" { pushState() }
            else { publishState("idle") }
            onFinished?(batchError)
        } else if lastState.name == "recording" {
            pushState()
        } else {
            publishState("sending")
        }
    }

    // MARK: - Messages from the iPhone

    /// Everything that arrives from the iPhone goes through here.
    ///
    /// A command counts once (`sentAt` must increase) and only if recent, otherwise a start left in the application context would run again at every launch.
    private nonisolated func receive(_ payload: [String: Any]) {
        let configuration = RecordingConfiguration(payload: payload)
        let command = payload["command"] as? String
        let sentAt = payload["sentAt"] as? Double
        let receivedAt = Date().timeIntervalSince1970
        Task { @MainActor in
            if let configuration { acceptConfiguration(configuration) }
            guard let command, let sentAt, sentAt > lastCommandAt else { return }
            lastCommandAt = sentAt
            let age = receivedAt - sentAt
            // The two clocks can be slightly apart, hence the -5.
            guard age >= -5, age <= 14 else { return }

            // The command carries the setup.
            if let configuration {
                if let current = savedConfiguration() {
                    if configuration.updatedAt > current.updatedAt { persist(configuration) }
                } else {
                    persist(configuration)
                }
                onConfiguration?(configuration)
            }
            onCommand?(command)
        }
    }

    func processReceivedApplicationContextNow() {
        receive(WCSession.default.receivedApplicationContext)
    }

    // MARK: - WCSessionDelegate

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        let context = session.receivedApplicationContext
        Task { @MainActor in
            pushState()
            receive(context)
            requestRecordingConfiguration()
            // Some files may have been delivered while the app was closed.
            try? await Task.sleep(for: .seconds(3))
            resendPending()
        }
    }

    nonisolated func session(_ session: WCSession,
                             didFinish transfer: WCSessionFileTransfer, error: Error?) {
        Task { @MainActor in finish(transfer, error: error) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo)
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext context: [String: Any]) {
        receive(context)
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else {
            // Out of range, the transfer resumes by itself.
            Task { @MainActor in
                if !WCSession.default.outstandingFileTransfers.isEmpty { onQueued?() }
            }
            return
        }
        Task { @MainActor in
            pushState()
            requestRecordingConfiguration()
            resendPending()
        }
    }
}

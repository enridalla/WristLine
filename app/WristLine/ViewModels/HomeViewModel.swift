import Foundation
import Observation

/// Home state and import of the recordings.
///
/// Track, car and setup go to the Watch on every change. Received CSV files are analyzed one at a time outside the main actor.
/// The Watch decides the recording state, the iPhone sends commands and shows `pending` until they are confirmed.
@MainActor
@Observable
final class HomeViewModel {
    var sessions: [DrivingSession] { SessionStore.shared.sessions }
    private(set) var isAnalyzing = false
    var errorMessage: String?

    // MARK: - Internal state

    /// CSV files waiting to be analyzed, in order of arrival.
    private var queuedFiles: [URL] = []
    private var currentFile: URL?
    private var worker: Task<Void, Never>?
    private let watch = WatchReceiver.shared
    /// Tracks with a template in the model.
    private let trainedCircuitKeys: Set<String>

    // MARK: - Live recording

    /// Watch state, "idle", "recording", "sending" or "unknown" before the first state arrives.
    private(set) var watchState = "unknown"
    var isWatchRecording: Bool { watchState == "recording" }
    /// The timer shows the driving time, counted from the end of the calibration.
    private(set) var recordingSince: Date?
    private(set) var driveSince: Date?
    /// Current pose, "straight", "right" or "left". Empty while driving.
    private(set) var calibrationStep = ""

    var showsLiveRecording = false
    private(set) var justAnalyzedID: UUID?
    private(set) var showsAnalyzedToast = false
    private(set) var live = WatchLiveValues(payload: [:])
    /// 3, 2, 1 before the poses.
    private(set) var countdown: Int?
    private var countdownTask: Task<Void, Never>?
    private(set) var analysisProgress = SessionAnalysisPipeline.Progress()

    /// Stage of the recording screen.
    var liveStage: LiveStage {
        if pending == .starting && !isWatchRecording { return .starting }
        if isWatchRecording && pending != .stopping {
            switch calibrationStep {
            case "countdown": return .starting
            case "straight", "right", "left": return .calibrating
            default: return .recording
            }
        }
        if watchState == "sending" || pending == .stopping { return .receiving }
        if isAnalyzing { return .analyzing }
        return .done
    }
    enum LiveStage { case starting, calibrating, recording, receiving, analyzing, done }

    /// 1 straight, 2 right, 3 left, 0 outside the calibration.
    var calibrationIndex: Int {
        switch calibrationStep {
        case "straight": 1
        case "right": 2
        case "left": 3
        default: 0
        }
    }

    // MARK: - Setup

    enum SetupTab: Hashable { case track, car, setup }
    var setupTab: SetupTab = .track
    var showsSetup = false

    func openSetup(_ tab: SetupTab) {
        setupTab = tab
        showsSetup = true
    }

    /// Score of the last session on the track, to send to the Watch.
    var lastScoreForSelectedTrack: Int? {
        let latest = sessions.filter { $0.track == selectedTrack && $0.cleanPercent != nil }
            .max { $0.date < $1.date }
        return latest?.cleanPercent.map { Int($0.rounded()) }
    }

    /// Command sent to the Watch and not yet confirmed by its state.
    enum PendingCommand { case starting, stopping }
    enum RecordButton { case idle, starting, recording, stopping }
    private(set) var pending: PendingCommand?
    private var pendingTimeout: Task<Void, Never>?

    var recordButton: RecordButton {
        switch pending {
        case .starting: return .starting
        case .stopping: return .stopping
        case nil: return isWatchRecording ? .recording : .idle
        }
    }

    let trackOptions = ACCContent.tracks
    let carOptions = ACCContent.cars
    let carCategories = ACCContent.categories

    /// Steering ratio of the ACC setup.
    var steerRatio: Int = {
        let saved = UserDefaults.standard.integer(forKey: "WristLine.steerRatio")
        return RecordingConfiguration.steerRatioRange.contains(saved) ? saved : RecordingConfiguration.referenceSteerRatio
    }() {
        didSet {
            guard steerRatio != oldValue else { return }
            UserDefaults.standard.set(steerRatio, forKey: "WristLine.steerRatio")
            syncRecordingConfiguration()
        }
    }

    /// Setup name and notes, saved in UserDefaults for each car.
    var setupName = "" { didSet { UserDefaults.standard.set(setupName, forKey: setupKey("name")) } }
    var setupNotes = "" { didSet { UserDefaults.standard.set(setupNotes, forKey: setupKey("notes")) } }

    private func setupKey(_ field: String) -> String { "WristLine.setup.\(field).\(selectedCar)" }

    private func loadSetup() {
        setupName = UserDefaults.standard.string(forKey: setupKey("name")) ?? ""
        setupNotes = UserDefaults.standard.string(forKey: setupKey("notes")) ?? ""
    }

    /// Name and notes are sent to the Watch when the sheet closes, not on every keystroke.
    func setupSheetClosed() { syncRecordingConfiguration() }

    var selectedCarCategory = "GT3"

    var selectedCar = UserDefaults.standard.string(forKey: "WristLine.selectedCar") ?? ACCContent.defaultCar.name {
        didSet {
            guard selectedCar != oldValue else { return }
            UserDefaults.standard.set(selectedCar, forKey: "WristLine.selectedCar")
            loadSetup()
            syncRecordingConfiguration()
        }
    }
    var selectedTrack = UserDefaults.standard.string(forKey: "WristLine.selectedTrack") ?? "Monza" {
        didSet {
            guard selectedTrack != oldValue else { return }
            UserDefaults.standard.set(selectedTrack, forKey: "WristLine.selectedTrack")
            syncRecordingConfiguration()
        }
    }

    var selectedCarInfo: ACCCar { ACCContent.car(named: selectedCar) ?? ACCContent.defaultCar }
    var selectedTrackInfo: ACCTrack { ACCContent.track(named: selectedTrack) ?? ACCContent.tracks[0] }
    /// Without a map there is no corner analysis.
    var trackMapAvailable: Bool { trainedCircuitKeys.contains(selectedTrackInfo.modelKey) }
    func hasMap(_ track: ACCTrack) -> Bool { trainedCircuitKeys.contains(track.modelKey) }
    /// The model is validated on GT3 only.
    var selectedClassWasValidated: Bool { selectedCarInfo.category == "GT3" }

    init() {
        if let model = try? WristLineModel.loadBundled() {
            trainedCircuitKeys = model.mappedCircuitKeys
        } else {
            trainedCircuitKeys = []
        }
        if ACCContent.track(named: selectedTrack) == nil { selectedTrack = "Monza" }
        if ACCContent.car(named: selectedCar) == nil { selectedCar = ACCContent.defaultCar.name }
        selectedCarCategory = selectedCarInfo.category
        loadSetup()

        watch.onSessionFile = { [weak self] in self?.enqueue($0) }
        watch.onError = { [weak self] in self?.errorMessage = $0 }
        watch.onWatchState = { [weak self] state, since in
            self?.receiveWatchState(state, since: since)
        }
        watch.onCalibration = { [weak self] in self?.receiveCalibration($0) }
        watch.onLive = { [weak self] in self?.live = $0 }
        live = watch.lastLiveValues()
        let last = watch.lastWatchState()
        receiveWatchState(last.state, since: last.since)
        calibrationStep = watch.lastCalibration()
        // Files may have arrived while the app was closed.
        watch.pendingFiles().forEach(enqueue)
        syncRecordingConfiguration()
    }

    /// Sessions by day, most recent first.
    var sessionsByDay: [(day: String, sessions: [DrivingSession])] {
        var groups: [(day: String, sessions: [DrivingSession])] = []
        for session in sessions {
            let day = WLFormat.day(session.date)
            if groups.last?.day == day {
                groups[groups.count - 1].sessions.append(session)
            } else {
                groups.append((day, [session]))
            }
        }
        return groups
    }

    func session(id: UUID) -> DrivingSession? {
        sessions.first { $0.id == id }
    }

    // MARK: - Track and car

    func selectCar(_ car: ACCCar) {
        selectedCar = car.name
        selectedCarCategory = car.category
    }

    func selectTrack(_ track: ACCTrack) {
        selectedTrack = track.name
    }

    /// Tracks with corner analysis first, then the others.
    var tracksWithAnalysis: [ACCTrack] { trackOptions.filter(hasMap).sorted { $0.name < $1.name } }
    var tracksWithoutAnalysis: [ACCTrack] { trackOptions.filter { !hasMap($0) }.sorted { $0.name < $1.name } }

    /// Cars already used, most recent first.
    var usedCars: [ACCCar] {
        var names: [String] = []
        for session in sessions.sorted(by: { $0.date > $1.date }) where !names.contains(session.car) {
            names.append(session.car)
        }
        return names.compactMap(ACCContent.car(named:))
    }

    func cars(in category: String) -> [ACCCar] {
        let used = usedCars.filter { $0.category == category }
        return used + allCarsByBrand.filter { $0.category == category && !used.contains($0) }
    }

    var orderedTracks: [ACCTrack] { tracksWithAnalysis + tracksWithoutAnalysis }

    var allCarsByBrand: [ACCCar] {
        carOptions.sorted { ($0.brand, $0.model, $0.year) < ($1.brand, $1.model, $1.year) }
    }

    /// Search that ignores case and accents (nurburgring finds Nürburgring).
    static func matches(_ text: String, _ query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Reads the Watch state and the received files again. With a pending command the state is left alone.
    func refresh() {
        if pending == nil {
            let last = watch.lastWatchState()
            receiveWatchState(last.state, since: last.since)
        }
        watch.pendingFiles().forEach(enqueue)
    }

    /// Closes only once the session has been analyzed.
    func closeLiveRecording() {
        showsLiveRecording = false
    }

    /// If the Watch can't send the file, go back to Home, the file stays queued on the Watch.
    func receivingStalled() {
        showsLiveRecording = false
        errorMessage = "The file is still on the Watch. It will arrive and be analyzed automatically when the iPhone is near."
    }

    /// The countdown runs locally, the Watch only sends its start.
    private func receiveCalibration(_ step: String) {
        guard step != calibrationStep else { return }
        // The calibration has just ended, driving time starts here.
        if step.isEmpty && !calibrationStep.isEmpty && isWatchRecording { driveSince = Date() }
        calibrationStep = step
        countdownTask?.cancel()
        guard step == "countdown" else {
            countdown = nil
            return
        }
        countdownTask = Task {
            for value in stride(from: 3, through: 1, by: -1) {
                countdown = value
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
        }
    }

    /// Closes the toast, the session stays marked as new.
    func dismissJustAnalyzed() { showsAnalyzedToast = false }

    /// While the start is still pending the button stops.
    func toggleWatchRecording() {
        errorMessage = nil
        let shouldStop = pending == .starting || (pending == nil && isWatchRecording)
        let command: PendingCommand = shouldStop ? .stopping : .starting
        if shouldStop {
            pending = command
            watch.stopRecording()
        } else {
            // The command carries the setup, so it has to be current.
            syncRecordingConfiguration()
            pending = command
            receiveCalibration("")
            live = WatchLiveValues(payload: [:])
            justAnalyzedID = nil
            showsAnalyzedToast = false
            showsLiveRecording = true
            watch.startRecording()
        }
        armTimeout(command)
    }

    func loadDemoSessions() {
        guard let demo = try? DemoSessions.load(), SessionStore.shared.add(demo) else {
            errorMessage = "Couldn't load the demo sessions."
            return
        }
    }

    func delete(_ session: DrivingSession) {
        if !SessionStore.shared.delete(id: session.id) {
            errorMessage = "Couldn't update the session list."
        }
    }

    // MARK: - Watch

    private func syncRecordingConfiguration() {
        watch.updateRecordingConfiguration(
            track: selectedTrack, car: selectedCar, category: selectedCarInfo.category, steerRatio: steerRatio,
            lastScore: lastScoreForSelectedTrack,
            setupName: setupName.trimmingCharacters(in: .whitespacesAndNewlines),
            setupNotes: setupNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func receiveWatchState(_ state: String, since: Date? = nil) {
        // Follow a recording started from the Watch, but not at launch,
        // when the previous state is still unknown.
        if state == "recording" && watchState != "recording" && watchState != "unknown" { showsLiveRecording = true }
        if state == "recording" {
            recordingSince = since ?? recordingSince ?? Date()
        } else {
            recordingSince = nil
            driveSince = nil
        }
        if state != "recording" { receiveCalibration("") }
        watchState = state
        if (pending == .starting && state == "recording") ||
            (pending == .stopping && state != "recording") {
            pendingTimeout?.cancel()
            pending = nil
        }
    }

    /// After 15 s without confirmation, clear the pending command and show the error.
    private func armTimeout(_ action: PendingCommand) {
        pendingTimeout?.cancel()
        pendingTimeout = Task {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, pending == action else { return }
            pending = nil
            if action == .starting { showsLiveRecording = false }
            errorMessage = action == .starting
                ? "Couldn't start recording. Check that the Watch is on your wrist and unlocked, or start from there."
                : "Couldn't stop recording from here. Stop it on the Watch."
        }
    }

    // MARK: - Analysis

    /// The same file can arrive more than once, from the callback and from refresh.
    private func enqueue(_ file: URL) {
        guard file != currentFile, !queuedFiles.contains(file) else { return }
        queuedFiles.append(file)
        guard worker == nil else { return }
        isAnalyzing = true
        worker = Task { await consumeFiles() }
    }

    /// One file at a time, computation on a detached task, state and saving on the main actor.
    private func consumeFiles() async {
        defer {
            currentFile = nil
            isAnalyzing = false
            worker = nil
        }

        while !queuedFiles.isEmpty {
            let file = queuedFiles.removeFirst()
            currentFile = file

            if SessionStore.shared.contains(sourceFileName: file.lastPathComponent) {
                acknowledge(file)
                continue
            }

            // A file can arrive late, so use the setup it was recorded with.
            let metadata = watch.metadata(for: file)
            let car = metadata?.car.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown"
            let track = metadata?.track.flatMap { $0.isEmpty ? nil : $0 } ?? "Generic"
            let recordedAt = metadata?.recordedAt.map(Date.init(timeIntervalSince1970:))

            analysisProgress = SessionAnalysisPipeline.Progress()
            let report: SessionAnalysisPipeline.ProgressHandler = { [weak self] progress in
                Task { @MainActor [weak self] in self?.analysisProgress = progress }
            }
            do {
                var session = try await Task.detached(priority: .userInitiated) {
                    try SessionAnalysisPipeline.importRecording(
                        csvURL: file, car: car, track: track, recordedAt: recordedAt, progress: report
                    )
                }.value
                session.setupName = metadata?.setupName
                session.setupNotes = metadata?.setupNotes

                guard SessionStore.shared.add(session) else {
                    errorMessage = "Couldn't save the session. The recording is kept, try again later."
                    continue
                }
                acknowledge(file)
                errorMessage = nil
                justAnalyzedID = session.id
                showsAnalyzedToast = true
                // The Watch shows the last score before starting.
                syncRecordingConfiguration()
            } catch SessionAnalysisPipeline.AnalysisError.badCSV {
                acknowledge(file)
                errorMessage = "The session received from the Watch is damaged and can't be used."
            } catch {
                // Anything else may be temporary, so the file stays on disk and is retried later.
                errorMessage = "The analysis failed. The session is safe and will be retried at the next launch."
            }
        }
    }

    /// Removes the CSV and its metadata from Incoming.
    private func acknowledge(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
        watch.removeMetadata(for: file)
    }
}

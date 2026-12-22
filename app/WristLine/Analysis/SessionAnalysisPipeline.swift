import Foundation

/// Turns a Watch recording into a saved session.
///
/// Synchronous and stateless. It takes seconds, so call it off the main actor.
enum SessionAnalysisPipeline {
    enum AnalysisError: Error, Equatable {
        case badCSV
    }

    /// Steps for the Analysis screen (1 steering, 2 laps and corners, 3 understeer and oversteer, 4 score).
    struct Progress: Equatable, Sendable {
        var completed = 0
        var laps: Int? = nil
        var passes: Int? = nil
    }
    typealias ProgressHandler = @Sendable (Progress) -> Void

    private enum Acquisition {
        /// Minimum accepted rate, the nominal value is 100 Hz.
        ///
        /// If watchOS drops samples the steering is not reliable.
        static let minimumHz = 96.5
        static let maximumHz = 103.5
        static let minimumSeconds = 180.0
    }

    // MARK: - Import

    /// Imports and analyzes a recording. If it can't be analyzed the session is saved anyway, with heart rate and a note.
    static func importRecording(
        csvURL: URL,
        car: String,
        track: String,
        recordedAt: Date? = nil,
        progress: ProgressHandler? = nil
    ) throws -> DrivingSession {
        guard let recording = SensorCSV.parse(fileURL: csvURL) else {
            throw AnalysisError.badCSV
        }

        let (driving, poses) = splitCalibration(recording)

        let data = driving.count >= 50 ? driving : recording

        let heartRate = RecordedHeartRate.capture(from: data)

        var calibrationGain: Double? = nil

        func session(note: String, result: SessionResult? = nil) -> DrivingSession {
            DrivingSession(
                id: UUID(),
                date: recordedAt ?? Date(),
                car: car,
                track: track,
                sourceFileName: csvURL.lastPathComponent,
                analysisNote: note,
                heartRateAverage: heartRate.average,
                heartRateMaximum: heartRate.maximum,
                heartRateSeries: heartRate.series,
                result: result
            )
        }

        let timestamps = data.timestamps
        let duration = (timestamps.last ?? 0) - (timestamps.first ?? 0)
        let effectiveHz = duration > 0
            ? Double(timestamps.count - 1) / duration
            : 0

        guard effectiveHz >= Acquisition.minimumHz,
              effectiveHz <= Acquisition.maximumHz else {
            return session(note: String(
                format: "Saved without analysis. The sensors recorded at %.0f Hz, the model is validated at 100 Hz.",
                effectiveHz
            ))
        }

        guard duration >= Acquisition.minimumSeconds else {
            return session(note: "Saved without analysis. At least 3 minutes of driving are needed.")
        }

        guard let model = try? WristLineModel.loadBundled() else {
            return session(note: "Saved without analysis. The WristLine model is missing from the app.")
        }

        let circuitKey = ACCContent.track(named: track)?.modelKey ?? ""

        guard let template = model.circuits[circuitKey] else {
            return session(
                note: "Saved without analysis. \(track) doesn't have a map of laps, sectors and corners yet. Adding one takes 2–3 sessions recorded with ACC telemetry."
            )
        }

        let range = model.config.calibrationGainRange

        if let poses, range.count == 2 {
            let axis = DSP.steeringAxis(
                t: data.timestamps,
                gyroX: data.gyroX,
                gyroY: data.gyroY,
                gyroZ: data.gyroZ,
                pcaSeconds: model.config.axisSeconds
            )

            calibrationGain = DSP.calibrationGain(
                t: poses.timestamps,
                gravityX: poses.gravityX,
                gravityY: poses.gravityY,
                gravityZ: poses.gravityZ,
                phase: poses.calibrationPhase,
                axis: axis,
                target: model.config.calibrationTarget,
                hold: model.config.calibrationHold,
                range: range[0]...range[1]
            )
        }

        let steerScale = model.steerScale(
            gain: calibrationGain,
            steerRatio: recording.steerRatio
        )

        guard let result = analyze(
            data: data,
            model: model,
            circuitKey: circuitKey,
            template: template,
            heartRate: heartRate.series,
            steerScale: steerScale,
            progress: progress
        ) else {
            return session(
                note: "\(track) wasn't recognized in this recording. The steering doesn't match the reference lap, or there are too few laps."
            )
        }

        var note = result.cleanPercent == nil
            ? "Too few corners recognized to compute the score. At least 5 are needed."
            : "Corner analysis based on the \(track) reference lap."

        if poses != nil && calibrationGain == nil {
            note += " The calibration wasn't valid (wrist moved or wheel not at a quarter turn), so the typical wrist gain was used."
        }

        return session(note: note, result: result)
    }

    // MARK: - Analysis

    /// Analyzes the driving part of a recording.
    ///
    /// - Parameters:
    ///   - data: driving only, without the calibration poses.
    ///   - steerScale: correction for calibration and steering ratio.
    /// - Returns: `nil` if the track is never recognized.
    static func analyze(
        data: SensorCSV.Parsed,
        model: WristLineModel,
        circuitKey: String,
        template: WristLineModel.CircuitTemplate,
        heartRate: DrivingSession.HeartRateSeries?,
        steerScale: Double = 1,
        progress: ProgressHandler? = nil
    ) -> SessionResult? {
        let config = model.config
        let t = data.timestamps
        guard let t0 = t.first, let tEnd = t.last else { return nil }

        let rawRate = DSP.steeringRate(t: t, gyroX: data.gyroX, gyroY: data.gyroY, gyroZ: data.gyroZ,
                                       roll: data.roll, pcaSeconds: config.axisSeconds)
        let nominalStep = 1 / config.fs
        let count = Int(((tEnd - t0) / nominalStep).rounded(.up))
        let step = (t0 + nominalStep) - t0
        let grid = (0..<count).map { t0 + Double($0) * step }
        let rate = DSP.interp(grid, t, rawRate)
        // The scale changes the degrees in the corners, not the localization, which works on the shape.
        let theta = DSP.steeringAngleGravity(t: t, gyroX: data.gyroX, gyroY: data.gyroY, gyroZ: data.gyroZ,
                                             gravityX: data.gravityX, gravityY: data.gravityY, gravityZ: data.gravityZ,
                                             grid: grid, rate: rate, pcaSeconds: config.axisSeconds)
            .map { $0 * steerScale }

        let localizer = TrackLocalizer(config: config, template: template)
        progress?(Progress(completed: 1))
        guard let track = localizer.run(startTime: t0, theta: theta),
              track.u.contains(where: \.isFinite) else { return nil }

        let analyzer = CornerAnalyzer(config: config, template: template, model: model)
        let found = analyzer.passes(t: grid, theta: theta, track: track)
        var done = Progress(completed: 2, laps: Set(found.map(\.lap)).count, passes: found.count)
        progress?(done)
        let passes = analyzer.measure(found)
        done.completed = 3
        progress?(done)

        let (tt, uu) = localizer.extendToEdges(track: track, startTime: t0, endTime: tEnd)
        var finish: [Int: Double] = [:]
        for crossing in localizer.crossings(times: tt, u: uu, target: 0) where finish[crossing.lap] == nil {
            finish[crossing.lap] = crossing.time - t0
        }
        let T = track.lapSeconds

        // A lap counts if it has at least one corner or both finish line crossings.
        var lapIndices = Set(passes.map(\.lap))
        for n in finish.keys where finish[n + 1] != nil { lapIndices.insert(n) }
        let ordered = lapIndices.sorted()
        let number = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1, $0 + 1) })

        let laps: [SessionResult.Lap] = ordered.map { n in
            let evaluated = passes.filter { $0.lap == n && $0.evaluable }
            // Without two plausible finish line crossings the lap has no reliable time span.
            var span: (start: Double, end: Double)? = nil
            if let start = finish[n], let end = finish[n + 1], end - start > 0.5 * T, end - start < 1.5 * T {
                span = (start, end)
            }
            var heartRateAverage: Double? = nil
            if let span, let points = heartRate?.points {
                let inside = points.filter { $0.elapsedSeconds >= span.start && $0.elapsedSeconds < span.end }
                if !inside.isEmpty { heartRateAverage = inside.map(\.bpm).reduce(0, +) / Double(inside.count) }
            }
            let values = evaluated.compactMap { pass -> Double? in
                guard let su = pass.understeerSeverity, let so = pass.oversteerSeverity else { return nil }
                return SessionResult.passValue(understeerSeverity: su, oversteerSeverity: so)
            }
            return SessionResult.Lap(
                number: number[n]!,
                evaluated: evaluated.count,
                heartRateAverage: heartRateAverage,
                expectedClean: values.reduce(0, +)
            )
        }

        let corners = passes
            .sorted { $0.a < $1.a }
            .enumerated()
            .map { index, pass in
                SessionResult.CornerPass(
                    index: index,
                    lap: number[pass.lap] ?? 0,
                    corner: pass.corner,
                    sector: pass.sector,
                    duration: Double(pass.b - pass.a) / config.fs,
                    evaluable: pass.evaluable,
                    understeer: (pass.understeerSeverity ?? 0) >= config.tooMuch,
                    oversteer: (pass.oversteerSeverity ?? 0) >= config.tooMuch,
                    profile: pass.profile,
                    understeerBalance: pass.understeerBalance,
                    oversteerBalance: pass.oversteerBalance,
                    understeerSeverity: pass.understeerSeverity,
                    oversteerSeverity: pass.oversteerSeverity
                )
            }

        done.completed = 4
        progress?(done)
        return SessionResult(
            circuitKey: circuitKey,
            lapSeconds: T,
            mapCornerCount: template.corners.count,
            cornerSpans: template.corners.map {
                SessionResult.CornerSpan(corner: $0.id,
                                         start: template.lapPosition(atPhase: $0.start),
                                         end: template.lapPosition(atPhase: $0.end))
            },
            laps: laps,
            corners: corners
        )
    }

    // MARK: - Calibration

    /// Separates driving from the calibration poses, anything before the end of the last pose is not driving.
    static func splitCalibration(_ data: SensorCSV.Parsed) -> (driving: SensorCSV.Parsed, poses: SensorCSV.Parsed?) {
        guard data.hasCalibration,
              let last = data.calibrationPhase.lastIndex(where: { $0 > 0 }) else { return (data, nil) }
        let end = data.timestamps[last]
        let driving = data.timestamps.indices.filter { data.calibrationPhase[$0] == 0 && data.timestamps[$0] > end }
        let poses = data.timestamps.indices.filter { data.calibrationPhase[$0] > 0 }
        return (data.subset(driving), data.subset(poses))
    }
}

import Foundation

/// Session saved in the archive, even when it can't be analyzed (with heart rate and a note).
struct DrivingSession: Codable, Identifiable {
    let id: UUID
    let date: Date
    let car: String
    let track: String
    let sourceFileName: String?
    let analysisNote: String?

    // Shown next to the score, never used to compute it.
    var heartRateAverage: Double? = nil
    var heartRateMaximum: Double? = nil
    var heartRateSeries: HeartRateSeries? = nil

    /// `nil` if the session was not analyzed.
    var result: SessionResult? = nil

    /// Name and notes from the Setup tab.
    var setupName: String? = nil
    var setupNotes: String? = nil

    /// Downsampled heart rate for the chart.
    struct HeartRateSeries: Codable, Hashable {
        let points: [HeartRatePoint]
    }

    struct HeartRatePoint: Codable, Identifiable, Hashable {
        let index: Int
        let elapsedSeconds: Double
        let bpm: Double

        var id: Int { index }
    }

    /// `true` only if there is a score, a session with fewer than 5 evaluated corners doesn't count.
    var wasAnalyzed: Bool { result?.cleanPercent != nil }

    var cleanPercent: Double? { result?.cleanPercent }

    var laps: [SessionResult.Lap] { result?.laps ?? [] }
}

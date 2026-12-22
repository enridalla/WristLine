import SwiftUI

/// Data for the Session screen.
struct SessionPresentation {
    let session: DrivingSession

    var result: SessionResult? { session.result }

    // MARK: - Header

    var title: String {
        let track = session.track.trimmingCharacters(in: .whitespacesAndNewlines)
        return track.isEmpty ? "Track not set" : track
    }

    var subtitle: String {
        var text = WLFormat.dayAndTime(session.date)
        if let laps = result?.laps.count, laps > 0 { text += ", \(WLFormat.laps(laps))" }
        return text
    }

    var score: Int? { session.cleanPercent.map { Int($0.rounded()) } }

    var unavailableMessage: String {
        session.analysisNote ?? "This recording doesn't contain enough data for the analysis."
    }

    // MARK: - Map

    var map: TrackMap? { TrackMaps.map(forTrack: session.track) }

    /// Corners with a problem in at least one pass out of five.
    var mapHighlights: [TrackHighlight] {
        guard let result else { return [] }
        let spans = result.cornerSpans
        return result.cornerSummaries.compactMap { summary in
            guard summary.problemShare >= 0.2, let span = spans.first(where: { $0.corner == summary.corner }) else { return nil }
            return TrackHighlight(corner: summary.corner, start: span.start, end: span.end,
                                  color: color(forCorner: summary.corner))
        }
    }

    // MARK: - Balance

    /// Share of understeer among the flagged corners, using the same counts shown under the bar.
    var understeerShare: Double {
        let total = understeerCount + oversteerCount
        return total > 0 ? Double(understeerCount) / Double(total) : 0.5
    }

    var hasEpisodes: Bool { understeerCount + oversteerCount > 0 }

    var understeerCount: Int { result?.understeerCount ?? 0 }
    var oversteerCount: Int { result?.oversteerCount ?? 0 }

    // MARK: - Sectors

    struct SectorRow: Identifiable {
        let sector: Int
        let percent: Int?
        let isWeakest: Bool
        var id: Int { sector }
    }

    var sectors: [SectorRow] {
        let summaries = result?.sectorSummaries ?? []
        let weakest = summaries.compactMap(\.cleanPercent).min()
        return summaries.map { summary in
            SectorRow(sector: summary.sector,
                      percent: summary.cleanPercent.map { Int($0.rounded()) },
                      isWeakest: summary.cleanPercent != nil && summary.cleanPercent == weakest)
        }
    }

    // MARK: - Lap by lap

    /// All the corners on the map, including unrecognized ones, so the grid columns stay fixed.
    var mapCorners: [(corner: Int, sector: Int)] {
        guard let result else { return [] }
        return (1...max(result.mapCornerCount, 1)).map { corner in
            (corner, result.cornerSummaries.first { $0.corner == corner }?.sector ?? 1)
        }
    }

    struct LapRow: Identifiable {
        let number: Int
        /// One state per corner, in the order of `mapCorners`.
        let states: [PassState]
        let score: Int?
        var id: Int { number }
    }

    var lapRows: [LapRow] {
        guard let result else { return [] }
        return result.laps.map { lap in
            let passes = result.corners(inLap: lap.number)
            let states = mapCorners.map { item in PassState(passes.first { $0.corner == item.corner }) }
            return LapRow(number: lap.number, states: states, score: lap.cleanPercent.map { Int($0.rounded()) })
        }
    }

    // MARK: - Corners

    struct CornerRow: Identifiable {
        let corner: Int
        let sector: Int
        let share: Double
        let states: [PassState]
        let color: Color
        var id: Int { corner }
        /// Same measure as the score.
        var cleanText: String { "\(Int(((1 - share) * 100).rounded()))%" }
    }

    var cornerRows: [CornerRow] {
        cornersByNumber.sorted { $0.share > $1.share }
    }

    var cornersByNumber: [CornerRow] {
        guard let result else { return [] }
        return result.cornerSummaries
            .filter { $0.evaluated > 0 }
            .sorted { $0.corner < $1.corner }
            .map { summary in
                CornerRow(corner: summary.corner,
                          sector: summary.sector, share: summary.problemShare,
                          states: result.laps.map { lap in
                              PassState(result.corners(inLap: lap.number).first { $0.corner == summary.corner })
                          },
                          color: color(forCorner: summary.corner))
            }
    }

    /// Color of the phenomenon that weighs the most in the corner.
    func color(forCorner corner: Int) -> Color {
        let passes = result?.corners.filter { $0.corner == corner && $0.evaluable } ?? []
        let understeer = passes.map(\.understeerLevel).reduce(0, +)
        let oversteer = passes.map(\.oversteerLevel).reduce(0, +)
        return oversteer >= understeer ? Palette.oversteer : Palette.understeer
    }

    // MARK: - Laps and heart rate

    struct LapBar: Identifiable {
        let number: Int
        let score: Double?
        let bpm: Double?
        var id: Int { number }
    }

    var lapBars: [LapBar] {
        (result?.laps ?? []).map { LapBar(number: $0.number, score: $0.cleanPercent, bpm: $0.heartRateAverage) }
    }

    var bestLap: Int? { lapBars.filter { $0.score != nil }.max { $0.score! < $1.score! }?.number }
    var worstLap: Int? { lapBars.filter { $0.score != nil }.min { $0.score! < $1.score! }?.number }

    var heartRateAverage: Int? { session.heartRateAverage.map { Int($0.rounded()) } }
    var heartRateMaximum: Int? { session.heartRateMaximum.map { Int($0.rounded()) } }
}

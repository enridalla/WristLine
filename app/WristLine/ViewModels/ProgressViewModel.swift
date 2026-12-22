import SwiftUI

/// Progress on a track.
///
/// Compares the average of the first sessions with the average of the latest, so one bad session weighs little.
struct ProgressViewModel {
    let sessions: [DrivingSession]

    init(sessions: [DrivingSession]) {
        self.sessions = sessions.filter(\.wasAnalyzed).sorted { $0.date < $1.date }
    }

    var tracks: [String] {
        var seen: [String] = []
        for session in sessions.reversed() where !seen.contains(session.track) { seen.append(session.track) }
        return seen
    }

    func sessions(on track: String) -> [DrivingSession] {
        sessions.filter { $0.track == track }
    }

    /// 3 sessions per group, fewer if there aren't enough, 0 with a single session.
    ///
    /// `count / 2` so the two groups don't overlap.
    static func groupSize(_ count: Int) -> Int { min(3, count / 2) }

    /// Average of the first and last group, nil if there aren't enough values for two groups.
    private func firstAndLast(_ values: [Double]) -> (first: Double, last: Double)? {
        let size = Self.groupSize(values.count)
        guard size > 0 else { return nil }
        let average = { (slice: ArraySlice<Double>) in slice.reduce(0, +) / Double(slice.count) }
        return (average(values.prefix(size)), average(values.suffix(size)))
    }

    // MARK: - Top

    struct Summary {
        let recentScore: Int
        /// `nil` with a single session.
        let startScore: Int?
        let change: Int?
        let groupSize: Int
    }

    func summary(on track: String) -> Summary? {
        let list = sessions(on: track)
        let scores = list.compactMap(\.cleanPercent)
        guard !scores.isEmpty else { return nil }
        let comparison = firstAndLast(scores)
        let size = Self.groupSize(scores.count)
        let recent = size > 0 ? scores.suffix(size).reduce(0, +) / Double(size) : scores.last!
        return Summary(recentScore: Int(recent.rounded()),
                       startScore: comparison.map { Int($0.first.rounded()) },
                       change: comparison.map { Int(($0.last - $0.first).rounded()) },
                       groupSize: size)
    }

    // MARK: - Chart

    struct Column: Identifiable {
        let id: UUID
        let index: Int
        let day: String
        let score: Double
        /// Score of the worst and best lap, equal to the session score if no lap has one.
        let worstLap: Double
        let bestLap: Double
        let bpm: Double?
        let isLatest: Bool
    }

    func columns(on track: String) -> [Column] {
        let list = sessions(on: track)
        return list.enumerated().compactMap { index, session in
            guard let score = session.cleanPercent else { return nil }
            let laps = session.laps.compactMap(\.cleanPercent)
            return Column(id: session.id, index: index,
                          day: WLFormat.shortDay(session.date),
                          score: score,
                          worstLap: laps.min() ?? score,
                          bestLap: laps.max() ?? score,
                          bpm: session.heartRateAverage,
                          isLatest: index == list.count - 1)
        }
    }

    // MARK: - Sectors

    struct SectorChange: Identifiable {
        let sector: Int
        let first: Int
        let last: Int
        var id: Int { sector }
    }

    func sectorChanges(on track: String) -> [SectorChange] {
        let list = sessions(on: track)
        let sectors = Set(list.flatMap { $0.result?.sectorSummaries.map(\.sector) ?? [] }).sorted()
        return sectors.compactMap { sector in
            let values = list.compactMap { session in
                session.result?.sectorSummaries.first { $0.sector == sector }?.cleanPercent
            }
            guard let comparison = firstAndLast(values) else { return nil }
            return SectorChange(sector: sector, first: Int(comparison.first.rounded()), last: Int(comparison.last.rounded()))
        }
    }

    // MARK: - Corners

    struct CornerTrend: Identifiable {
        let corner: Int
        let sector: Int
        let series: [Double]
        /// Latest minus first, in percentage points.
        let change: Int
        let color: Color
        var id: Int { corner }
        var latest: Int { Int((series.last ?? 0).rounded()) }
    }

    /// Most improved corner first.
    func cornerTrends(on track: String) -> [CornerTrend] {
        let list = sessions(on: track)
        let corners = Set(list.flatMap { $0.result?.cornerSummaries.map(\.corner) ?? [] })
        return corners.compactMap { corner in
            let summaries = list.compactMap { session in
                session.result?.cornerSummaries.first { summary in summary.corner == corner && summary.evaluated > 0 }
            }
            let series = summaries.map { (1 - $0.problemShare) * 100 }
            guard let comparison = firstAndLast(series) else { return nil }
            let understeer = summaries.map(\.understeer).reduce(0, +)
            let oversteer = summaries.map(\.oversteer).reduce(0, +)
            return CornerTrend(corner: corner,
                               sector: summaries.last?.sector ?? 1,
                               series: series,
                               change: Int((comparison.last - comparison.first).rounded()),
                               color: oversteer >= understeer ? Palette.oversteer : Palette.understeer)
        }
        .sorted { $0.change > $1.change }
    }

    func allCorners(on track: String) -> [CornerTrend] {
        cornerTrends(on: track).sorted { $0.corner < $1.corner }
    }

    func improvedCorners(on track: String) -> [CornerTrend] {
        Array(cornerTrends(on: track).filter { $0.change > 0 }.prefix(3))
    }

    /// At most two, worst first.
    func stalledCorners(on track: String) -> [CornerTrend] {
        Array(cornerTrends(on: track).filter { $0.change <= 0 }.reversed().prefix(2))
    }

    // MARK: - Heart rate

    /// Recent average heart rate and its change, with the same groups as the score. nil without heart rate.
    func heartRateChange(on track: String) -> (recent: Int, change: Int?)? {
        let values = sessions(on: track).compactMap(\.heartRateAverage)
        guard let lastValue = values.last else { return nil }
        let comparison = firstAndLast(values)
        let size = Self.groupSize(values.count)
        let recent = size > 0 ? values.suffix(size).reduce(0, +) / Double(size) : lastValue
        return (Int(recent.rounded()), comparison.map { Int(($0.last - $0.first).rounded()) })
    }
}

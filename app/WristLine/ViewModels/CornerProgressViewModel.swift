import SwiftUI

/// Progress on a corner. Comparisons use the last 3 sessions, the balance chart uses all of them.
struct CornerProgressViewModel {
    let track: String
    let corner: Int
    let sessions: [DrivingSession]

    /// Sessions used in the comparisons and in the steering charts.
    static let recentCount = 3

    init(track: String, corner: Int, sessions: [DrivingSession]) {
        self.track = track
        self.corner = corner
        self.sessions = sessions
            .filter { $0.track == track && ($0.result?.cornerSummaries.contains { $0.corner == corner && $0.evaluated > 0 } ?? false) }
            .sorted { $0.date < $1.date }
    }

    private var recent: [DrivingSession] { Array(sessions.suffix(Self.recentCount)) }

    /// Date, or time if there are several sessions on the same day.
    private func label(_ session: DrivingSession) -> String {
        let day = WLFormat.shortDay(session.date)
        let sameDay = sessions.filter { WLFormat.shortDay($0.date) == day }.count
        return sameDay > 1 ? WLFormat.time(session.date) : day
    }

    private func summary(_ session: DrivingSession) -> SessionResult.CornerSummary? {
        session.result?.cornerSummaries.first { $0.corner == corner }
    }

    /// 0-100, average of the pass values, like the score.
    private func score(_ session: DrivingSession) -> Double {
        (1 - (summary(session)?.problemShare ?? 0)) * 100
    }

    // MARK: - Header

    var title: String { "Turn \(corner)" }

    var subtitle: String {
        let sector = sessions.last.flatMap(summary)?.sector
        return [sector.map { "Sector \($0)" }, track].compactMap { $0 }.joined(separator: ", ")
    }

    var map: TrackMap? { TrackMaps.map(forTrack: track) }

    var highlight: [TrackHighlight] {
        guard let span = sessions.last?.result?.cornerSpans.first(where: { $0.corner == corner }) else { return [] }
        return [TrackHighlight(corner: corner, start: span.start, end: span.end, color: Palette.accent, showsLabel: false)]
    }

    var latestScore: Int? { sessions.last.map { Int(score($0).rounded()) } }

    /// `nil` with a single session.
    var recentChange: Int? {
        guard recent.count > 1, let first = recent.first, let last = recent.last else { return nil }
        return Int((score(last) - score(first)).rounded())
    }

    var changeInfo: String {
        recent.count == 2 ? "Compared with the previous session" : "Compared with \(recent.count - 1) sessions earlier"
    }

    // MARK: - Score

    struct ScorePoint: Identifiable {
        let id: UUID
        let day: String
        let score: Double
        let isLatest: Bool
    }

    var scorePoints: [ScorePoint] {
        recent.map { ScorePoint(id: $0.id, day: label($0), score: score($0), isLatest: $0.id == recent.last?.id) }
    }

    // MARK: - Balance

    struct BalanceBar: Identifiable {
        /// Session + phenomenon, must be unique for Charts.
        let id: String
        let index: Int
        let day: String
        let phenomenon: String
        /// Percentage of passes with understeer or oversteer.
        let percent: Double
    }

    var balanceBars: [BalanceBar] {
        sessions.enumerated().flatMap { index, session -> [BalanceBar] in
            guard let summary = summary(session), summary.evaluated > 0 else { return [] }
            let day = label(session)
            let n = Double(summary.evaluated)
            return [
                BalanceBar(id: "\(index)-u", index: index, day: day, phenomenon: "Understeer",
                           percent: 100 * Double(summary.understeer) / n),
                BalanceBar(id: "\(index)-o", index: index, day: day, phenomenon: "Oversteer",
                           percent: 100 * Double(summary.oversteer) / n),
            ]
        }
    }

    // MARK: - Steering

    struct SteeringLine: Identifiable {
        let id: UUID
        let day: String
        /// 0 the oldest, 1 the latest, used for the color.
        let recency: Double
        let values: [Double]
    }

    /// Median steering profile for each session, point by point.
    var steeringLines: [SteeringLine] {
        let withProfiles = recent.filter { session in
            session.result?.corners.contains { $0.corner == corner && $0.profile != nil } ?? false
        }
        return withProfiles.enumerated().map { index, session in
            let profiles = (session.result?.corners ?? []).filter { $0.corner == corner && $0.evaluable }.compactMap(\.profile)
            // Cut to the shortest profile, so every point of the median exists in all of them.
            let count = profiles.map(\.count).min() ?? 0
            let median = (0..<count).map { i in Self.median(profiles.map { $0[i] }) }
            return SteeringLine(id: session.id, day: label(session),
                                recency: withProfiles.count > 1 ? Double(index) / Double(withProfiles.count - 1) : 1,
                                values: median)
        }
    }

    var best: (day: String, lap: Int, values: [Double])? {
        var candidates: [(session: DrivingSession, pass: SessionResult.CornerPass)] = []
        for session in recent {
            for pass in session.result?.corners ?? [] where pass.corner == corner { candidates.append((session, pass)) }
        }
        guard let pass = SessionResult.bestPass(candidates.map(\.pass)), let values = pass.profile,
              let session = candidates.first(where: { $0.pass == pass })?.session else { return nil }
        return (label(session), pass.lap, values)
    }

    /// Start and end of the corner in the trace, using the median duration of the passes.
    var cornerRange: ClosedRange<Double> {
        let points = Double(steeringLines.first?.values.count ?? 80)
        let durations = recent.flatMap { session in
            (session.result?.corners ?? []).filter { $0.corner == corner && $0.profile != nil }.map(\.duration)
        }
        let duration = durations.isEmpty ? 2 : Self.median(durations)
        let total = duration + 2
        return (points / total)...(points * (duration + 1) / total)
    }

    var steeringDomain: ClosedRange<Double> {
        let values = steeringLines.flatMap(\.values) + (best?.values ?? [])
        let lo = min((values.min() ?? -50) - 5, -20), hi = max((values.max() ?? 80) + 5, 40)
        return (lo / 10).rounded(.down) * 10...(hi / 10).rounded(.up) * 10
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    // MARK: - Sessions

    struct SessionRow: Identifiable {
        let id: UUID
        let day: String
        let states: [PassState]
        let score: Int
        let isLatest: Bool
    }

    /// Most recent first, one state per lap.
    var sessionRows: [SessionRow] {
        recent.reversed().map { session in
            let passes = (session.result?.corners ?? []).filter { $0.corner == corner }.sorted { $0.lap < $1.lap }
            return SessionRow(id: session.id, day: label(session),
                              states: passes.map { PassState($0) }, score: Int(score(session).rounded()),
                              isLatest: session.id == sessions.last?.id)
        }
    }
}

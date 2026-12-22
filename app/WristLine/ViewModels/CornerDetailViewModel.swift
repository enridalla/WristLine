import SwiftUI
import Observation

/// Corner detail, steering of the selected lap against the other laps and the corner in the other sessions.
@MainActor
@Observable
final class CornerDetailViewModel {
    let session: DrivingSession
    let corner: Int
    var selectedLap: Int

    private let passes: [SessionResult.CornerPass]
    private let otherSessions: [DrivingSession]

    init(session: DrivingSession, corner: Int, allSessions: [DrivingSession]) {
        self.session = session
        self.corner = corner
        passes = session.result?.corners.filter { $0.corner == corner && $0.evaluable } ?? []
        otherSessions = allSessions.filter { $0.track == session.track && $0.result != nil }
        selectedLap = passes.max { Self.risk($0) < Self.risk($1) }?.lap ?? passes.first?.lap ?? 1
    }

    private static func risk(_ pass: SessionResult.CornerPass) -> Double {
        max(pass.understeerLevel, pass.oversteerLevel)
    }

    // MARK: - Header

    var title: String { "Turn \(corner)" }

    var subtitle: String {
        let sector = session.result?.cornerSummaries.first { $0.corner == corner }?.sector
        return sector.map { "Sector \($0)" } ?? ""
    }

    var map: TrackMap? { TrackMaps.map(forTrack: session.track) }

    var highlight: [TrackHighlight] {
        guard let span = session.result?.cornerSpans.first(where: { $0.corner == corner }) else { return [] }
        return [TrackHighlight(corner: corner, start: span.start, end: span.end, color: Palette.accent, showsLabel: false)]
    }

    // MARK: - Laps

    struct LapChip: Identifiable {
        let lap: Int
        let state: PassState
        /// Selectable only if the lap has a steering profile.
        let selectable: Bool
        var id: Int { lap }
    }

    var lapChips: [LapChip] {
        (session.result?.laps ?? []).map { lap in
            let pass = passes.first { $0.lap == lap.number }
            return LapChip(lap: lap.number, state: PassState(pass), selectable: pass?.profile != nil)
        }
    }

    private var selectedPass: SessionResult.CornerPass? { passes.first { $0.lap == selectedLap } }

    // MARK: - Steering

    struct ProfilePoint: Identifiable {
        let index: Int
        /// Band between the 25th and 75th percentile of the other laps, nil if there are none.
        let low: Double?
        let high: Double?
        let best: Double?
        let lap: Double
        var id: Int { index }
    }

    /// Best pass among the other laps, excluding the selected one.
    var bestPass: SessionResult.CornerPass? {
        SessionResult.bestPass(passes.filter { $0.lap != selectedLap })
    }

    var missingProfileReason: String {
        if passes.allSatisfy({ $0.profile == nil }) {
            return "The steering trace is saved for sessions recorded with this version of the app."
        }
        return "At least one more lap through this corner is needed to compare the steering."
    }

    /// Empty if there are no other laps to compare.
    ///
    /// Only profiles of the same length, so they can be compared point by point.
    var profile: [ProfilePoint] {
        guard let selected = selectedPass?.profile else { return [] }
        let others = passes.filter { $0.lap != selectedLap }.compactMap(\.profile).filter { $0.count == selected.count }
        let best = bestPass?.profile.flatMap { $0.count == selected.count ? $0 : nil }
        guard !others.isEmpty else { return [] }
        return selected.indices.map { i in
            let values = others.map { $0[i] }
            return ProfilePoint(index: i,
                                low: values.isEmpty ? nil : Self.quantile(values, 0.25),
                                high: values.isEmpty ? nil : Self.quantile(values, 0.75),
                                best: best?[i],
                                lap: selected[i])
        }
    }

    /// Scale rounded to 10 degrees, with a fixed minimum for corners with little steering.
    var yDomain: ClosedRange<Double> {
        let values = profile.flatMap { [$0.lap] + [$0.best, $0.low, $0.high].compactMap { $0 } }
        let lo = min((values.min() ?? -50) - 5, -20), hi = max((values.max() ?? 80) + 5, 40)
        return (lo / 10).rounded(.down) * 10...(hi / 10).rounded(.up) * 10
    }

    /// Start and end of the corner on the chart, the profile also covers 1 s before and after.
    var cornerRange: ClosedRange<Double> {
        // The profile covers the corner plus CORNER_MARGIN (1 s) on each side.
        let points = Double(selectedPass?.profile?.count ?? 80)
        let duration = selectedPass?.duration ?? 2
        let total = duration + 2
        return (points / total)...(points * (duration + 1) / total)
    }

    var traceColor: Color {
        switch PassState(selectedPass) {
        case .oversteer, .both: return Palette.oversteer
        case .understeer: return Palette.understeer
        default: return .white
        }
    }

    var countersteerText: String { balanceText(selectedPass?.oversteerBalance) }
    var midCornerText: String { balanceText(selectedPass?.understeerBalance) }

    /// Below 0.05° it shows 0°, to avoid -0.0°.
    private func balanceText(_ degrees: Double?) -> String {
        guard let degrees else { return "–" }
        return degrees >= 0.05 ? String(format: "%.1f°", degrees) : "0°"
    }

    var countersteerFlagged: Bool { (selectedPass?.oversteerLevel ?? 0) >= SessionResult.tooMuch }
    var midCornerFlagged: Bool { (selectedPass?.understeerLevel ?? 0) >= SessionResult.tooMuch }

    // MARK: - Other sessions

    struct HistoryBar: Identifiable {
        let id: UUID
        let label: String
        let percent: Int
        let isCurrent: Bool
    }

    /// Percentage of clean passes per session, oldest first.
    var history: [HistoryBar] {
        otherSessions
            .sorted { $0.date < $1.date }
            .compactMap { other in
                guard let summary = other.result?.cornerSummaries.first(where: { $0.corner == corner }),
                      summary.evaluated > 0 else { return nil }
                return HistoryBar(id: other.id, label: WLFormat.shortDay(other.date),
                                  percent: Int(((1 - summary.problemShare) * 100).rounded()),
                                  isCurrent: other.id == session.id)
            }
    }

    private static func quantile(_ values: [Double], _ p: Double) -> Double {
        let sorted = values.sorted()
        let position = Double(sorted.count - 1) * p
        let lower = Int(position.rounded(.down)), upper = min(lower + 1, sorted.count - 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }
}

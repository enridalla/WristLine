import Foundation

/// Result of the analysis, saved inside the session.
///
/// Statistics by lap, corner and sector are computed on the fly in the extension.
struct SessionResult: Codable, Hashable {
    /// Key of the track in the model (e.g. "monza"), tells which template the session was analyzed with.
    let circuitKey: String
    /// Duration of the typical lap, in seconds.
    let lapSeconds: Double
    /// Corners in the track map, including those never recognized in this session.
    let mapCornerCount: Int
    /// 0-1 position of each corner in the lap, to color it on the map.
    let cornerSpans: [CornerSpan]
    let laps: [Lap]
    let corners: [CornerPass]

    struct CornerSpan: Codable, Hashable {
        let corner: Int
        let start: Double
        let end: Double
    }

    struct Lap: Codable, Hashable, Identifiable {
        var id: Int { number }
        let number: Int
        let evaluated: Int
        var heartRateAverage: Double? = nil
        /// Sum of the corner values, 0-1 each.
        let expectedClean: Double

        /// 0-100, nil below 5 evaluated corners.
        var cleanPercent: Double? {
            guard evaluated >= 5 else { return nil }
            return 100 * expectedClean / Double(evaluated)
        }
    }

    struct CornerPass: Codable, Hashable, Identifiable {
        var id: Int { index }
        /// Position in the chronological order of the session.
        let index: Int
        let lap: Int
        let corner: Int
        let sector: Int
        /// Duration of the pass, in seconds.
        let duration: Double
        /// `false` if the model doesn't have the corner.
        let evaluable: Bool
        /// Only for counting and coloring, the score uses the degrees.
        let understeer: Bool
        let oversteer: Bool
        /// Steering in the corner ±1 s, 80 points, positive towards the inside.
        var profile: [Double]? = nil
        /// Degrees estimated by the model.
        var understeerBalance: Double? = nil
        var oversteerBalance: Double? = nil
        /// Severity, `max(balance - deadzone, 0) / scale`.
        ///
        /// 0 if the corner is clean, from `tooMuch` up the corner is flagged.
        var understeerSeverity: Double? = nil
        var oversteerSeverity: Double? = nil

        var understeerLevel: Double { understeerSeverity ?? 0 }
        var oversteerLevel: Double { oversteerSeverity ?? 0 }

        /// Value of the corner from 0 to 1, 1 if clean.
        var cleanValue: Double {
            SessionResult.passValue(understeerSeverity: understeerLevel, oversteerSeverity: oversteerLevel)
        }
    }
}

extension SessionResult {
    var evaluatedCorners: [CornerPass] { corners.filter(\.evaluable) }
    var evaluatedCount: Int { evaluatedCorners.count }
    var understeerCount: Int { corners.filter(\.understeer).count }
    var oversteerCount: Int { corners.filter(\.oversteer).count }

    /// Average of value over the evaluated corners, as a percentage. nil below 5 corners.
    private func percent(_ value: (CornerPass) -> Double) -> Double? {
        evaluatedCount >= 5 ? 100 * evaluatedCorners.map(value).reduce(0, +) / Double(evaluatedCount) : nil
    }

    /// Session score, average of the corners from 0 to 100.
    var cleanPercent: Double? { percent(\.cleanValue) }

    static let noticeable = 0.25   // outlined square
    static let tooMuch = 0.5       // filled square

    /// Value of a pass, `exp(-(su² + so²))`.
    ///
    /// It is 1 on a clean corner and decreases continuously, without thresholds.
    /// A small mistake costs little, a big one almost everything.
    static func passValue(understeerSeverity: Double, oversteerSeverity: Double) -> Double {
        exp(-(understeerSeverity * understeerSeverity + oversteerSeverity * oversteerSeverity))
    }

    /// The pass with the highest value, on a tie the least unbalanced.
    ///
    /// It must have a steering profile because it is the comparison in the corner detail.
    static func bestPass(_ passes: [CornerPass]) -> CornerPass? {
        func balance(_ p: CornerPass) -> Double {
            max(p.understeerBalance ?? 0, 0) + (p.oversteerBalance ?? 0)
        }
        return passes.filter { $0.evaluable && $0.profile != nil }.min { a, b in
            a.cleanValue != b.cleanValue ? a.cleanValue > b.cleanValue : balance(a) < balance(b)
        }
    }

    func corners(inLap number: Int) -> [CornerPass] { corners.filter { $0.lap == number } }

    func corners(inSector sector: Int) -> [CornerPass] { corners.filter { $0.sector == sector } }

    /// Summary of a corner over all laps.
    struct CornerSummary: Identifiable, Hashable {
        var id: Int { corner }
        let corner: Int
        let sector: Int
        let evaluated: Int
        let understeer: Int
        let oversteer: Int
        let expectedClean: Double
        /// How much the corner loses on average, used for sorting.
        var problemShare: Double { evaluated > 0 ? 1 - expectedClean / Double(evaluated) : 0 }
    }

    var cornerSummaries: [CornerSummary] {
        Dictionary(grouping: corners, by: \.corner).map { corner, passes in
            let evaluated = passes.filter(\.evaluable)
            return CornerSummary(
                corner: corner,
                sector: passes.first?.sector ?? 1,
                evaluated: evaluated.count,
                understeer: evaluated.filter(\.understeer).count,
                oversteer: evaluated.filter(\.oversteer).count,
                expectedClean: evaluated.map(\.cleanValue).reduce(0, +)
            )
        }
        .sorted { $0.corner < $1.corner }
    }

    struct SectorSummary: Identifiable, Hashable {
        var id: Int { sector }
        let sector: Int
        let evaluated: Int
        let expectedClean: Double
        /// 0-100, only with at least 3 evaluated corners.
        var cleanPercent: Double? { evaluated >= 3 ? 100 * expectedClean / Double(evaluated) : nil }
    }

    var sectorSummaries: [SectorSummary] {
        (1...3).map { s in
            let evaluated = corners(inSector: s).filter(\.evaluable)
            return SectorSummary(
                sector: s,
                evaluated: evaluated.count,
                expectedClean: evaluated.map(\.cleanValue).reduce(0, +)
            )
        }
    }
}

import Foundation

/// Cuts the laps into corners and estimates understeer and oversteer in each.
///
/// understeer = corner term + slope × steering at mid-corner
/// oversteer = corner term + slope × how much less than the reference you steer at the worst point
struct CornerAnalyzer {
    let config: WristLineModel.Config
    let template: WristLineModel.CircuitTemplate
    let model: WristLineModel

    /// A pass through a corner. The estimates are filled in by `measure(_:)`.
    struct Pass {
        let corner: Int
        /// Lap as in u(t), not yet renumbered from 1.
        let lap: Int
        let sector: Int
        /// Sample indices of the start and end of the corner, from the beginning of the recording.
        let a: Int
        let b: Int
        /// Degrees at mid-corner, positive towards the inside.
        let steerMid: Double
        /// Steering profile of the corner including the margin, in degrees and with `profilePoints` points.
        let profile: [Double]
        /// Degrees estimated by the model.
        var understeerBalance: Double? = nil
        var oversteerBalance: Double? = nil
        /// Severity used by the score, 0 if the corner is clean.
        var understeerSeverity: Double? = nil
        var oversteerSeverity: Double? = nil

        var evaluable: Bool { understeerBalance != nil }
    }

    /// Cuts out a pass for every corner of the template in every localized lap.
    ///
    /// Drops passes outside the localized stretch, those with a gap in the data and those shorter than 0.6 s.
    /// - Parameter theta: steering in radians at `config.fs`, on the grid `t`.
    func passes(t: [Double], theta: [Double], track: TrackLocalizer.Track) -> [Pass] {
        let (tt, uu) = track.localized
        guard uu.count >= 2, let t0 = t.first else { return [] }
        let steer = DSP.lowPass(theta, cutoff: config.cornerHz, fs: config.fs).map { $0 * 180 / .pi }
        let secondsPerLap = (tt.last! - tt.first!) / max(uu.last! - uu.first!, 1e-9)
        let margin = Int(config.cornerMargin * config.fs)
        let profilePhases = DSP.unitLinspace(config.profilePoints)

        func searchSorted(_ value: Double) -> Int {
            var lo = 0, hi = uu.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if uu[mid] < value { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        var out: [Pass] = []
        let firstLap = Int(uu.first!.rounded(.down)), lastLap = Int(uu.last!.rounded(.down))
        for corner in template.corners {
            for lap in firstLap...lastLap {
                let u0 = Double(lap) + corner.start, u1 = Double(lap) + corner.end
                if u0 < uu.first! || u1 > uu.last! { continue }
                let k0 = searchSorted(u0), k1 = searchSorted(u1)
                if k0 == 0 || k1 >= uu.count { continue }
                // The corner falls in a localization gap.
                if tt[k1] - tt[k0 - 1] > (u1 - u0) * secondsPerLap + config.maxGap { continue }
                let a = Int((DSP.interp(u0, uu, tt) - t0) * config.fs)
                let b = Int((DSP.interp(u1, uu, tt) - t0) * config.fs)
                if Double(b - a) < 0.6 * config.fs || a < 0 || b > t.count { continue }

                let meanSteer = DSP.mean(steer[a..<b])
                let direction: Double = meanSteer < 0 ? -1 : 1
                let mid = (a + Int(Double(b - a) * config.middle[0]))..<(a + Int(Double(b - a) * config.middle[1]))

                // A fixed number of points makes passes of different duration comparable.
                let lo = max(0, a - margin), hi = min(steer.count, b + margin)
                let points = profilePhases.map { Double(lo) + $0 * Double(hi - 1 - lo) }
                let samples = (lo..<hi).map { Double($0) }
                let profile = DSP.interp(points, samples, Array(steer[lo..<hi])).map { direction * $0 }
                out.append(Pass(corner: corner.id, lap: lap, sector: corner.sector, a: a, b: b,
                                steerMid: direction * DSP.mean(steer[mid]), profile: profile))
            }
        }
        return out
    }

    /// Estimates understeer, oversteer and severity of every pass.
    ///
    /// Corners without terms in the model stay not evaluable.
    func measure(_ passes: [Pass]) -> [Pass] {
        let corners = Dictionary(uniqueKeysWithValues: template.corners.map { ($0.id, $0) })
        return passes.map { pass in
            var out = pass
            guard let corner = corners[pass.corner], let usOffset = corner.understeerOffset,
                  let osOffset = corner.oversteerOffset, let reference = corner.reference,
                  reference.count == pass.profile.count else { return out }

            let lessSteering = zip(reference, pass.profile).map { $0 - $1 }.max()!
            let us = usOffset + model.understeerSlope * pass.steerMid
            let os = max(osOffset + model.oversteerSlope * lessSteering, 0)
            out.understeerBalance = us
            out.oversteerBalance = os
            out.understeerSeverity = max(us - config.understeerDeadzone, 0) / config.understeerScale
            out.oversteerSeverity = max(os - config.oversteerDeadzone, 0) / config.oversteerScale
            return out
        }
    }
}

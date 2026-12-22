import Foundation

/// Finds where the car is on the track from the steering alone.
///
/// u(t) = completed laps + lap fraction, for example 3.25 is a quarter of the fourth lap.
struct TrackLocalizer {
    let config: WristLineModel.Config
    let template: WristLineModel.CircuitTemplate

    struct Track {
        let times: [Double]
        /// Position u at every time, NaN where not localized (pits, crashes).
        let u: [Double]
        let lapSeconds: Double

        var localized: (times: [Double], u: [Double]) {
            let keep = u.indices.filter { u[$0].isFinite }
            return (keep.map { times[$0] }, keep.map { u[$0] })
        }
    }

    /// Slow, normalized steering, downsampled to `locFs`.
    ///
    /// The shape matters, not the degrees, so no calibration is needed here.
    func localizationSignal(theta: [Double]) -> [Double] {
        let x = DSP.normalizedSteering(theta, cutoff: config.slowHz, fs: config.fs)
        let stride = Int(config.fs / config.locFs)
        return Swift.stride(from: 0, to: x.count, by: stride).map { x[$0] }
    }

    /// Lap duration from the autocorrelation of the steering.
    ///
    /// The lag with the highest autocorrelation corresponds to one lap.
    /// The absolute value of the steering is used so right and left corners weigh the same.
    /// - Returns: seconds, `nil` if the session is too short or the steering is flat.
    func lapPeriod(signal: [Double]) -> Double? {
        let magnitude = signal.map(abs)
        let mean = DSP.mean(magnitude)
        let x = magnitude.map { $0 - mean }
        let n = x.count
        let lo = Int(config.lapSearch[0] * template.lapSeconds * config.locFs)
        let hi = min(Int(config.lapSearch[1] * template.lapSeconds * config.locFs), n - 1)
        guard hi > lo else { return nil }
        let ac0 = x.withUnsafeBufferPointer { DSP.dot($0.baseAddress!, $0.baseAddress!, count: n) }
        guard ac0 > 0 else { return nil }
        func ac(_ lag: Int) -> Double {
            x.withUnsafeBufferPointer { p in
                DSP.dot(p.baseAddress!, p.baseAddress! + lag, count: n - lag) / ac0
            }
        }
        // Without the lapSearch bounds the maximum could fall on two laps.
        var k = lo
        var best = -Double.infinity
        for lag in lo..<hi {
            let value = ac(lag)
            if value > best { best = value; k = lag }
        }
        return Double(k) / config.locFs
    }

    /// Estimates the lap phase at every time by comparing the steering with the template.
    ///
    /// For each time it takes `context` seconds before and after and looks for the template shift
    /// with the highest Pearson correlation (from -1 to 1, comparable with `minSimilarity`).
    /// - Returns: phase 0-1 and correlation for each time.
    func localize(startTime: Double, signal x: [Double], lapSeconds: Double)
        -> (times: [Double], phases: [Double], corrs: [Double]) {
        // Stretch the template to the lap duration of this session.
        let n = Int(lapSeconds * config.locFs)
        let bins = template.steering.count
        let ref = (0..<n).map { i -> Double in
            let position = Double(i) / Double(n) * Double(bins)
            let j = Int(position.rounded(.down)) % bins
            let frac = position - position.rounded(.down)
            return template.steering[j] * (1 - frac) + template.steering[(j + 1) % bins] * frac
        }
        let w = Int(config.context * config.locFs)
        let m = 2 * w
        let ext = ref + ref.prefix(m)   // The lap is cyclic.

        // Cumulative sums give the standard deviation of every window in O(1).
        var cs = [0.0], cs2 = [0.0]
        for value in ext { cs.append(cs.last! + value); cs2.append(cs2.last! + value * value) }
        let windowStd = (0..<n).map { j -> Double in
            let mu = (cs[j + m] - cs[j]) / Double(m)
            return max((cs2[j + m] - cs2[j]) / Double(m) - mu * mu, 1e-12).squareRoot()
        }

        var times: [Double] = [], phases: [Double] = [], corrs: [Double] = []
        let step = Int(config.step * config.locFs)
        guard x.count > 2 * w, step > 0 else { return ([], [], []) }
        for c in Swift.stride(from: w, to: x.count - w, by: step) {
            let window = x[(c - w)..<(c + w)]
            let mu = DSP.mean(window)
            let sd = DSP.std(window) + 1e-9
            let seg = window.map { ($0 - mu) / sd }
            let raw = DSP.correlateValid(ext, seg)
            var k = 0
            var best = -Double.infinity
            for j in 0..<n {
                let r = raw[j] / (Double(m) * windowStd[j])
                if r > best { best = r; k = j }
            }
            times.append(startTime + Double(c) / config.locFs)
            // k is the start of the window, the phase is its center.
            phases.append((Double(k + w) / Double(n)).truncatingRemainder(dividingBy: 1))
            corrs.append(best)
        }
        return (times, phases, corrs)
    }

    /// Rebuilds u(t) from the phase estimates.
    ///
    /// Consecutive good estimates form a run. The run breaks if the similarity drops
    /// below `minSimilarity`, if the phase moves faster than full pace (`maxPace`) or if it goes back.
    /// Only runs of at least `minRun` seconds are kept.
    ///
    /// Within a run the phase is unwrapped (0.98 → 1.02, not 0.98 → 0.02).
    /// Between two runs the number of laps closest to the elapsed time is chosen.
    /// If none is plausible the run is a wrong match and is dropped.
    /// - Returns: u at every time, NaN where not localized.
    func track(times: [Double], phases: [Double], corrs: [Double], lapSeconds: Double) -> [Double] {
        /// Signed phase difference between -0.5 and 0.5, considering that the lap is cyclic.
        func signedStep(_ value: Double) -> Double {
            var r = value.truncatingRemainder(dividingBy: 1)
            if r > 0.5 { r -= 1 } else if r <= -0.5 { r += 1 }
            return r
        }

        /// Checks that between two estimates the position moves at most at full pace and doesn't go back,
        /// apart from noise.
        func plausible(_ advance: Double, _ dt: Double) -> Bool {
            let tol = config.locTolerance / lapSeconds
            return advance >= -tol && advance <= dt * (1 + config.maxPace) / lapSeconds + tol
        }

        var current: [Int] = []
        var runs: [[Int]] = []

        for k in times.indices {
            if corrs[k] < config.minSimilarity {
                if !current.isEmpty { runs.append(current) }
                current = []
                continue
            }

            if let last = current.last {
                let dt = times[k] - times[last]
                if dt <= 2 * config.step && plausible(signedStep(phases[k] - phases[last]), dt) {
                    current.append(k)
                    continue
                }
                runs.append(current)
            }
            current = [k]
        }
        if !current.isEmpty { runs.append(current) }

        var u = [Double](repeating: .nan, count: times.count)
        var previous: (time: Double, u: Double)?

        for run in runs where times[run.last!] - times[run.first!] >= config.minRun {
            var local = [phases[run[0]]]
            for i in 1..<run.count {
                local.append(local[i - 1] + signedStep(phases[run[i]] - phases[run[i - 1]]))
            }

            // The phase alone doesn't say how many laps went by, the elapsed time does.
            if let previous {
                let elapsed = times[run[0]] - previous.time

                let predicted = previous.u + elapsed / lapSeconds

                let reach = previous.u + (elapsed * (1 + config.maxPace) + config.locTolerance) / lapSeconds
                let behind = previous.u - config.locTolerance / lapSeconds

                let first = (behind - local[0]).rounded(.up)
                let last = (reach - local[0]).rounded(.down)

                guard first <= last else { continue }

                var laps = first
                var candidate = first
                while candidate <= last {
                    if abs(candidate + local[0] - predicted) < abs(laps + local[0] - predicted) { laps = candidate }
                    candidate += 1
                }
                local = local.map { $0 + laps }
            }

            for (i, k) in run.enumerated() { u[k] = local[i] }
            previous = (times[run.last!], local.last!)
        }

        return u
    }

    /// Interpolated times when u passes `target` plus an integer.
    ///
    /// `target` 0 is the finish line, the other values are the sectors.
    /// Skips the crossings inside gaps longer than `maxGap`.
    func crossings(times tt: [Double], u uu: [Double], target: Double) -> [(time: Double, lap: Int)] {
        var out: [(time: Double, lap: Int)] = []
        guard tt.count > 1 else { return [] }
        for k in 1..<tt.count {
            if tt[k] - tt[k - 1] > config.maxGap { continue }
            let lo = uu[k - 1], hi = uu[k]
            var n = (lo - target).rounded(.down) + 1
            while n + target <= hi {
                let time = tt[k - 1] + (tt[k] - tt[k - 1]) * (n + target - lo) / max(hi - lo, 1e-9)
                out.append((time: time, lap: Int(n)))
                n += 1
            }
        }
        return out
    }

    /// Extends u to the start and end of the recording, only to count the laps.
    ///
    /// Localization may not cover the edges and miss a finish line crossing.
    /// Missing positions are estimated with the average speed of the nearest 5 s.
    func extendToEdges(track: Track, startTime: Double, endTime: Double, horizon: Double = 20)
        -> (times: [Double], u: [Double]) {
        let span = Int(5 / config.step), step = config.step
        guard let first = track.u.firstIndex(where: \.isFinite),
              let last = track.u.lastIndex(where: \.isFinite),
              last - first >= span else { return track.localized }
        var times = Array(track.times[first...last]), u = Array(track.u[first...last])

        if u.suffix(span + 1).allSatisfy(\.isFinite), endTime - config.context - times.last! <= horizon {
            let k = times.count - 1
            let speed = (u[k] - u[k - span]) / (times[k] - times[k - span])
            var time = times[k] + step
            while time <= endTime + 1e-9 {
                times.append(time); u.append(u[k] + speed * (time - times[k])); time += step
            }
        }
        if u.prefix(span + 1).allSatisfy(\.isFinite), times[0] - (startTime + config.context) <= horizon {
            let speed = (u[span] - u[0]) / (times[span] - times[0])
            var before: [(Double, Double)] = []
            var time = times[0] - step
            while time >= startTime - 1e-9 {
                before.append((time, u[0] + speed * (time - times[0]))); time -= step
            }
            times = before.reversed().map { $0.0 } + times
            u = before.reversed().map { $0.1 } + u
        }
        let keep = u.indices.filter { u[$0].isFinite }
        return (keep.map { times[$0] }, keep.map { u[$0] })
    }

    /// Runs the whole localization, from the steering signal to u(t).
    ///
    /// - Parameter theta: steering in radians at `config.fs`.
    /// - Returns: `nil` if the lap duration can't be estimated.
    func run(startTime: Double, theta: [Double]) -> Track? {
        let signal = localizationSignal(theta: theta)
        guard let lapSeconds = lapPeriod(signal: signal) else { return nil }
        let estimates = localize(startTime: startTime, signal: signal, lapSeconds: lapSeconds)
        let u = track(times: estimates.times, phases: estimates.phases,
                      corrs: estimates.corrs, lapSeconds: lapSeconds)
        return Track(times: estimates.times, u: u, lapSeconds: lapSeconds)
    }
}

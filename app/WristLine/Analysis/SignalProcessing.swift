import Accelerate
import Foundation

/// Signal processing, ported from the Python pipeline.
///
/// The model is trained on the output of numpy and scipy, so edges and initial states
/// have to match theirs. `ParityTests` checks it.
enum DSP {
    // MARK: - Filters

    struct Biquad {
        let b: [Double]   // b0, b1, b2
        let a: [Double]   // 1, a1, a2

        /// Coefficients of a 2nd order Butterworth, like scipy's `butter(2, cutoff / (fs / 2))`.
        static func butter2(cutoff: Double, fs: Double) -> Biquad {
            let k = tan(Double.pi * cutoff / fs)
            let k2 = k * k
            let norm = 1 / (1 + 2.0.squareRoot() * k + k2)
            let a1 = 2 * (k2 - 1) * norm
            let a2 = (1 - 2.0.squareRoot() * k + k2) * norm
            return Biquad(b: [k2 * norm, 2 * k2 * norm, k2 * norm], a: [1, a1, a2])
        }

        /// Steady-state initial condition, so the filter has no transient at the start.
        var steadyStateZi: (Double, Double) {
            // (I - companion(a).T) zi = b[1:] - a[1:] * b[0]
            let m00 = 1 + a[1], m01 = -1.0
            let m10 = a[2], m11 = 1.0
            let r0 = b[1] - a[1] * b[0]
            let r1 = b[2] - a[2] * b[0]
            let det = m00 * m11 - m01 * m10
            return ((r0 * m11 - m01 * r1) / det, (m00 * r1 - m10 * r0) / det)
        }

        /// Applies the filter in transposed direct form II, like `lfilter`.
        func run(_ x: [Double], zi: (Double, Double)) -> [Double] {
            var z0 = zi.0, z1 = zi.1
            var y = [Double](repeating: 0, count: x.count)
            let b0 = b[0], b1 = b[1], b2 = b[2], a1 = a[1], a2 = a[2]
            for i in 0..<x.count {
                let xi = x[i]
                let yi = b0 * xi + z0
                z0 = b1 * xi - a1 * yi + z1
                z1 = b2 * xi - a2 * yi
                y[i] = yi
            }
            return y
        }

        /// Forward-backward filter like scipy's `filtfilt`, without phase delay.
        ///
        /// The edges are extended by 9 samples, as in scipy.
        func filtfilt(_ x: [Double]) -> [Double] {
            let padlen = 9
            guard x.count > padlen else { return x }
            let n = x.count
            var ext = [Double]()
            ext.reserveCapacity(n + 2 * padlen)
            for i in stride(from: padlen, through: 1, by: -1) { ext.append(2 * x[0] - x[i]) }
            ext.append(contentsOf: x)
            for i in 1...padlen { ext.append(2 * x[n - 1] - x[n - 1 - i]) }

            let zi = steadyStateZi
            let forward = run(ext, zi: (zi.0 * ext[0], zi.1 * ext[0]))
            let reversed = Array(forward.reversed())
            let backward = run(reversed, zi: (zi.0 * reversed[0], zi.1 * reversed[0]))
            let restored = Array(backward.reversed())
            return Array(restored[padlen..<(padlen + n)])
        }
    }

    static func lowPass(_ x: [Double], cutoff: Double, fs: Double) -> [Double] {
        Biquad.butter2(cutoff: cutoff, fs: fs).filtfilt(x)
    }

    // MARK: - Array

    /// Index `j` such that `xp[j] <= x < xp[j+1]`.
    private static func bracket(_ x: Double, _ xp: [Double]) -> Int {
        var lo = 0, hi = xp.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if xp[mid] <= x { lo = mid } else { hi = mid }
        }
        return lo
    }

    static func interp(_ x: Double, _ xp: [Double], _ fp: [Double]) -> Double {
        let last = xp.count - 1
        if x.isNaN { return x }
        if x <= xp[0] { return fp[0] }
        if x >= xp[last] { return fp[last] }
        let j = bracket(x, xp)
        let slope = (fp[j + 1] - fp[j]) / (xp[j + 1] - xp[j])
        var result = slope * (x - xp[j]) + fp[j]
        if result.isNaN {
            result = slope * (x - xp[j + 1]) + fp[j + 1]
            if result.isNaN && fp[j] == fp[j + 1] { result = fp[j] }
        }
        return result
    }

    /// Linear interpolation like `np.interp`, with increasing `xp`.
    ///
    /// If `xs` is increasing too, the binary search isn't repeated for every point.
    static func interp(_ xs: [Double], _ xp: [Double], _ fp: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: xs.count)
        let last = xp.count - 1
        var j = 0
        for (i, x) in xs.enumerated() {
            if x <= xp[0] { out[i] = fp[0]; continue }
            if x >= xp[last] { out[i] = fp[last]; continue }
            while j + 1 < last && xp[j + 1] <= x { j += 1 }
            if xp[j] > x { j = bracket(x, xp) }
            let slope = (fp[j + 1] - fp[j]) / (xp[j + 1] - xp[j])
            out[i] = slope * (x - xp[j]) + fp[j]
        }
        return out
    }

    /// `count` points between 0 and 1, the last one exactly 1.
    static func unitLinspace(_ count: Int) -> [Double] {
        guard count > 1 else { return [0] }
        let step = 1.0 / Double(count - 1)
        var out = (0..<count).map { Double($0) * step }
        out[count - 1] = 1
        return out
    }

    static func mean(_ x: ArraySlice<Double>) -> Double {
        x.isEmpty ? .nan : x.reduce(0, +) / Double(x.count)
    }

    static func mean(_ x: [Double]) -> Double { mean(x[...]) }

    /// Population standard deviation (ddof = 0), like `np.std`.
    static func std(_ x: ArraySlice<Double>) -> Double {
        let m = mean(x)
        return (x.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(x.count)).squareRoot()
    }

    static func median(_ x: [Double]) -> Double {
        guard !x.isEmpty else { return .nan }
        let s = x.sorted()
        let mid = s.count / 2
        return s.count % 2 == 0 ? (s[mid - 1] + s[mid]) / 2 : s[mid]
    }

    /// Percentile `q` (0-100) with linear interpolation, like `np.percentile`.
    static func percentile(_ x: [Double], _ q: Double) -> Double {
        guard !x.isEmpty else { return .nan }
        let s = x.sorted()
        let position = q / 100 * Double(s.count - 1)
        let lo = Int(position.rounded(.down))
        let hi = min(lo + 1, s.count - 1)
        let frac = position - Double(lo)
        return s[lo] + (s[hi] - s[lo]) * frac
    }

    static func dot(_ a: UnsafePointer<Double>, _ b: UnsafePointer<Double>, count: Int) -> Double {
        var result = 0.0
        vDSP_dotprD(a, 1, b, 1, &result, vDSP_Length(count))
        return result
    }

    /// Correlation in valid mode, like `np.correlate`.
    ///
    /// `vDSP_convD` with a positive stride computes the correlation, not the convolution.
    static func correlateValid(_ signal: [Double], _ kernel: [Double]) -> [Double] {
        let outCount = signal.count - kernel.count + 1
        guard outCount > 0 else { return [] }
        var out = [Double](repeating: 0, count: outCount)
        vDSP_convD(signal, 1, kernel, 1, &out, 1, vDSP_Length(outCount), vDSP_Length(kernel.count))
        return out
    }

    // MARK: - Steering wheel

    /// Wrist rotation axis, from the PCA of the gyroscope in the first `pcaSeconds` seconds.
    ///
    /// At the start the driver does little else than steer, so the main component is the wrist axis
    /// and it doesn't matter how the Watch is worn.
    /// - Returns: unit vector in the Watch frame, with arbitrary direction.
    static func steeringAxis(t: [Double], gyroX: [Double], gyroY: [Double], gyroZ: [Double],
                             pcaSeconds: Double) -> [Double] {
        let first = t.indices.filter { t[$0] - t[0] <= pcaSeconds }
        let mx = first.reduce(0) { $0 + gyroX[$1] } / Double(first.count)
        let my = first.reduce(0) { $0 + gyroY[$1] } / Double(first.count)
        let mz = first.reduce(0) { $0 + gyroZ[$1] } / Double(first.count)
        var cov = [[Double]](repeating: [0, 0, 0], count: 3)
        for i in first {
            let v = [gyroX[i] - mx, gyroY[i] - my, gyroZ[i] - mz]
            for r in 0..<3 { for c in 0..<3 { cov[r][c] += v[r] * v[c] } }
        }
        return principalAxis(cov)
    }

    /// Steering rate in rad/s, the gyroscope projected on the wrist axis.
    ///
    /// The direction is set using the CoreMotion roll.
    static func steeringRate(
        t: [Double], gyroX: [Double], gyroY: [Double], gyroZ: [Double], roll: [Double],
        pcaSeconds: Double
    ) -> [Double] {
        let first = t.indices.filter { t[$0] - t[0] <= pcaSeconds }
        let axis = steeringAxis(t: t, gyroX: gyroX, gyroY: gyroY, gyroZ: gyroZ, pcaSeconds: pcaSeconds)
        var rate = t.indices.map { axis[0] * gyroX[$0] + axis[1] * gyroY[$0] + axis[2] * gyroZ[$0] }

        let rollRate = gradient(unwrap(roll), t)
        if pearson(first.map { rate[$0] }, first.map { rollRate[$0] }) < 0 {
            rate = rate.map { -$0 }
        }
        return rate
    }

    /// Steering wheel angle from the rotation of gravity around the wrist axis.
    ///
    /// The steering column is tilted, so gravity as seen by the Watch rotates with the wheel
    /// and the angle doesn't drift like the integral of the gyroscope.
    /// Zero is the session median (most of the time the car goes straight), the direction comes from `rate`.
    /// - Returns: angle in radians for each time in `grid`.
    static func steeringAngleGravity(
        t: [Double], gyroX: [Double], gyroY: [Double], gyroZ: [Double],
        gravityX: [Double], gravityY: [Double], gravityZ: [Double],
        grid: [Double], rate: [Double], pcaSeconds: Double
    ) -> [Double] {
        let axis = steeringAxis(t: t, gyroX: gyroX, gyroY: gyroY, gyroZ: gyroZ, pcaSeconds: pcaSeconds)
        let (e1, e2) = planeBasis(axis)
        let phi = unwrap(t.indices.map { i in
            atan2(gravityX[i] * e2[0] + gravityY[i] * e2[1] + gravityZ[i] * e2[2],
                  gravityX[i] * e1[0] + gravityY[i] * e1[1] + gravityZ[i] * e1[2])
        })
        var angle = interp(grid, t, phi)
        let center = median(angle)
        angle = angle.map { $0 - center }
        if pearson(uniformGradient(angle), rate) < 0 {
            angle = angle.map { -$0 }
        }
        return angle
    }

    /// Basis of the plane perpendicular to the wrist axis.
    ///
    /// Starts from the Cartesian axis least aligned with `axis`, otherwise the projection degenerates.
    static func planeBasis(_ axis: [Double]) -> (e1: [Double], e2: [Double]) {
        let k = (0..<3).min { abs(axis[$0]) < abs(axis[$1]) } ?? 0
        var ref = [0.0, 0.0, 0.0]
        ref[k] = 1
        let along = ref[0] * axis[0] + ref[1] * axis[1] + ref[2] * axis[2]
        var e1 = (0..<3).map { ref[$0] - along * axis[$0] }
        let norm = (e1[0] * e1[0] + e1[1] * e1[1] + e1[2] * e1[2]).squareRoot()
        e1 = e1.map { $0 / norm }
        let e2 = [axis[1] * e1[2] - axis[2] * e1[1],
                  axis[2] * e1[0] - axis[0] * e1[2],
                  axis[0] * e1[1] - axis[1] * e1[0]]
        return (e1, e2)
    }

    /// Wrist gain, the rotation measured between the straight pose and the quarter turns divided by `target` (90°).
    ///
    /// Only the last `hold` seconds of each pose are used, with the wrist still.
    /// - Returns: `nil` if a pose is missing or the value is outside `range`.
    static func calibrationGain(
        t: [Double], gravityX: [Double], gravityY: [Double], gravityZ: [Double], phase: [Int],
        axis: [Double], target: Double, hold: Double, range: ClosedRange<Double>
    ) -> Double? {
        let quarters = [2, 3].filter { k in phase.contains(k) }
        guard phase.contains(1), !quarters.isEmpty else { return nil }
        let (e1, e2) = planeBasis(axis)
        let phi = unwrap(t.indices.map { i in
            atan2(gravityX[i] * e2[0] + gravityY[i] * e2[1] + gravityZ[i] * e2[2],
                  gravityX[i] * e1[0] + gravityY[i] * e1[1] + gravityZ[i] * e1[2])
        })
        func held(_ k: Int) -> Double {
            let idx = t.indices.filter { phase[$0] == k }
            let end = t[idx.last!]
            return median(idx.filter { t[$0] >= end - hold }.map { phi[$0] })
        }
        let straight = held(1)
        let turned = quarters.map { abs((held($0) - straight) * 180 / .pi) }
        let gain = turned.reduce(0, +) / Double(turned.count) / target
        return range.contains(gain) ? gain : nil
    }

    /// Slow steering divided by its 95th percentile, about ±1 in every session.
    static func normalizedSteering(_ theta: [Double], cutoff: Double, fs: Double) -> [Double] {
        let slow = lowPass(theta, cutoff: cutoff, fs: fs)
        let scale = percentile(slow.map(abs), 95)
        return slow.map { $0 / scale }
    }

    // MARK: - Other

    /// Main eigenvector of a symmetric 3x3 matrix, using Jacobi.
    private static func principalAxis(_ matrix: [[Double]]) -> [Double] {
        var a = matrix
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<50 {
            var p = 0, q = 1
            for (r, c) in [(0, 2), (1, 2)] where abs(a[r][c]) > abs(a[p][q]) { (p, q) = (r, c) }
            if abs(a[p][q]) < 1e-15 { break }
            let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
            let tt = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
            let c = 1 / (tt * tt + 1).squareRoot(), s = tt * c
            for k in 0..<3 {
                let akp = a[k][p], akq = a[k][q]
                a[k][p] = c * akp - s * akq
                a[k][q] = s * akp + c * akq
            }
            for k in 0..<3 {
                let apk = a[p][k], aqk = a[q][k]
                a[p][k] = c * apk - s * aqk
                a[q][k] = s * apk + c * aqk
            }
            for k in 0..<3 {
                let vkp = v[k][p], vkq = v[k][q]
                v[k][p] = c * vkp - s * vkq
                v[k][q] = s * vkp + c * vkq
            }
        }
        let best = (0..<3).max { a[$0][$0] < a[$1][$1] } ?? 0
        return [v[0][best], v[1][best], v[2][best]]
    }

    private static func unwrap(_ x: [Double]) -> [Double] {
        guard x.count > 1 else { return x }
        var out = x
        var correction = 0.0
        for i in 1..<x.count {
            let d = x[i] - x[i - 1]
            var dd = (d + .pi).truncatingRemainder(dividingBy: 2 * .pi)
            if dd < 0 { dd += 2 * .pi }
            dd -= .pi
            if dd == -.pi && d > 0 { dd = .pi }
            if abs(d) >= .pi { correction += dd - d }
            out[i] = x[i] + correction
        }
        return out
    }

    /// Derivative with non-uniform step, using central differences like `np.gradient`.
    private static func gradient(_ f: [Double], _ t: [Double]) -> [Double] {
        let n = f.count
        guard n > 1 else { return [Double](repeating: 0, count: n) }
        var g = [Double](repeating: 0, count: n)
        g[0] = (f[1] - f[0]) / (t[1] - t[0])
        g[n - 1] = (f[n - 1] - f[n - 2]) / (t[n - 1] - t[n - 2])
        if n > 2 {
            for i in 1..<(n - 1) {
                let hs = t[i] - t[i - 1], hd = t[i + 1] - t[i]
                g[i] = (hs * hs * f[i + 1] - hd * hd * f[i - 1] + (hd * hd - hs * hs) * f[i])
                    / (hs * hd * (hd + hs))
            }
        }
        return g
    }

    private static func uniformGradient(_ f: [Double]) -> [Double] {
        let n = f.count
        guard n > 1 else { return [Double](repeating: 0, count: n) }
        var g = [Double](repeating: 0, count: n)
        g[0] = f[1] - f[0]
        g[n - 1] = f[n - 1] - f[n - 2]
        if n > 2 { for i in 1..<(n - 1) { g[i] = (f[i + 1] - f[i - 1]) / 2 } }
        return g
    }

    /// Pearson correlation. Only the sign is needed.
    private static func pearson(_ a: [Double], _ b: [Double]) -> Double {
        let ma = mean(a), mb = mean(b)
        var sab = 0.0, saa = 0.0, sbb = 0.0
        for i in a.indices {
            sab += (a[i] - ma) * (b[i] - mb)
            saa += (a[i] - ma) * (a[i] - ma)
            sbb += (b[i] - mb) * (b[i] - mb)
        }
        return sab / (saa * sbb).squareRoot()
    }
}

import Foundation
import Testing
@testable import WristLineCore

/// The model is trained in Python and runs in Swift, so the two pipelines must give the same numbers.
@Suite struct ParityTests {
    let expected: Fixtures.Parity

    init() throws { expected = try Fixtures.parity() }

    @Test func signalProcessingMatchesSciPy() {
        let signal = expected.signal
        #expect(maxDifference(DSP.lowPass(signal.input, cutoff: 5, fs: 50), signal.lowpass) < 1e-9)
        #expect(abs(DSP.percentile(signal.input, 95) - signal.percentile95) < 1e-9)
        #expect(maxDifference(DSP.correlateValid(signal.input, Array(signal.input[10..<30])), signal.correlation) < 1e-9)
        let times = signal.input.indices.map { Double($0) }
        #expect(maxDifference(DSP.interp([-1, 0.5, 7.25, 80], times, signal.input), signal.interpolated) < 1e-9)
    }

    @Test func wholeAnalysisMatchesPython() throws {
        let result = try #require(try SyntheticDrive(model: Fixtures.model()).analyze())
        try #require(result.corners.count == expected.passes.count)
        for (pass, python) in zip(result.corners, expected.passes) {
            #expect(pass.lap == python.lap)
            #expect(pass.corner == python.corner)
            #expect(abs((pass.understeerBalance ?? .nan) - python.understeer) < 0.05)
            #expect(abs((pass.oversteerBalance ?? .nan) - python.oversteer) < 0.05)
            #expect(abs(pass.cleanValue - python.score) < 0.05)
        }
    }
}

import Foundation
import Testing
@testable import WristLineCore

@Suite struct CalibrationTests {

    /// Straight, right and left, two seconds each, for a wrist that turns less than the wheel.
    private func gain(measuredQuarter: Double, phases: [Int] = [1, 2, 3]) -> Double? {
        let phase = phases.flatMap { Array(repeating: $0, count: 200) }
        let angles = phase.map { phase -> Double in
            switch phase {
            case 2: measuredQuarter * .pi / 180
            case 3: -measuredQuarter * .pi / 180
            default: 0
            }
        }
        return DSP.calibrationGain(
            t: phase.indices.map { Double($0) / 100 },
            gravityX: angles.map { _ in -0.3 },
            gravityY: angles.map { 0.954 * sin($0) },
            gravityZ: angles.map { -0.954 * cos($0) },
            phase: phase, axis: [1, 0, 0], target: 90, hold: 1.5, range: 0.7...1.3
        )
    }

    @Test func measuresTheWristGain() throws {
        #expect(abs(try #require(gain(measuredQuarter: 72)) - 0.8) < 1e-9)
    }

    @Test func implausibleGainIsRejected() {
        #expect(gain(measuredQuarter: 30) == nil)
    }

    @Test func missingPoseIsRejected() {
        #expect(gain(measuredQuarter: 72, phases: [2, 3]) == nil)
        #expect(gain(measuredQuarter: 72, phases: [1]) == nil)
    }

    @Test func steerScaleCorrectsGainAndRatio() throws {
        let model = try Fixtures.model()
        let reference = model.config.referenceSteerRatio
        #expect(abs(model.steerScale(gain: 0.8, steerRatio: reference) - 1.25) < 1e-9)
        #expect(abs(model.steerScale(gain: 1, steerRatio: 2 * reference) - 0.5) < 1e-9)
    }

    @Test func missingCalibrationUsesTheTypicalGain() throws {
        let model = try Fixtures.model()
        let typical = try #require(model.defaultGain)
        #expect(abs(model.steerScale(gain: nil, steerRatio: nil) - 1 / typical) < 1e-9)
    }
}

import Foundation
import Testing
@testable import WristLineCore

@Suite struct TrackLocalizerTests {
    let localizer: TrackLocalizer

    init() throws {
        let model = try Fixtures.model()
        let template = try #require(model.circuits["monza"])
        localizer = TrackLocalizer(config: model.config, template: template)
    }

    /// Estimates every `step` seconds for a car at constant pace.
    private func run(from start: Double, seconds: Double, phase: Double, lap: Double) -> (times: [Double], phases: [Double]) {
        let times = Array(stride(from: start, to: start + seconds, by: localizer.config.step))
        return (times, times.map { (phase + ($0 - start) / lap).truncatingRemainder(dividingBy: 1) })
    }

    private func follow(_ first: (times: [Double], phases: [Double]),
                        _ second: (times: [Double], phases: [Double]), lap: Double) -> [Double] {
        let times = first.times + second.times
        return localizer.track(times: times, phases: first.phases + second.phases,
                               corrs: times.map { _ in 1 }, lapSeconds: lap)
    }

    @Test func positionKeepsGrowingAcrossTheFinishLine() throws {
        let lap = 100.0
        let u = follow(run(from: 0, seconds: 60, phase: 0.7, lap: lap),
                       run(from: 60, seconds: 60, phase: 0.3, lap: lap), lap: lap)
        #expect(zip(u, u.dropFirst()).allSatisfy { $0 < $1 })
        #expect(abs(try #require(u.last) - 1.895) < 1e-6)
    }

    @Test func timeLostInACrashDoesNotAddLaps() throws {
        let lap = 100.0
        let u = follow(run(from: 0, seconds: 60, phase: 0, lap: lap),
                       run(from: 90, seconds: 60, phase: 0.65, lap: lap), lap: lap)
        #expect(abs(try #require(u.last) - 1.245) < 1e-6)
    }

    @Test func impossibleJumpAheadIsDropped() {
        let lap = 100.0
        let before = run(from: 0, seconds: 60, phase: 0, lap: lap)
        let u = follow(before, run(from: 65, seconds: 60, phase: 0.95, lap: lap), lap: lap)
        #expect(u.dropFirst(before.times.count).allSatisfy { $0.isNaN })
    }

    @Test func crossingsSkipGapsInTheData() {
        let times = [0.0, 1, 2, 10, 11], u = [0.98, 1.01, 1.02, 2.05, 2.06]
        let crossings = localizer.crossings(times: times, u: u, target: 0)
        #expect(crossings.map { $0.lap } == [1])
    }
}

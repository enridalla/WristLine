import Foundation
import Testing
@testable import WristLineCore

@Suite struct SessionResultTests {

    private func pass(corner: Int = 1, lap: Int = 1, sector: Int = 1, understeer: Double = 0, oversteer: Double = 0,
                      balance: Double = 0, evaluable: Bool = true, profile: [Double]? = [0]) -> SessionResult.CornerPass {
        SessionResult.CornerPass(
            index: lap * 100 + corner, lap: lap, corner: corner, sector: sector, duration: 3, evaluable: evaluable,
            understeer: understeer >= SessionResult.tooMuch, oversteer: oversteer >= SessionResult.tooMuch,
            profile: profile, understeerBalance: balance, oversteerBalance: 0,
            understeerSeverity: understeer, oversteerSeverity: oversteer
        )
    }

    private func result(_ corners: [SessionResult.CornerPass]) -> SessionResult {
        SessionResult(circuitKey: "monza", lapSeconds: 110, mapCornerCount: 10, cornerSpans: [], laps: [], corners: corners)
    }

    @Test func cleanCornerIsWorthOne() {
        #expect(SessionResult.passValue(understeerSeverity: 0, oversteerSeverity: 0) == 1)
    }

    @Test func valueDropsWithSeverity() {
        let values = [0.25, 0.5, 1, 2].map { SessionResult.passValue(understeerSeverity: $0, oversteerSeverity: 0) }
        #expect(zip(values, values.dropFirst()).allSatisfy { $0 > $1 })
    }

    @Test func scoreNeedsFiveEvaluatedCorners() {
        let four = (1...4).map { pass(corner: $0) }
        #expect(result(four + [pass(corner: 5, evaluable: false)]).cleanPercent == nil)
        #expect(result(four + [pass(corner: 5)]).cleanPercent == 100)
    }

    @Test func bestPassPrefersTheScoreThenTheBalance() {
        let slide = pass(lap: 1, oversteer: 1)
        let clean = pass(lap: 2, balance: 0.8)
        let cleaner = pass(lap: 3, balance: 0.2)
        let withoutProfile = pass(lap: 4, profile: nil)
        #expect(SessionResult.bestPass([slide, clean, cleaner, withoutProfile])?.lap == 3)
    }

    @Test func cornersAreSummarizedOverTheLaps() throws {
        let summary = try #require(result([pass(lap: 1, oversteer: 1), pass(lap: 2)]).cornerSummaries.first)
        #expect(summary.evaluated == 2)
        #expect(summary.oversteer == 1)
        #expect(abs(summary.problemShare - (1 - exp(-1)) / 2) < 1e-9)
    }

    @Test func demoSessionsHaveAScoreAndNoHeartRate() throws {
        let sessions = try Fixtures.demoSessions()
        #expect(!sessions.isEmpty)
        for session in sessions {
            #expect(session.wasAnalyzed)
            #expect(session.heartRateAverage == nil && session.heartRateSeries == nil)
            #expect(session.laps.allSatisfy { $0.heartRateAverage == nil })
        }
    }
}

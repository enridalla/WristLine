import Foundation
@testable import WristLineCore

/// Files read from the repository, so the tests use the same model the app ships.
enum Fixtures {
    private static let testsFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    private static let resources = testsFolder
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("app/WristLine/Resources")

    static func model() throws -> WristLineModel {
        try WristLineModel.load(from: resources.appendingPathComponent("wristline_model.json"))
    }

    static func demoSessions() throws -> [DrivingSession] {
        let data = try Data(contentsOf: resources.appendingPathComponent("demo_sessions.json"))
        return try JSONDecoder().decode([DrivingSession].self, from: data)
    }

    /// Values computed in Python by analysis/tests/synthetic.py.
    struct Parity: Decodable {
        struct Signal: Decodable {
            let input: [Double]
            let lowpass: [Double]
            let percentile95: Double
            let correlation: [Double]
            let interpolated: [Double]
        }
        struct Pass: Decodable {
            let lap: Int
            let corner: Int
            let understeer: Double
            let oversteer: Double
            let score: Double
        }
        let signal: Signal
        let passes: [Pass]
    }

    static func parity() throws -> Parity {
        let data = try Data(contentsOf: testsFolder.appendingPathComponent("Fixtures/parity.json"))
        return try JSONDecoder().decode(Parity.self, from: data)
    }
}

/// Largest difference between two arrays, infinite if the lengths differ.
func maxDifference(_ a: [Double], _ b: [Double]) -> Double {
    guard a.count == b.count else { return .infinity }
    return zip(a, b).map { abs($0 - $1) }.max() ?? 0
}

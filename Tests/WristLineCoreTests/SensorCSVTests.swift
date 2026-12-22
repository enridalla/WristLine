import Foundation
import Testing
@testable import WristLineCore

@Suite struct SensorCSVTests {
    private let columns = ["timestamp", "userAccelX", "userAccelY", "userAccelZ", "gyroX", "gyroY", "gyroZ",
                           "attRoll", "gravityX", "gravityY", "gravityZ", "calibrationPhase", "steerRatio"]

    private func parse(columns: [String], times: [Double], extraLines: [String] = []) throws -> SensorCSV.Parsed? {
        let rows = times.map { time in
            columns.map { column in
                switch column {
                case "timestamp": String(time)
                case "gyroX": "0.5"
                case "calibrationPhase": time < 0.3 ? "1" : "0"
                case "steerRatio": "13"
                default: "0"
                }
            }.joined(separator: ",")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).csv")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = ([columns.joined(separator: ",")] + rows + extraLines).joined(separator: "\n")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return SensorCSV.parse(fileURL: url)
    }

    private let times = (0..<100).map { Double($0) / 100 }

    @Test func columnOrderDoesNotMatter() throws {
        let data = try #require(try parse(columns: columns.reversed(), times: times))
        #expect(data.count == 100)
        #expect(data.gyroX.allSatisfy { $0 == 0.5 })
        #expect(data.steerRatio == 13)
    }

    @Test func missingColumnIsRejected() throws {
        #expect(try parse(columns: columns.filter { $0 != "gyroX" }, times: times) == nil)
    }

    @Test func tooFewSamplesAreRejected() throws {
        #expect(try parse(columns: columns, times: Array(times.prefix(49))) == nil)
    }

    @Test func timesAreSortedAndUnique() throws {
        let data = try #require(try parse(columns: columns, times: times.reversed() + times))
        #expect(data.timestamps == times)
    }

    @Test func brokenRowsAreSkipped() throws {
        let data = try #require(try parse(columns: columns, times: times, extraLines: ["1.5,0,0", "x,y,z"]))
        #expect(data.count == 100)
    }

    @Test func drivingStartsAfterTheLastPose() throws {
        let data = try #require(try parse(columns: columns, times: times))
        let (driving, poses) = SessionAnalysisPipeline.splitCalibration(data)
        #expect(driving.timestamps.first == 0.3)
        #expect(poses?.count == 30)
    }
}

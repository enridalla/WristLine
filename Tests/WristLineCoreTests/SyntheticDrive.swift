import Foundation
@testable import WristLineCore

/// The same made-up drive as analysis/tests/synthetic.py, keep the two in sync.
struct SyntheticDrive {
    static let track = "monza"
    static let sensorHz = 100.0
    static let startPhase = 0.5
    static let laps = 4.2
    static let amplitude = 90 * Double.pi / 180
    static let slideCorner = 3
    static let slideLap = 2.0
    static let slideDepth = 80 * Double.pi / 180
    static let slideWidth = 0.25

    let model: WristLineModel
    let template: WristLineModel.CircuitTemplate
    let time: [Double]
    let wheel: [Double]
    /// True laps completed + lap fraction.
    let position: [Double]

    init(model: WristLineModel) throws {
        guard let template = model.circuits[Self.track],
              let corner = template.corners.first(where: { $0.id == Self.slideCorner }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let lap = template.lapSeconds
        let time = (0..<Int(Self.laps * lap * Self.sensorHz)).map { Double($0) / Self.sensorHz }
        let position = time.map { Self.startPhase + $0 / lap }
        let typical = position.map { Self.amplitude * Self.steering(template.steering, at: $0) }

        let middle = Self.slideLap + (corner.start + corner.end) / 2
        let atSlide = typical[Int((middle - Self.startPhase) * lap * Self.sensorHz)]
        let direction: Double = atSlide < 0 ? -1 : 1

        self.model = model
        self.template = template
        self.time = time
        self.position = position
        self.wheel = zip(typical, position).map { angle, position in
            let distance = (position - middle) * lap / Self.slideWidth
            return angle - direction * Self.slideDepth * exp(-0.5 * distance * distance)
        }
    }

    private static func steering(_ values: [Double], at position: Double) -> Double {
        let index = position.truncatingRemainder(dividingBy: 1) * Double(values.count)
        let whole = Int(index), fraction = index - Double(whole)
        return values[whole % values.count] * (1 - fraction) + values[(whole + 1) % values.count] * fraction
    }

    /// The wrist turns around x, on a tilted steering column.
    var recording: SensorCSV.Parsed {
        let zeros = [Double](repeating: 0, count: time.count)
        let last = time.count - 1
        let rate = time.indices.map { i -> Double in
            let before = max(i - 1, 0), after = min(i + 1, last)
            return (wheel[after] - wheel[before]) / (time[after] - time[before])
        }
        return SensorCSV.Parsed(
            timestamps: time,
            userAccelX: zeros, userAccelY: zeros, userAccelZ: zeros,
            gyroX: rate, gyroY: zeros, gyroZ: zeros,
            roll: wheel,
            gravityX: zeros.map { _ in -0.3 },
            gravityY: wheel.map { 0.954 * sin($0) },
            gravityZ: wheel.map { -0.954 * cos($0) },
            heartRate: zeros, heartRateUpdatedAt: zeros
        )
    }

    func analyze() -> SessionResult? {
        SessionAnalysisPipeline.analyze(data: recording, model: model, circuitKey: Self.track,
                                        template: template, heartRate: nil)
    }
}

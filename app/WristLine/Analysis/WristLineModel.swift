import Foundation

/// Model exported by the Python pipeline.
///
/// estimated degrees = corner term + slope × Watch measure,
/// with one slope per phenomenon and one term per corner.
struct WristLineModel: Codable {
    let config: Config
    /// Slope per phenomenon, keys "understeer" and "oversteer".
    let slope: [String: Double]
    /// Template per track, key `ACCTrack.modelKey` (e.g. "monza").
    let circuits: [String: CircuitTemplate]
    /// Typical wrist gain (median of the training set), for sessions without a valid calibration.
    let defaultGain: Double?

    /// The config.py parameters the app needs.
    struct Config: Codable {
        let fs: Double
        let axisSeconds: Double
        let slowHz: Double
        let cornerHz: Double
        let locFs: Double
        let context: Double
        let step: Double
        let lapSearch: [Double]
        let minSimilarity: Double
        let minRun: Double
        let maxGap: Double
        let maxPace: Double
        let locTolerance: Double
        let middle: [Double]
        let cornerMargin: Double
        let profilePoints: Int
        let understeerDeadzone: Double
        let understeerScale: Double
        let oversteerDeadzone: Double
        let oversteerScale: Double
        let noticeable: Double
        let tooMuch: Double
        let calibrationTarget: Double
        let calibrationHold: Double
        let calibrationGainRange: [Double]
        let referenceSteerRatio: Int
    }

    struct CircuitTemplate: Codable {
        /// Duration of the typical lap, in seconds.
        let lapSeconds: Double
        /// Normalized steering of the typical lap, used by `TrackLocalizer`.
        let steering: [Double]
        let corners: [Corner]
        /// Phase (time) → position on track (space), for the map. Comes from ACC's `normalizedCarPosition`.
        let position: [Double]

        func lapPosition(atPhase phase: Double) -> Double {
            guard !position.isEmpty else { return phase }
            let index = min(max(Int((phase * Double(position.count)).rounded(.down)), 0), position.count - 1)
            return position[index]
        }
    }

    struct Corner: Codable, Identifiable, Hashable {
        let id: Int
        /// Start and end as a fraction of the lap, 0-1.
        let start: Double
        let end: Double
        let sector: Int
        /// Regression term for this corner, in degrees. nil if the training set had no valid passes.
        var understeerOffset: Double? = nil
        var oversteerOffset: Double? = nil
        /// Reference profile, median of the training set passes. Oversteer is how much less than this you steer.
        var reference: [Double]? = nil
    }

    static let resourceName = "wristline_model"

    static func load(from url: URL) throws -> WristLineModel {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let model = try decoder.decode(WristLineModel.self, from: Data(contentsOf: url))
        guard model.slope["understeer"] != nil, model.slope["oversteer"] != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return model
    }

    static func loadBundled(bundle: Bundle = .main) throws -> WristLineModel {
        guard let url = bundle.url(forResource: resourceName, withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try load(from: url)
    }

    var mappedCircuitKeys: Set<String> { Set(circuits.keys) }

    /// Factor that brings the steering back to the scale of the training set.
    ///
    /// Divides by the wrist gain and corrects the steering ratio
    /// (different ratio = more or fewer degrees of steering wheel).
    func steerScale(gain: Double?, steerRatio: Int?) -> Double {
        let reference = config.referenceSteerRatio
        var scale = 1.0
        if let gain = gain ?? defaultGain { scale /= gain }
        if let steerRatio, steerRatio > 0 { scale *= Double(reference) / Double(steerRatio) }
        return scale
    }

    // Safe to unwrap, `load(from:)` rejects a model without the two keys.
    var understeerSlope: Double { slope["understeer"]! }
    var oversteerSlope: Double { slope["oversteer"]! }
}

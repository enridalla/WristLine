import Foundation

/// Setup chosen on the iPhone and sent to the Watch.
///
/// Sent as a dictionary because WatchConnectivity only accepts property lists.
struct RecordingConfiguration: Equatable, Sendable {
    let track: String
    let car: String
    let category: String
    /// Steering ratio of the ACC setup.
    let steerRatio: Int
    /// Score of the last session on this track, shown by the Watch before starting.
    let lastScore: Int?
    let setupName: String
    let setupNotes: String
    /// Seconds since 1970, the most recent of two setups wins.
    let updatedAt: TimeInterval

    /// Steering ratio of the training set.
    static let referenceSteerRatio = 15
    /// Accepted range, outside it `referenceSteerRatio` is used.
    static let steerRatioRange = 8...20

    init(track: String, car: String, category: String,
         steerRatio: Int = RecordingConfiguration.referenceSteerRatio, lastScore: Int? = nil,
         setupName: String = "", setupNotes: String = "", updatedAt: TimeInterval) {
        self.track = track
        self.car = car
        self.category = category
        self.steerRatio = steerRatio
        self.lastScore = lastScore
        self.setupName = setupName
        self.setupNotes = setupNotes
        self.updatedAt = updatedAt
    }

    /// `nil` if track, car or date is missing, for example in a message that only carries the state.
    init?(payload: [String: Any]) {
        guard let track = payload["track"] as? String,
              let car = payload["car"] as? String,
              let updatedAt = payload["configurationUpdatedAt"] as? Double,
              !track.isEmpty, !car.isEmpty else { return nil }
        let ratio = payload["steerRatio"] as? Int ?? Self.referenceSteerRatio
        self.init(track: track, car: car,
                  category: payload["category"] as? String ?? "",
                  steerRatio: Self.steerRatioRange.contains(ratio) ? ratio : Self.referenceSteerRatio,
                  lastScore: payload["lastScore"] as? Int,
                  setupName: payload["setupName"] as? String ?? "",
                  setupNotes: payload["setupNotes"] as? String ?? "",
                  updatedAt: updatedAt)
    }

    var payload: [String: Any] {
        var payload: [String: Any] = ["track": track, "car": car, "category": category, "steerRatio": steerRatio,
                                      "setupName": setupName, "setupNotes": setupNotes,
                                      "configurationUpdatedAt": updatedAt]
        if let lastScore { payload["lastScore"] = lastScore }
        return payload
    }
}

/// CSV metadata, sent with the file and saved next to it as .metadata.json.
struct RecordingMetadata: Codable, Hashable, Sendable {
    /// Start of the recording, in seconds since 1970.
    let recordedAt: Double?
    let track: String?
    let car: String?

    var setupName: String? = nil
    var setupNotes: String? = nil

    init(recordedAt: Double?, track: String?, car: String?, setupName: String? = nil, setupNotes: String? = nil) {
        self.recordedAt = recordedAt
        self.track = track
        self.car = car
        self.setupName = setupName
        self.setupNotes = setupNotes
    }

    init(metadata: [String: Any]?) {
        self.init(recordedAt: metadata?["recordedAt"] as? Double,
                  track: metadata?["track"] as? String,
                  car: metadata?["car"] as? String,
                  setupName: metadata?["setupName"] as? String,
                  setupNotes: metadata?["setupNotes"] as? String)
    }

    var payload: [String: Any] {
        var payload: [String: Any] = [:]
        if let recordedAt { payload["recordedAt"] = recordedAt }
        if let track { payload["track"] = track }
        if let car { payload["car"] = car }
        if let setupName, !setupName.isEmpty { payload["setupName"] = setupName }
        if let setupNotes, !setupNotes.isEmpty { payload["setupNotes"] = setupNotes }
        return payload
    }
}

/// Keys of the live values the Watch sends to the iPhone.
enum LiveKey {
    /// 0-1, progress of the calibration pose.
    static let holdProgress = "holdProgress"
    static let heartRate = "heartRate"
    /// 0-1, progress of the file transfer to the iPhone.
    static let sendProgress = "sendProgress"
    /// File size, in MB.
    static let fileMegabytes = "fileMegabytes"
}

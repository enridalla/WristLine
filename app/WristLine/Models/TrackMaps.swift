import Foundation

/// Normalized track outline, longest side = 1.
///
/// If aligned, point i is at i/N of the lap from the finish line, and only then can corners be colored.
struct TrackMap: Codable {
    let width: Double
    let height: Double
    let aligned: Bool
    let points: [[Double]]
}

/// Track maps from track_maps.json.
///
/// Sources: f1-circuits (MIT), SIMRacingApps (Apache 2.0), OpenStreetMap contributors (ODbL).
/// Monza, Nurburgring GP and Red Bull Ring from ACC telemetry.
enum TrackMaps {
    /// Loaded once on first access, key = `ACCTrack.id`.
    ///
    /// If the file is missing the maps aren't shown but the app works.
    static let all: [String: TrackMap] = {
        guard let url = Bundle.main.url(forResource: "track_maps", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let maps = try? JSONDecoder().decode([String: TrackMap].self, from: data) else { return [:] }
        return maps
    }()

    static func map(forTrack name: String) -> TrackMap? {
        guard let id = ACCContent.track(named: name)?.id else { return nil }
        return all[id]
    }
}

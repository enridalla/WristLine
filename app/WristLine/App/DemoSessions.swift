import Foundation

/// Real sessions, already analyzed and without heart rate, so the app can be explored without a Watch.
enum DemoSessions {
    static func load(bundle: Bundle = .main) throws -> [DrivingSession] {
        guard let url = bundle.url(forResource: "demo_sessions", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([DrivingSession].self, from: Data(contentsOf: url))
    }
}

import Foundation
import Observation

/// JSON archive in Documents. There are few sessions, so they stay in memory and the file is rewritten on every change.
///
/// If the file is corrupted at launch, the backup is used.
@MainActor
@Observable
final class SessionStore {
    static let shared = SessionStore(
        directory: FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask)[0]
    )

    /// Most recent first.
    private(set) var sessions: [DrivingSession] = []
    private let archiveURL: URL
    private let backupURL: URL

    init(directory: URL) {
        archiveURL = directory.appendingPathComponent("sessions.json")
        backupURL = directory.appendingPathComponent("sessions.backup.json")
        load()
    }

    /// Used to import each CSV only once.
    func contains(sourceFileName: String) -> Bool {
        sessions.contains { $0.sourceFileName == sourceFileName }
    }

    /// Adds the sessions, replacing the ones that come from the same CSV.
    ///
    /// - Returns: `false` if saving fails, in which case nothing changes.
    @discardableResult
    func add(_ session: DrivingSession) -> Bool { add([session]) }

    @discardableResult
    func add(_ newSessions: [DrivingSession]) -> Bool {
        let sources = Set(newSessions.compactMap(\.sourceFileName))
        let kept = sessions.filter { session in
            session.sourceFileName.map { !sources.contains($0) } ?? true
        }
        return commit((kept + newSessions).sorted { $0.date > $1.date })
    }

    @discardableResult
    func delete(id: UUID) -> Bool {
        commit(sessions.filter { $0.id != id })
    }

    private func load() {
        if let archive = read(archiveURL) {
            sessions = archive.sessions.sorted { $0.date > $1.date }
            if !FileManager.default.fileExists(atPath: backupURL.path) {
                try? archive.data.write(to: backupURL, options: .atomic)
            }
        } else if let backup = read(backupURL) {
            sessions = backup.sessions.sorted { $0.date > $1.date }
            try? backup.data.write(to: archiveURL, options: .atomic)
        }
    }

    private func read(_ url: URL) -> (data: Data, sessions: [DrivingSession])? {
        guard let data = try? Data(contentsOf: url),
              let sessions = try? JSONDecoder().decode([DrivingSession].self,
                                                       from: data) else { return nil }
        return (data, sessions)
    }

    /// Disk first, then memory, so what is on screen is always saved.
    private func commit(_ updated: [DrivingSession]) -> Bool {
        do {
            let data = try JSONEncoder().encode(updated)
            if let current = read(archiveURL) {
                try? current.data.write(to: backupURL, options: .atomic)
            }

            try data.write(to: archiveURL, options: .atomic)
            sessions = updated

            // The save is still valid without a backup.
            try? data.write(to: backupURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

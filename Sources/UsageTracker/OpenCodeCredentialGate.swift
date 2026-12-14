import Foundation
import SQLite3

/// Answers "is an OpenCode Console credential present?" without reading any secret.
///
/// The opencode CLI keeps its credentials in a local SQLite database. The gate opens
/// that database read-only and asks only whether an active Console row exists: no value
/// columns are selected, and nothing is logged.
enum OpenCodeCredentialGate {
    enum State: Sendable {
        /// An active Console credential row exists.
        case present
        /// No database, no credential table, or no active row.
        case absent
        /// The database exists but could not be queried; the caller should treat this as
        /// a transient failure rather than "signed out".
        case unreadable
    }

    private static let sql = """
        SELECT 1 FROM credential
        WHERE integration_id IN ('opencode', 'opencode-go') AND active = 1
        LIMIT 1
        """

    static func credentialState() -> State {
        let path = databasePath()
        guard FileManager.default.fileExists(atPath: path) else { return .absent }

        // A missing -shm means the WAL was shut down cleanly: nothing is writing, so
        // immutable=1 is safe, and it is the only mode that neither fails on such a
        // database nor recreates a shared-memory file next to it. With a live -shm the
        // plain read-only open is the correct one.
        let walIsLive = FileManager.default.fileExists(atPath: path + "-shm")
        let modes = walIsLive ? [false, true] : [true, false]

        for immutable in modes {
            switch probe(path, immutable: immutable) {
            case .present: return .present
            case .absent: return .absent
            case .unreadable: continue
            }
        }
        return .unreadable
    }

    static func databasePath() -> String {
        let environment = ProcessInfo.processInfo.environment
        if let base = environment["XDG_DATA_HOME"], base.hasPrefix("/"), !base.isEmpty {
            return "\(base)/opencode/opencode.db"
        }
        return NSHomeDirectory() + "/.local/share/opencode/opencode.db"
    }

    private enum Probe {
        case present
        case absent
        case unreadable
    }

    private static func probe(_ path: String, immutable: Bool) -> Probe {
        guard let handle = open(path, immutable: immutable) else { return .unreadable }
        defer { sqlite3_close(handle) }

        sqlite3_busy_timeout(handle, 500)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            // A database without the credential table simply has no credential.
            let message = String(cString: sqlite3_errmsg(handle))
            return message.contains("no such table") ? .absent : .unreadable
        }
        defer { sqlite3_finalize(statement) }

        switch sqlite3_step(statement) {
        case SQLITE_ROW: return .present
        case SQLITE_DONE: return .absent
        default: return .unreadable
        }
    }

    private static func open(_ path: String, immutable: Bool) -> OpaquePointer? {
        // "&", "?", "#" and "%" would change the meaning of the file: URI, so they are
        // percent-encoded along with everything else the path allows.
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "&#?%")
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }

        var uri = "file:\(encoded)?mode=ro"
        if immutable { uri += "&immutable=1" }

        var handle: OpaquePointer?
        let status = sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard status == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        return handle
    }
}

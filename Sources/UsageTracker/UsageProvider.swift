import Foundation

/// A source of limit windows. Implementations must be `Sendable`; `fetch()` runs
/// off the main actor.
protocol UsageProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    func fetch() async throws -> ProviderUsage
}

enum ProviderError: LocalizedError, Sendable {
    /// No Keychain item for Claude Code, or no token in it.
    case notSignedIn
    /// The token is expired or was rejected (HTTP 401/403). Only `claude` can renew it.
    case loginExpired
    case rateLimited(retryAt: Date?)
    case httpStatus(Int)
    case invalidResponse(String)
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            "Claude Code not signed in"
        case .loginExpired:
            "Claude login expired — run `claude` to sign in again"
        case .rateLimited(let retryAt):
            retryAt.map { "Rate limited, retrying at \(Format.clockTime($0))" }
                ?? "Rate limited, retrying in 5 minutes"
        case .httpStatus(let code):
            "Server returned HTTP \(code)"
        case .invalidResponse(let detail):
            "Unexpected response: \(detail)"
        case .requestFailed(let detail):
            detail
        }
    }
}

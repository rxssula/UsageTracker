import Foundation

/// A source of limit windows. Implementations must be `Sendable`; `fetch()` runs
/// off the main actor.
protocol UsageProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    func fetch() async throws -> ProviderUsage
}

/// How a failure affects whether the provider is shown at all.
enum ProviderFailure: Sendable {
    /// Not signed in, CLI missing, or nothing to show: hide the provider.
    case signedOut
    /// Signed in, but the session lapsed (expired token, 401/403): keep it visible.
    case sessionLapsed
    /// Network, server, timeout or parse trouble: visible only if it already was.
    case transient
}

/// Errors that tell the store whether a provider should stay on screen.
protocol UsageProviderError: Error {
    var failure: ProviderFailure { get }
}

enum ProviderError: LocalizedError, UsageProviderError, Sendable {
    /// No Keychain item for Claude Code, or no token in it.
    case notSignedIn
    /// The token is expired or was rejected (HTTP 401/403). Only `claude` can renew it.
    case loginExpired
    case rateLimited(retryAt: Date?)
    case httpStatus(Int)
    case invalidResponse(String)
    case requestFailed(String)

    var failure: ProviderFailure {
        switch self {
        case .notSignedIn:
            .signedOut
        case .loginExpired:
            .sessionLapsed
        default:
            .transient
        }
    }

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

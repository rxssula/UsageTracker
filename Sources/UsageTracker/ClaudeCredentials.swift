import CryptoKit
import Foundation

/// Reads the Claude Code OAuth token from the login Keychain.
///
/// `/usr/bin/security` is used instead of the Security framework on purpose: the
/// Keychain item's ACL already trusts that binary, so an ad-hoc rebuilt app does not
/// trigger an access prompt. The token stays in memory, is never logged and is re-read
/// on every poll (Claude Code renews it in place; this app never refreshes it).
enum ClaudeCredentials {
    struct Token: Sendable {
        let accessToken: String
        let expiresAt: Date?
    }

    private static let securityPath = "/usr/bin/security"
    private static let defaultService = "Claude Code-credentials"
    /// `errSecItemNotFound`: no item for this service/account pair.
    private static let itemNotFound: Int32 = 44

    static func readToken() async throws -> Token {
        for service in services() {
            for includeAccount in [true, false] {
                let output: ProcessRunner.Output
                do {
                    output = try await ProcessRunner.run(
                        securityPath,
                        arguments: arguments(service: service, includeAccount: includeAccount),
                        timeout: 2
                    )
                } catch {
                    throw ProviderError.requestFailed("Couldn't read Claude Code credentials from Keychain")
                }

                if output.timedOut {
                    // A prompt or a stuck Keychain, not a missing item.
                    throw ProviderError.requestFailed("Couldn't read Claude Code credentials from Keychain (timed out)")
                }
                if output.status == itemNotFound {
                    continue
                }
                guard output.status == 0, !output.overflowed else {
                    throw ProviderError.requestFailed("Couldn't read Claude Code credentials from Keychain")
                }
                return try parse(output.stdout)
            }
        }
        throw ProviderError.notSignedIn
    }

    private static func arguments(service: String, includeAccount: Bool) -> [String] {
        var arguments = ["find-generic-password", "-s", service]
        if includeAccount {
            arguments += ["-a", NSUserName()]
        }
        arguments.append("-w")
        return arguments
    }

    /// `CLAUDE_CONFIG_DIR` makes Claude Code store the item under a path-derived service name.
    private static func services() -> [String] {
        guard let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty else {
            return [defaultService]
        }
        let digest = SHA256.hash(data: Data(dir.utf8))
        let suffix = digest.map { String(format: "%02x", $0) }.joined().prefix(8)
        return ["\(defaultService)-\(suffix)", defaultService]
    }

    /// Never include `data` (or anything derived from it) in an error message.
    private static func parse(_ data: Data) throws -> Token {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let accessToken = oauth["accessToken"] as? String,
              !accessToken.isEmpty
        else {
            throw ProviderError.notSignedIn
        }
        let expiresAt = (oauth["expiresAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return Token(accessToken: accessToken, expiresAt: expiresAt)
    }
}

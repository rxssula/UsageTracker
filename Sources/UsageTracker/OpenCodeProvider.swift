import Foundation

/// OpenCode Go limits and Console budgets, read through the user's own `opencode` CLI.
///
/// A credential gate (`OpenCodeCredentialGate`) checks the CLI's local database for an
/// active Console row before anything is spawned, so a signed-out user never starts the
/// CLI. The CLI then runs `--standalone api experimental.usage.limits`, which contacts
/// opencode.ai with the Console login saved by `opencode auth login`; the app only
/// parses the JSON it prints. `--standalone` keeps the private server inside that one
/// call, so the user's shared background service is never started or touched. The
/// endpoint is experimental, so parsing is defensive throughout.
struct OpenCodeProvider: UsageProvider {
    static let identifier = "opencode"

    var id: String { Self.identifier }
    let displayName = "OpenCode"

    func fetch() async throws -> ProviderUsage {
        guard let executable = Self.locateCLI() else {
            throw OpenCodeError.cliNotFound
        }
        // Never spawn the CLI for a user who has no Console credential.
        switch OpenCodeCredentialGate.credentialState() {
        case .present:
            break
        case .absent:
            throw OpenCodeError.notSignedIn
        case .unreadable:
            // Can't tell whether they are signed in; a transient failure keeps an
            // already-visible provider on screen instead of hiding it.
            throw OpenCodeError.unavailable
        }
        let output = try await Self.runUsage(executable)
        return ProviderUsage(
            id: id,
            displayName: displayName,
            windows: try Self.windows(from: output),
            fetchedAt: .now
        )
    }

    /// GUI apps get a bare PATH, so well-known install locations come first.
    static func locateCLI() -> String? {
        let home = NSHomeDirectory()
        var candidates = [
            "/opt/homebrew/bin/opencode",
            "/usr/local/bin/opencode",
            "\(home)/.opencode/bin/opencode",
            "\(home)/.local/bin/opencode",
            "\(home)/.bun/bin/opencode",
        ]
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        candidates += path.split(separator: ":").map { "\($0)/opencode" }
        return candidates.first(where: isExecutableFile)
    }

    private static func isExecutableFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else { return false }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    /// `opencode api experimental.usage.limits` prints JSON and handles its own auth.
    ///
    /// Always `--standalone`: the private server lives inside this one call, so a poll
    /// can never start the user's shared background service. A cold start needs a
    /// generous timeout.
    private static func runUsage(_ executable: String) async throws -> Data {
        let output: ProcessRunner.Output
        do {
            output = try await ProcessRunner.run(
                executable,
                arguments: ["--standalone", "api", "experimental.usage.limits"],
                timeout: 30
            )
        } catch {
            throw OpenCodeError.unavailable
        }

        guard !output.timedOut, !output.overflowed, output.status == 0, !output.stdout.isEmpty else {
            throw OpenCodeError.unavailable
        }
        return output.stdout
    }

    // MARK: - Parsing

    static func windows(from data: Data) throws -> [UsageWindow] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw OpenCodeError.unavailable
        }
        guard let payload = root["data"] else {
            throw OpenCodeError.unavailable
        }
        guard !(payload is NSNull) else {
            throw OpenCodeError.notSignedIn
        }
        guard let payload = payload as? [String: Any] else {
            throw OpenCodeError.unavailable
        }

        var windows: [UsageWindow] = []

        if let go = payload["go"] as? [String: Any] {
            for (key, label) in [("rolling", "5-hour"), ("weekly", "Weekly"), ("monthly", "Monthly")] {
                guard let window = go[key] as? [String: Any],
                      let percent = number(window["percent"])
                else { continue }
                let limited = window["limited"] as? Bool ?? false
                windows.append(UsageWindow(
                    id: "go_\(key)",
                    label: limited ? "\(label) · limited" : label,
                    utilization: limited ? 1 : percent / 100,
                    resetsAt: date(window["resetsAt"])
                ))
            }
        }

        let budgets = payload["budgets"] as? [[String: Any]] ?? []
        for (index, budget) in budgets.enumerated() {
            if let window = budgetWindow(budget, index: index) {
                windows.append(window)
            }
        }

        guard !windows.isEmpty else {
            throw OpenCodeError.nothingToShow
        }
        return windows
    }

    private static func budgetWindow(_ budget: [String: Any], index: Int) -> UsageWindow? {
        guard let limit = number(budget["limit"]), limit > 0,
              let spent = number(budget["spent"])
        else { return nil }

        let models = budget["models"] as? [[String: Any]] ?? []
        let label: String
        if let first = models.first, let name = name(of: first) {
            label = models.count > 1 ? "\(name) +\(models.count - 1)" : name
        } else {
            label = "Budget"
        }

        let identifier = budget["id"] as? String ?? "unknown"
        return UsageWindow(
            id: "budget_\(index)_\(identifier)",
            label: label,
            utilization: spent / limit,
            resetsAt: date(budget["resetsAt"]),
            detail: amountDetail(spent: spent, limit: limit),
            countsTowardPeak: false
        )
    }

    private static func name(of model: [String: Any]) -> String? {
        if let name = model["name"] as? String, !name.isEmpty { return name }
        guard let providerID = model["providerID"] as? String,
              let modelID = model["modelID"] as? String
        else { return nil }
        return "\(providerID)/\(modelID)"
    }

    /// Budget units are unverified, so dollars are only assumed when both values look
    /// like plain dollar amounts; otherwise the raw numbers are shown.
    static func amountDetail(spent: Double, limit: Double) -> String {
        let looksLikeDollars = limit < 1000 && spent < 1000
            && (spent != spent.rounded() || limit != limit.rounded())
        if looksLikeDollars {
            return "\(dollars(spent)) / \(dollars(limit))"
        }
        return "\(trimmed(spent)) / \(trimmed(limit))"
    }

    private static func dollars(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    private static func trimmed(_ value: Double) -> String {
        let text = String(format: "%.2f", value)
        return text.hasSuffix(".00") ? String(text.dropLast(3)) : text
    }

    /// Numbers may arrive as numbers or numeric strings.
    static func number(_ value: Any?) -> Double? {
        switch value {
        case let value as Double: value
        case let value as Int: Double(value)
        case let value as NSNumber: value.doubleValue
        case let value as String: Double(value.replacingOccurrences(of: ",", with: "."))
        default: nil
        }
    }

    /// Resets may be epoch milliseconds, epoch seconds or ISO 8601.
    static func date(_ value: Any?) -> Date? {
        if let epoch = number(value) {
            return Date(timeIntervalSince1970: epoch > 100_000_000_000 ? epoch / 1000 : epoch)
        }
        guard let text = value as? String else { return nil }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        return try? Date(text, strategy: Date.ISO8601FormatStyle())
    }
}

enum OpenCodeError: LocalizedError, UsageProviderError, Sendable {
    case cliNotFound
    case notSignedIn
    case nothingToShow
    case unavailable

    var failure: ProviderFailure {
        switch self {
        case .cliNotFound, .notSignedIn, .nothingToShow:
            .signedOut
        case .unavailable:
            .transient
        }
    }

    var errorDescription: String? {
        switch self {
        case .cliNotFound:
            "OpenCode CLI not found"
        case .notSignedIn:
            "Not signed in to OpenCode Console — run `opencode auth login`"
        case .nothingToShow:
            "No OpenCode Go plan or budgets on this workspace"
        case .unavailable:
            "OpenCode usage unavailable"
        }
    }
}

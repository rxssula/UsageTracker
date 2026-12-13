import Foundation

/// Live Claude subscription limits, read from the Claude Code login.
///
/// Token: `ClaudeCredentials` (never logged, never refreshed). Endpoint:
/// `GET /api/oauth/usage` with the OAuth beta header. The response's `utilization`
/// is already 0-100 and is converted to the model's 0-1 scale here.
struct ClaudeProvider: UsageProvider {
    let id = "claude"
    let displayName = "Claude"

    func fetch() async throws -> ProviderUsage {
        let token = try await ClaudeCredentials.readToken()
        if let expiresAt = token.expiresAt, expiresAt < .now {
            throw ProviderError.loginExpired
        }

        let request = try makeRequest(token: token.accessToken)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch let error as URLError {
            throw ProviderError.requestFailed(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse("No HTTP response")
        }
        switch http.statusCode {
        case 200:
            break
        case 401, 403:
            throw ProviderError.loginExpired
        case 429:
            // Retry-After is normally delta-seconds; the HTTP-date form is accepted too.
            let retryAt = http.value(forHTTPHeaderField: "Retry-After").flatMap(Self.retryDate)
            throw ProviderError.rateLimited(retryAt: retryAt)
        default:
            throw ProviderError.httpStatus(http.statusCode)
        }

        return try decode(data)
    }

    private func makeRequest(token: String) throws -> URLRequest {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
            throw ProviderError.invalidResponse("Bad endpoint")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// `Retry-After` is delta-seconds by the HTTP spec; some proxies send an HTTP date.
    private static func retryDate(from value: String) -> Date? {
        if let seconds = TimeInterval(value.trimmingCharacters(in: .whitespaces)) {
            return Date().addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }

    private func decode(_ data: Data) throws -> ProviderUsage {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw ProviderError.invalidResponse("Couldn't read the usage response")
        }

        let windows: [UsageWindow] = [
            (payload.fiveHour, "five_hour", "5-hour"),
            (payload.sevenDay, "seven_day", "Weekly"),
            (payload.sevenDayOpus, "seven_day_opus", "Weekly · Opus"),
            (payload.sevenDaySonnet, "seven_day_sonnet", "Weekly · Sonnet"),
        ].compactMap { window, id, label in
            guard let window, let utilization = window.utilization else { return nil }
            return UsageWindow(id: id, label: label, utilization: utilization / 100, resetsAt: window.resetsAt)
        }

        return ProviderUsage(id: id, displayName: displayName, windows: windows, fetchedAt: .now)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    private struct Payload: Decodable {
        let fiveHour: Window?
        let sevenDay: Window?
        let sevenDayOpus: Window?
        let sevenDaySonnet: Window?

        enum CodingKeys: String, CodingKey {
            case fiveHour = "five_hour"
            case sevenDay = "seven_day"
            case sevenDayOpus = "seven_day_opus"
            case sevenDaySonnet = "seven_day_sonnet"
        }
    }

    /// Missing keys, `null` windows and odd field types are all tolerated.
    private struct Window: Decodable {
        let utilization: Double?
        let resetsAt: Date?

        enum CodingKeys: String, CodingKey {
            case utilization
            case resetsAt = "resets_at"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            utilization = Self.number(container, .utilization)
            resetsAt = Self.date(container, .resetsAt)
        }

        private static func number(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
            if let value = try? container.decodeIfPresent(Double.self, forKey: key) { return value }
            if let text = try? container.decodeIfPresent(String.self, forKey: key) { return Double(text) }
            return nil
        }

        private static func date(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Date? {
            guard let text = try? container.decodeIfPresent(String.self, forKey: key) else { return nil }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                return date
            }
            return try? Date(text, strategy: Date.ISO8601FormatStyle())
        }
    }
}

import Foundation
import Observation

@MainActor
@Observable
final class UsageStore {
    let providers: [any UsageProvider]

    private(set) var states: [String: ProviderState]
    private(set) var isRefreshing = false

    private let pollInterval: Duration
    private let minimumRequestInterval: TimeInterval
    private var inFlight: Set<String> = []
    private var nextAllowedRequest: [String: Date] = [:]
    private var pollTask: Task<Void, Never>?
    private var disabledProviders: Set<String> = []

    /// Opt-in providers stay off until the user turns them on in the popover.
    private static let openCodeDefaultsKey = "OpenCodeEnabled"

    init(
        providers: [any UsageProvider],
        pollInterval: Duration = .seconds(300),
        minimumRequestInterval: TimeInterval = 60
    ) {
        self.providers = providers
        self.pollInterval = pollInterval
        self.minimumRequestInterval = minimumRequestInterval
        self.states = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, ProviderState.idle) })

        if !UserDefaults.standard.bool(forKey: Self.openCodeDefaultsKey) {
            disabledProviders.insert(OpenCodeProvider.identifier)
        }
    }

    /// Disabled providers are never asked for data and never count toward the menu bar.
    func isActive(_ providerID: String) -> Bool {
        !disabledProviders.contains(providerID)
    }

    var isOpenCodeEnabled: Bool {
        isActive(OpenCodeProvider.identifier)
    }

    func setOpenCodeEnabled(_ enabled: Bool) {
        guard enabled != isOpenCodeEnabled else { return }
        UserDefaults.standard.set(enabled, forKey: Self.openCodeDefaultsKey)

        let id = OpenCodeProvider.identifier
        states[id] = .idle
        nextAllowedRequest[id] = .distantPast
        if enabled {
            disabledProviders.remove(id)
            Task { await refreshAll() }
        } else {
            disabledProviders.insert(id)
        }
    }

    func state(for providerID: String) -> ProviderState {
        states[providerID] ?? .idle
    }

    /// Whether a refresh would fetch something now, i.e. some active provider is out of
    /// its request interval and cooldown. False makes a manual refresh a visible no-op.
    func canRefresh(at now: Date) -> Bool {
        providers.contains { provider in
            isActive(provider.id)
                && !inFlight.contains(provider.id)
                && (nextAllowedRequest[provider.id] ?? .distantPast) <= now
        }
    }

    /// Highest utilization across every provider and window, if any data has loaded.
    var peakUtilization: Double? {
        states.values
            .compactMap(\.usage)
            .flatMap(\.windows)
            .filter(\.countsTowardPeak)
            .map(\.utilization)
            .max()
    }

    var menuBarTitle: String {
        peakUtilization.map(Format.percent) ?? "–"
    }

    /// When the newest snapshot was fetched.
    var lastUpdated: Date? {
        states.values.compactMap(\.usage).map(\.fetchedAt).max()
    }

    /// Fetches providers that are neither in flight nor inside their request interval.
    /// Never overlaps, never requests a provider more than once a minute.
    func refreshAll() async {
        let now = Date()
        let pending = providers.filter { provider in
            isActive(provider.id)
                && !inFlight.contains(provider.id)
                && (nextAllowedRequest[provider.id] ?? .distantPast) <= now
        }
        guard !pending.isEmpty else { return }

        for provider in pending {
            inFlight.insert(provider.id)
            nextAllowedRequest[provider.id] = now.addingTimeInterval(minimumRequestInterval)
            // Keep an existing snapshot, and any note explaining its absence, on
            // screen while refreshing; only add the spinner when there is no data yet.
            if states[provider.id]?.usage == nil {
                states[provider.id]?.isLoading = true
            }
        }
        isRefreshing = true

        await withTaskGroup(of: Outcome.self) { group in
            for provider in pending {
                group.addTask {
                    do {
                        return .loaded(provider.id, try await provider.fetch())
                    } catch ProviderError.rateLimited(let retryAt) {
                        return .rateLimited(provider.id, retryAt)
                    } catch {
                        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                        return .failed(provider.id, message)
                    }
                }
            }

            for await outcome in group {
                apply(outcome)
            }
        }

        isRefreshing = false
    }

    /// Refreshes now and then on a fixed interval until cancelled.
    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAll()
                guard let interval = self?.pollInterval else { return }
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
            }
        }
    }

    private func apply(_ outcome: Outcome) {
        // A provider switched off mid-refresh must not resurface in the popover.
        guard isActive(outcome.providerID) else {
            inFlight.remove(outcome.providerID)
            return
        }

        switch outcome {
        case .loaded(let id, let usage):
            states[id]?.usage = usage
            states[id]?.isLoading = false
            states[id]?.note = nil

        case .rateLimited(let id, let retryAt):
            states[id]?.isLoading = false
            nextAllowedRequest[id] = retryAt ?? Date().addingTimeInterval(300)
            states[id]?.note = ProviderError.rateLimited(retryAt: retryAt).errorDescription

        case .failed(let id, let message):
            states[id]?.isLoading = false
            states[id]?.note = message

        }
        inFlight.remove(outcome.providerID)
    }

    private enum Outcome: Sendable {
        case loaded(String, ProviderUsage)
        case rateLimited(String, Date?)
        case failed(String, String)

        var providerID: String {
            switch self {
            case .loaded(let id, _), .rateLimited(let id, _), .failed(let id, _): id
            }
        }
    }
}

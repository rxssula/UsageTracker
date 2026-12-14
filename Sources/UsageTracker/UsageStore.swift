import Foundation
import Observation

@MainActor
@Observable
final class UsageStore {
    let providers: [any UsageProvider]

    private(set) var states: [String: ProviderState]
    private(set) var isRefreshing = false
    /// False until the first detection pass has finished, so the UI can say "Checking…".
    private(set) var hasCheckedOnce = false

    private let pollInterval: Duration
    private let minimumRequestInterval: TimeInterval
    private var inFlight: Set<String> = []
    private var nextAllowedRequest: [String: Date] = [:]
    private var pollTask: Task<Void, Never>?

    init(
        providers: [any UsageProvider],
        pollInterval: Duration = .seconds(300),
        minimumRequestInterval: TimeInterval = 60
    ) {
        self.providers = providers
        self.pollInterval = pollInterval
        self.minimumRequestInterval = minimumRequestInterval
        self.states = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, ProviderState.idle) })
    }

    func state(for providerID: String) -> ProviderState {
        states[providerID] ?? .idle
    }

    /// Providers that are signed in and have something to show, in declaration order.
    var visibleProviders: [any UsageProvider] {
        providers.filter { states[$0.id]?.isVisible == true }
    }

    /// Whether a refresh would fetch something now, i.e. some provider is out of its
    /// request interval and cooldown. False makes a manual refresh a visible no-op.
    func canRefresh(at now: Date) -> Bool {
        providers.contains { provider in
            !inFlight.contains(provider.id)
                && (nextAllowedRequest[provider.id] ?? .distantPast) <= now
        }
    }

    /// Highest utilization across the visible providers' rate-limit windows.
    var peakUtilization: Double? {
        states.values
            .filter(\.isVisible)
            .compactMap(\.usage)
            .flatMap(\.windows)
            .filter(\.countsTowardPeak)
            .map(\.utilization)
            .max()
    }

    var menuBarTitle: String {
        peakUtilization.map(Format.percent) ?? "–"
    }

    /// Why nothing is on screen, when a hidden provider failed for a transient reason.
    var hiddenFailureText: String? {
        for provider in providers {
            guard let state = states[provider.id], !state.isVisible,
                  let message = state.lastFailure
            else { continue }
            return "Couldn't reach \(provider.displayName): \(message)"
        }
        return nil
    }

    /// When the newest visible snapshot was fetched.
    var lastUpdated: Date? {
        states.values.filter(\.isVisible).compactMap(\.usage).map(\.fetchedAt).max()
    }

    /// Detects and fetches every provider that is neither in flight nor inside its
    /// request interval. Never overlaps, never asks a provider more than once a minute.
    func refreshAll() async {
        let now = Date()
        let pending = providers.filter { provider in
            !inFlight.contains(provider.id)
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
                        let failure = (error as? UsageProviderError)?.failure ?? .transient
                        return .failed(provider.id, message, failure)
                    }
                }
            }

            for await outcome in group {
                apply(outcome)
            }
        }

        isRefreshing = false
        hasCheckedOnce = true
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
        switch outcome {
        case .loaded(let id, let usage):
            states[id]?.usage = usage
            states[id]?.isLoading = false
            states[id]?.note = nil
            states[id]?.lastFailure = nil
            states[id]?.isVisible = true

        case .rateLimited(let id, let retryAt):
            // The request reached the server with valid credentials, so the provider is
            // signed in: show it, and let the note explain the cooldown.
            states[id]?.isLoading = false
            states[id]?.isVisible = true
            states[id]?.lastFailure = nil
            nextAllowedRequest[id] = retryAt ?? Date().addingTimeInterval(300)
            states[id]?.note = ProviderError.rateLimited(retryAt: retryAt).errorDescription

        case .failed(let id, let message, let failure):
            states[id]?.isLoading = false
            switch failure {
            case .signedOut:
                states[id]?.usage = nil
                states[id]?.note = nil
                states[id]?.lastFailure = nil
                states[id]?.isVisible = false
            case .sessionLapsed:
                states[id]?.note = message
                states[id]?.lastFailure = nil
                states[id]?.isVisible = true
            case .transient:
                // Keep a provider that is already on screen, with its last data; never
                // reveal one that was never confirmed as signed in. Either way remember
                // the failure so the empty state can explain itself.
                states[id]?.lastFailure = message
                if states[id]?.isVisible == true {
                    states[id]?.note = message
                } else {
                    states[id]?.note = nil
                }
            }
        }
        inFlight.remove(outcome.providerID)
    }

    private enum Outcome: Sendable {
        case loaded(String, ProviderUsage)
        case rateLimited(String, Date?)
        case failed(String, String, ProviderFailure)

        var providerID: String {
            switch self {
            case .loaded(let id, _), .rateLimited(let id, _), .failed(let id, _, _): id
            }
        }
    }
}

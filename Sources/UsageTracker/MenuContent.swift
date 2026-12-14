import AppKit
import SwiftUI

/// The popover shown from the menu bar item. Fixed width, one section per provider.
struct MenuContent: View {
    let store: UsageStore

    /// Height of the provider list, measured so the scroll view can size to its content.
    @State private var contentHeight: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The list scrolls once it gets tall (many budgets); the footer stays put.
            // A bare ScrollView has no ideal height inside a MenuBarExtra window, so the
            // height is measured and applied explicitly, capped so the footer stays
            // reachable. When the content is short this sizes to fit with no scrolling.
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    if store.visibleProviders.isEmpty {
                        EmptyStateRow(
                            isChecking: !store.hasCheckedOnce,
                            failure: store.hiddenFailureText
                        )
                    } else {
                        ForEach(store.visibleProviders, id: \.id) { provider in
                            ProviderSection(
                                provider: provider,
                                state: store.state(for: provider.id)
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                    }
                }
            }
            .frame(height: min(max(ceil(contentHeight), 1), 360))
            .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }

            Divider()
            footer
        }
        .padding(12)
        .frame(width: 280)
        .onAppear {
            // Refresh on open. Unstructured so closing the popover doesn't cancel the fetch.
            Task { await store.refreshAll() }
        }
    }

    private var footer: some View {
        // Ticks so the button re-enables by itself when a throttle window ends.
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let canRefresh = store.canRefresh(at: context.date)

            HStack(spacing: 6) {
                // The empty state already says there is nothing to show.
                if !store.visibleProviders.isEmpty {
                    Text(lastUpdatedText(at: context.date))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 8)

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .disabled(store.isRefreshing || !canRefresh)
                .help(canRefresh ? "Refresh" : "Updated less than a minute ago")
                .accessibilityLabel(canRefresh ? "Refresh" : "Refresh unavailable, updated less than a minute ago")

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Quit UsageTracker")
            }
        }
    }

    private func lastUpdatedText(at now: Date) -> String {
        guard let lastUpdated = store.lastUpdated else { return "No data yet" }
        return "Updated \(Format.relative(lastUpdated, from: now))"
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // One measurement today; max keeps this correct if more are ever added.
        value = max(value, nextValue())
    }
}

/// Shown when no provider is signed in, or while the first check is still running.
private struct EmptyStateRow: View {
    let isChecking: Bool
    /// Why nothing is on screen when a provider failed transiently; replaces the
    /// sign-in hint, which would be wrong for someone who is signed in.
    let failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isChecking {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No signed-in providers")
                    .font(.system(size: 12, weight: .medium))

                if let failure {
                    Text(failure)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Sign in to Claude Code or OpenCode to see usage limits.")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct ProviderSection: View {
    let provider: any UsageProvider
    let state: ProviderState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(provider.displayName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if let usage = state.usage {
                if usage.windows.isEmpty {
                    MessageRow(text: "No limits reported.")
                } else {
                    ForEach(usage.windows) { window in
                        WindowRow(window: window)
                    }
                }
            } else if state.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Problem reported alongside the last good snapshot, or on its own.
            if let note = state.note {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct WindowRow: View {
    let window: UsageWindow

    var body: some View {
        // Minute-level ticks keep "resets in 2h 14m" honest while the popover stays open.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(window.label)
                        .font(.system(size: 12))
                    Spacer(minLength: 8)
                    Text(Format.percent(window.utilization))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                }

                ProgressView(value: window.utilization)
                    .progressViewStyle(.linear)
                    .tint(tint)

                let caption = [
                    window.detail,
                    window.resetsAt.map { "resets in \(Format.countdown(to: $0, from: context.date))" },
                ].compactMap { $0 }.joined(separator: " · ")

                if !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var tint: Color {
        switch window.utilization {
        case 0.9...: .red
        case 0.75..<0.9: .orange
        default: .accentColor
        }
    }
}

private struct MessageRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

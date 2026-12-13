import AppKit
import SwiftUI

/// The popover shown from the menu bar item. Fixed width, one section per provider.
struct MenuContent: View {
    let store: UsageStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The list scrolls once it gets tall (many budgets); the footer stays put.
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(store.providers, id: \.id) { provider in
                        if provider.id == OpenCodeProvider.identifier && !store.isOpenCodeEnabled {
                            OpenCodeOptInRow { store.setOpenCodeEnabled(true) }
                        } else {
                            ProviderSection(
                                provider: provider,
                                state: store.state(for: provider.id),
                                onDisable: provider.id == OpenCodeProvider.identifier
                                    ? { store.setOpenCodeEnabled(false) }
                                    : nil
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 360)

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
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let canRefresh = store.canRefresh(at: context.date)

            HStack(spacing: 6) {
                Text(lastUpdatedText(at: context.date))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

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

/// Shown instead of the OpenCode section until the user opts in.
private struct OpenCodeOptInRow: View {
    let onEnable: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("OpenCode")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text("Show OpenCode Go limits (uses your local opencode CLI)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button("Enable", action: onEnable)
                .buttonStyle(.borderless)
                .controlSize(.small)
                .font(.system(size: 11, weight: .medium))
        }
    }
}

private struct ProviderSection: View {
    let provider: any UsageProvider
    let state: ProviderState
    var onDisable: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(provider.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                if let onDisable {
                    Button("Disable", action: onDisable)
                        .buttonStyle(.borderless)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .help("Stop calling the opencode CLI")
                }
            }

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

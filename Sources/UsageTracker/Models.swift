import Foundation

/// One limit window reported by a provider, e.g. "5-hour" or "Weekly · Opus".
struct UsageWindow: Identifiable, Sendable, Equatable {
    let id: String
    let label: String

    /// Fraction of the limit already consumed, clamped to `0...1`. Non-finite input
    /// becomes 0 so NaN can never reach the bars or the menu bar title.
    /// Providers that report percentages (Anthropic returns 0-100) divide by 100.
    let utilization: Double

    let resetsAt: Date?

    /// Extra context for the row's caption, e.g. "\$12.40 / \$20.00" for a budget.
    let detail: String?

    /// Whether this window feeds the menu bar's peak percentage. Rate-limit windows do;
    /// spend budgets do not, since a budget percentage is a different kind of number.
    let countsTowardPeak: Bool

    init(
        id: String,
        label: String,
        utilization: Double,
        resetsAt: Date? = nil,
        detail: String? = nil,
        countsTowardPeak: Bool = true
    ) {
        self.id = id
        self.label = label
        self.utilization = utilization.isFinite ? min(max(utilization, 0), 1) : 0
        self.resetsAt = resetsAt
        self.detail = detail
        self.countsTowardPeak = countsTowardPeak
    }
}

/// A snapshot of every limit window a provider reports.
struct ProviderUsage: Identifiable, Sendable, Equatable {
    let id: String
    let displayName: String
    let windows: [UsageWindow]
    let fetchedAt: Date
}

/// What the store knows about one provider at a given moment.
///
/// `usage` survives a failed refresh so the popover can keep showing the last good
/// numbers with their age; `note` carries the problem to show alongside them.
struct ProviderState: Equatable, Sendable {
    var usage: ProviderUsage?
    var isLoading = false
    var note: String?
    /// Whether this provider is signed in and has something worth showing.
    var isVisible = false
    /// Last transient failure, kept for hidden providers so the empty state can say
    /// why nothing showed up. Never carries raw output.
    var lastFailure: String?

    static let idle = ProviderState()
}

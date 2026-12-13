import SwiftUI

@main
struct UsageTrackerApp: App {
    @State private var store: UsageStore

    init() {
        let store = UsageStore(providers: [ClaudeProvider(), OpenCodeProvider()])
        _store = State(initialValue: store)
        store.startPolling()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: store)
        } label: {
            Text(store.menuBarTitle)
                .monospacedDigit()
                .accessibilityLabel("Usage limits, \(store.menuBarTitle)")
        }
        .menuBarExtraStyle(.window)
    }
}

import Testing
@testable import BubblegumCore

/// BUB-41: the welcome window on first launch.
@Suite struct WelcomeTests {
    @Test func showsOnlyOnAFreshInstall() {
        #expect(Welcome.shouldShowAtLaunch(seen: false, hasSessions: false, wasOfferedHooks: false))
        #expect(!Welcome.shouldShowAtLaunch(seen: true, hasSessions: false, wasOfferedHooks: false)) // after Skip / Esc too
        // People updating from an earlier version have sessions or were offered the hooks sheet.
        #expect(!Welcome.shouldShowAtLaunch(seen: false, hasSessions: true, wasOfferedHooks: false))
        #expect(!Welcome.shouldShowAtLaunch(seen: false, hasSessions: false, wasOfferedHooks: true))
    }

    @Test func stepsAndButtons() {
        #expect(WelcomeStep.welcome.next == .providers && WelcomeStep.providers.next == .choices && WelcomeStep.choices.next == nil)
        #expect(WelcomeStep.welcome.previous == nil && WelcomeStep.choices.previous == .providers)
        #expect(WelcomeStep.allCases.map(\.primaryTitle) == ["Get started", "Continue", "Start first session"])
        #expect(WelcomeStep.allCases.map(\.canSkip) == [true, true, false])
        #expect(WelcomeStep.allCases.map(\.canGoBack) == [false, true, true])
        #expect(WelcomeStep.providers.label == "Step 2 of 3")
    }

    private let mixed = [
        ProviderStatus(id: .claude, state: .notSignedIn),
        ProviderStatus(id: .codex, state: .ready),
        ProviderStatus(id: .gemini, state: .ready),
    ]

    @Test func onlyReadyProvidersCanBeTheDefault() {
        #expect(Welcome.shownDefault(stored: .gemini, statuses: mixed) == .gemini)
        #expect(Welcome.shownDefault(stored: .claude, statuses: mixed) == .codex) // stored one isn't Ready
        #expect(Welcome.shownDefault(stored: .claude, statuses: nil) == nil)
        let none = ProviderID.agents.map { ProviderStatus(id: $0, state: .notInstalled) }
        #expect(Welcome.shownDefault(stored: .claude, statuses: none) == nil)
    }

    @Test func arrowKeysMoveAmongReadyProviders() {
        #expect(Welcome.move(.codex, by: 1, statuses: mixed) == .gemini)
        #expect(Welcome.move(.gemini, by: 1, statuses: mixed) == .gemini) // stops at the end
        #expect(Welcome.move(.codex, by: -1, statuses: mixed) == .codex) // Claude isn't Ready
        #expect(Welcome.move(.claude, by: 1, statuses: mixed) == .codex)
        #expect(Welcome.move(nil, by: 1, statuses: []) == nil)
    }
}

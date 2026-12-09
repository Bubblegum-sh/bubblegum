import Foundation

/// BUB-41: the welcome window's three steps.
public enum WelcomeStep: Int, CaseIterable, Sendable {
    case welcome, providers, choices

    public var next: WelcomeStep? { WelcomeStep(rawValue: rawValue + 1) }
    public var previous: WelcomeStep? { WelcomeStep(rawValue: rawValue - 1) }

    /// "Get started", "Continue", "Start first session".
    public var primaryTitle: String {
        switch self {
        case .welcome: return "Get started"
        case .providers: return "Continue"
        case .choices: return "Start first session"
        }
    }

    /// Skip setup is offered on steps 1–2, Back on steps 2–3.
    public var canSkip: Bool { self != .choices }
    public var canGoBack: Bool { self != .welcome }

    /// "Step 2 of 3".
    public var label: String { "Step \(rawValue + 1) of \(WelcomeStep.allCases.count)" }
}

public enum Welcome {
    /// Shown once, on the first launch after install. Someone who already has sessions or was
    /// already offered the hooks sheet has used an earlier version: they don't get it.
    public static func shouldShowAtLaunch(seen: Bool, hasSessions: Bool, wasOfferedHooks: Bool) -> Bool {
        !seen && !hasSessions && !wasOfferedHooks
    }

    /// The provider the step 2 radio shows as default: the stored one while Ready, otherwise
    /// the first Ready one; nil when none is Ready (or detection hasn't finished).
    public static func shownDefault(stored: ProviderID, statuses: [ProviderStatus]?) -> ProviderID? {
        let ready = ProviderRules.ready(statuses ?? [])
        if ready.contains(stored) { return stored }
        return ready.first
    }

    /// ↑ / ↓ in step 2: the previous or next Ready provider (only Ready ones can be the default).
    public static func move(_ current: ProviderID?, by delta: Int, statuses: [ProviderStatus]?) -> ProviderID? {
        let ready = ProviderRules.ready(statuses ?? [])
        guard !ready.isEmpty else { return nil }
        guard let current, let i = ready.firstIndex(of: current) else { return ready.first }
        return ready[min(max(i + delta, 0), ready.count - 1)]
    }
}

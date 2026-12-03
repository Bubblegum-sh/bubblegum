import Foundation

/// BUB-26: when to ask an engaged user for a GitHub star. Pure state, stored by the app in
/// UserDefaults; the app supplies the day and the time so the rules can be tested.
public struct StarPromptState: Codable, Equatable, Sendable {
    /// Distinct days the app was used on, and the last of them ("yyyy-MM-dd", local time).
    public var activeDays = 0
    public var lastActiveDay: String?
    /// Agent turns that finished (Working / Needs you → Your turn).
    public var finishedTurns = 0
    /// "Maybe later" or ×: how often, and when last.
    public var laterCount = 0
    public var laterAt: Date?
    /// "Don't ask again", or the user went to GitHub (from the prompt, Help or Settings).
    public var neverAgain = false
    public var starred = false

    public init() {}

    /// Counts `day` once, however often the app is opened or activated on it.
    public mutating func recordActive(day: String) {
        guard day != lastActiveDay else { return }
        lastActiveDay = day
        activeDays += 1
    }

    public mutating func recordFinishedTurn() { finishedTurns += 1 }

    /// Whether the prompt may be shown now (the app also checks no sheet or menu is open).
    public func isDue(now: Date) -> Bool {
        guard !neverAgain, !starred,
              activeDays >= StarPrompt.minActiveDays,
              finishedTurns >= StarPrompt.minFinishedTurns else { return false }
        switch laterCount {
        case 0: return true
        case 1: return laterAt.map { now.timeIntervalSince($0) >= StarPrompt.laterInterval } ?? true
        default: return false // "Maybe later" asks once more, then never again.
        }
    }

    /// "Maybe later" or ×.
    public mutating func later(now: Date) {
        laterCount += 1
        laterAt = now
    }

    /// "Don't ask again".
    public mutating func dontAskAgain() { neverAgain = true }

    /// "Star on GitHub", anywhere in the app. We can't see whether they starred, so we never ask again.
    public mutating func didOpenGitHub() { starred = true }
}

public enum StarPrompt {
    public static let repositoryURL = URL(string: "https://github.com/Bubblegum-sh/bubblegum-terminal")!
    public static let minActiveDays = 3
    public static let minFinishedTurns = 10
    public static let laterInterval: TimeInterval = 30 * 24 * 60 * 60
    /// How long the "Thanks for the support" card stays.
    public static let thanksDuration: TimeInterval = 4

    /// A finished turn: the agent was working or waiting on the user and is now at Your turn.
    public static func isFinishedTurn(from old: SessionStatus, to new: SessionStatus) -> Bool {
        (old == .working || old == .waiting) && new == .idle
    }

    /// The local calendar day of `date`, as stored in `lastActiveDay`.
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

import Foundation

/// BUB-38: what happens to inactive sessions. Settings › General › Inactive sessions.
public enum AutoArchiveMode: String, CaseIterable, Sendable {
    /// Show the modal when inactive sessions pile up, at most once every 7 days.
    case ask
    /// Archive them at launch and once a day, with a toast.
    case automatic
    /// Leave them alone and never ask.
    case never

    public static let `default` = AutoArchiveMode.ask
}

public enum AutoArchive {
    /// "Inactive for more than" choices, in days.
    public static let thresholdChoices = [3, 7, 14, 30]
    public static let defaultThresholdDays = 7
    /// The modal needs at least this many inactive sessions. A first guess: tune it.
    public static let promptMinimum = 10
    /// How long Bubblegum is used before the modal is first shown. After "Archive now" or
    /// "not now" it asks again once the "Inactive for more than" days have passed.
    public static let firstAskAfter: TimeInterval = 7 * day
    /// Automatic mode runs at launch and then once a day.
    public static let autoInterval: TimeInterval = day
    /// How many sessions the modal lists by name.
    public static let previewCount = 4
    /// How long a toast stays.
    public static let toastDuration: TimeInterval = 6

    static let day: TimeInterval = 24 * 60 * 60

    public static func validThreshold(_ days: Int) -> Int {
        thresholdChoices.contains(days) ? days : defaultThresholdDays
    }

    /// Sessions that are busy or waiting for the user are never archived: Working, Needs you,
    /// a session still starting, and a terminal session running a command.
    public static func isProtected(_ status: SessionStatus) -> Bool {
        switch status {
        case .working, .waiting, .starting, .running: return true
        case .paused, .idle, .ended, .shell, .folderMissing: return false
        }
    }

    /// Sessions with no input or output for more than `thresholdDays`, oldest first.
    /// Archived and protected sessions are left out.
    public static func inactive(_ sessions: [Session], thresholdDays: Int, now: Date) -> [Session] {
        let cutoff = now.addingTimeInterval(-TimeInterval(validThreshold(thresholdDays)) * day)
        return sessions
            .filter { !$0.isArchived && !isProtected($0.status) && $0.lastActivity < cutoff }
            .sorted { $0.lastActivity < $1.lastActivity }
    }

    /// "21d": whole days since the session's last activity.
    public static func age(of session: Session, now: Date) -> String {
        "\(max(0, Int(now.timeIntervalSince(session.lastActivity) / day)))d"
    }

    /// "over a week", "over 2 weeks", "over 3 days", "over 30 days": the modal's title.
    public static func overPhrase(days: Int) -> String {
        switch days {
        case 7: return "over a week"
        case 14: return "over 2 weeks"
        default: return "over \(days) days"
        }
    }

    /// "once a week", "once every 2 weeks", "once every 3 days": how often Ask me may ask.
    public static func oncePhrase(days: Int) -> String {
        switch days {
        case 7: return "once a week"
        case 14: return "once every 2 weeks"
        default: return "once every \(days) days"
        }
    }

    /// "1 session" / "12 sessions".
    public static func sessions(_ n: Int) -> String { n == 1 ? "1 session" : "\(n) sessions" }
}

/// When to ask and when Automatic last ran. Stored by the app in UserDefaults; the app supplies
/// the time so the rules can be tested.
public struct AutoArchiveState: Codable, Equatable, Sendable {
    /// When Bubblegum was first used (for existing users: the oldest session's creation).
    public var firstUseAt: Date?
    /// The modal is not shown before this ("Archive now" or "not now" set it 7 days ahead).
    public var nextAskAt: Date?
    /// The last time Automatic mode checked for inactive sessions.
    public var lastAutoRunAt: Date?

    public init(firstUseAt: Date? = nil, nextAskAt: Date? = nil, lastAutoRunAt: Date? = nil) {
        self.firstUseAt = firstUseAt
        self.nextAskAt = nextAskAt
        self.lastAutoRunAt = lastAutoRunAt
    }

    /// Ask mode: whether the modal may be shown now for `inactiveCount` sessions.
    public func shouldAsk(inactiveCount: Int, now: Date) -> Bool {
        guard inactiveCount >= AutoArchive.promptMinimum,
              let first = firstUseAt, now.timeIntervalSince(first) >= AutoArchive.firstAskAfter else { return false }
        return nextAskAt.map { now >= $0 } ?? true
    }

    /// "Archive now", Esc or clicking outside: ask again after the "Inactive for more than" days.
    public mutating func askLater(now: Date, thresholdDays: Int) {
        nextAskAt = now.addingTimeInterval(TimeInterval(AutoArchive.validThreshold(thresholdDays)) * AutoArchive.day)
    }

    /// Automatic mode: runs at launch, then once a day.
    public func isAutoRunDue(now: Date, atLaunch: Bool) -> Bool {
        atLaunch || lastAutoRunAt.map { now.timeIntervalSince($0) >= AutoArchive.autoInterval } ?? true
    }
}

/// One archive run, kept so Undo can put every session back where it was, groups included.
public struct ArchiveRun: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var id: UUID
        public var groupId: UUID?
        public var order: Int
    }

    public let entries: [Entry]

    public var count: Int { entries.count }
    public var ids: [UUID] { entries.map(\.id) }

    /// Archives `ids` in `sessions` (each keeps its group) and returns the run, for Undo.
    public static func archive(_ ids: [UUID], in sessions: inout [Session]) -> ArchiveRun {
        var entries: [Entry] = []
        for id in ids {
            guard let i = sessions.firstIndex(where: { $0.id == id }), !sessions[i].isArchived else { continue }
            entries.append(Entry(id: id, groupId: sessions[i].groupId, order: sessions[i].order))
            sessions[i].isArchived = true
        }
        return ArchiveRun(entries: entries)
    }

    /// Undo: unarchives every session of the run into the group and position it had. A group
    /// deleted since then puts the session in Ungrouped; a deleted session is skipped.
    public func undo(in sessions: inout [Session], existingGroups: Set<UUID>) {
        for e in entries {
            guard let i = sessions.firstIndex(where: { $0.id == e.id }) else { continue }
            sessions[i].isArchived = false
            if let g = e.groupId, existingGroups.contains(g) {
                sessions[i].groupId = g
                sessions[i].order = e.order
            } else if e.groupId == nil {
                sessions[i].groupId = nil
                sessions[i].order = e.order
            } else {
                // Its group was deleted: Ungrouped, at the end.
                sessions[i].groupId = nil
                sessions[i].order = GroupOps.nextOrder(in: nil, sessions: sessions.filter { $0.id != e.id })
            }
        }
    }
}

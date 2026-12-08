import Foundation
import Testing
@testable import BubblegumCore

/// BUB-38: auto-archive inactive sessions.
@Suite struct AutoArchiveTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    private func session(_ name: String, idleDays: Double, status: SessionStatus = .paused,
                         archived: Bool = false, group: UUID? = nil, order: Int = 0) -> Session {
        Session(name: name, directory: "/\(name)", isArchived: archived, createdAt: now.addingTimeInterval(-100 * day),
                lastActivity: now.addingTimeInterval(-idleDays * day), groupId: group, order: order, status: status)
    }

    @Test func inactiveIsOlderThanThresholdOldestFirst() {
        let s = [
            session("fresh", idleDays: 2),
            session("eight", idleDays: 8),
            session("twenty", idleDays: 20),
            session("exactly7", idleDays: 7),
            session("archived", idleDays: 30, archived: true),
        ]
        #expect(AutoArchive.inactive(s, thresholdDays: 7, now: now).map(\.name) == ["twenty", "eight"])
        #expect(AutoArchive.inactive(s, thresholdDays: 14, now: now).map(\.name) == ["twenty"])
        #expect(AutoArchive.inactive(s, thresholdDays: 3, now: now).map(\.name) == ["twenty", "eight", "exactly7"])
        // An unknown threshold falls back to 7 days.
        #expect(AutoArchive.inactive(s, thresholdDays: 5, now: now).map(\.name) == ["twenty", "eight"])
    }

    @Test func busySessionsAreNeverArchived() {
        let s = SessionStatus.allCases.map { session($0.rawValue, idleDays: 30, status: $0) }
        let names = Set(AutoArchive.inactive(s, thresholdDays: 7, now: now).map(\.name))
        #expect(!names.contains("working") && !names.contains("waiting"))
        #expect(!names.contains("starting") && !names.contains("running"))
        #expect(names == ["paused", "idle", "ended", "shell", "folderMissing"])
    }

    @Test func askNeedsAWeekOfUseAndTenSessions() {
        var st = AutoArchiveState()
        #expect(!st.shouldAsk(inactiveCount: 50, now: now)) // first use unknown
        st.firstUseAt = now.addingTimeInterval(-6 * day)
        #expect(!st.shouldAsk(inactiveCount: 50, now: now))
        st.firstUseAt = now.addingTimeInterval(-7 * day)
        #expect(st.shouldAsk(inactiveCount: 10, now: now))
        #expect(!st.shouldAsk(inactiveCount: 9, now: now))
    }

    @Test func askAgainAfterTheThresholdDays() {
        var st = AutoArchiveState(firstUseAt: now.addingTimeInterval(-30 * day))
        st.askLater(now: now, thresholdDays: 7)
        #expect(!st.shouldAsk(inactiveCount: 20, now: now.addingTimeInterval(6 * day)))
        #expect(st.shouldAsk(inactiveCount: 20, now: now.addingTimeInterval(7 * day)))
        // Still needs the sessions to pile up again.
        #expect(!st.shouldAsk(inactiveCount: 3, now: now.addingTimeInterval(7 * day)))
        // "Inactive for more than 3 days": asks again after 3 days.
        st.askLater(now: now, thresholdDays: 3)
        #expect(!st.shouldAsk(inactiveCount: 20, now: now.addingTimeInterval(2 * day)))
        #expect(st.shouldAsk(inactiveCount: 20, now: now.addingTimeInterval(3 * day)))
        st.askLater(now: now, thresholdDays: 30)
        #expect(!st.shouldAsk(inactiveCount: 20, now: now.addingTimeInterval(29 * day)))
        #expect(st.shouldAsk(inactiveCount: 20, now: now.addingTimeInterval(30 * day)))
    }

    @Test func automaticRunsAtLaunchAndDaily() {
        var st = AutoArchiveState()
        #expect(st.isAutoRunDue(now: now, atLaunch: false)) // never ran
        st.lastAutoRunAt = now
        #expect(st.isAutoRunDue(now: now.addingTimeInterval(60), atLaunch: true))
        #expect(!st.isAutoRunDue(now: now.addingTimeInterval(23 * 3600), atLaunch: false))
        #expect(st.isAutoRunDue(now: now.addingTimeInterval(day), atLaunch: false))
    }

    @Test func archiveKeepsGroupAndUndoRestoresTheRun() {
        let work = UUID(), side = UUID()
        var s = [
            session("a", idleDays: 10, group: work, order: 0),
            session("b", idleDays: 10, group: work, order: 1),
            session("c", idleDays: 10, order: 0),
            session("d", idleDays: 10, group: side, order: 0),
        ]
        let run = ArchiveRun.archive([s[0].id, s[2].id, s[3].id], in: &s)
        #expect(run.count == 3)
        #expect(s[0].isArchived && s[2].isArchived && s[3].isArchived && !s[1].isArchived)
        #expect(s[0].groupId == work && s[3].groupId == side) // archived sessions keep their group

        // Meanwhile: a is dragged into Side, and Side is deleted.
        s[0].groupId = side
        s[0].order = 5
        run.undo(in: &s, existingGroups: [work])
        #expect(s.allSatisfy { !$0.isArchived })
        #expect(s[0].groupId == work && s[0].order == 0)
        #expect(GroupOps.members(of: work, in: s).map(\.name) == ["a", "b"])
        #expect(s[2].groupId == nil)
        #expect(s[3].groupId == nil) // its group is gone: Ungrouped
        #expect(GroupOps.members(of: nil, in: s).map(\.name) == ["c", "d"])
    }

    @Test func archiveSkipsAlreadyArchivedAndUnknownIds() {
        var s = [session("a", idleDays: 10, archived: true), session("b", idleDays: 10)]
        let run = ArchiveRun.archive([s[0].id, s[1].id, UUID()], in: &s)
        #expect(run.ids == [s[1].id])
        run.undo(in: &s, existingGroups: [])
        #expect(s[0].isArchived && !s[1].isArchived) // Undo doesn't touch what the run didn't archive
    }

    @Test func wording() {
        #expect(AutoArchive.overPhrase(days: 7) == "over a week")
        #expect(AutoArchive.overPhrase(days: 14) == "over 2 weeks")
        #expect(AutoArchive.overPhrase(days: 30) == "over 30 days")
        #expect(AutoArchive.oncePhrase(days: 7) == "once a week")
        #expect(AutoArchive.oncePhrase(days: 3) == "once every 3 days")
        #expect(AutoArchive.sessions(1) == "1 session" && AutoArchive.sessions(25) == "25 sessions")
        #expect(AutoArchive.age(of: session("x", idleDays: 21.5), now: now) == "21d")
        #expect(AutoArchiveMode.default == .ask && AutoArchive.defaultThresholdDays == 7)
    }
}

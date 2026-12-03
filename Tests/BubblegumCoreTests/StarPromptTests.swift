import Foundation
import Testing
@testable import BubblegumCore

@Suite struct StarPromptTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    /// Used on `days` days with `turns` finished turns.
    private func engaged(days: Int = 3, turns: Int = 10) -> StarPromptState {
        var s = StarPromptState()
        for d in 0..<days { s.recordActive(day: "2026-12-0\(d + 1)") }
        for _ in 0..<turns { s.recordFinishedTurn() }
        return s
    }

    @Test func notDueOnFirstLaunch() {
        var s = StarPromptState()
        s.recordActive(day: "2026-12-01")
        for _ in 0..<50 { s.recordFinishedTurn() }
        #expect(!s.isDue(now: now))
    }

    @Test func needsThreeDaysAndTenTurns() {
        #expect(engaged().isDue(now: now))
        #expect(!engaged(days: 2).isDue(now: now))
        #expect(!engaged(turns: 9).isDue(now: now))
    }

    @Test func countsEachDayOnce() {
        var s = StarPromptState()
        for _ in 0..<5 { s.recordActive(day: "2026-12-01") }
        s.recordActive(day: "2026-12-02")
        s.recordActive(day: "2026-12-02")
        #expect(s.activeDays == 2)
    }

    @Test func maybeLaterAsksOnceMoreAfter30Days() {
        var s = engaged()
        s.later(now: now)
        #expect(!s.isDue(now: now))
        #expect(!s.isDue(now: now.addingTimeInterval(29 * day)))
        #expect(s.isDue(now: now.addingTimeInterval(30 * day)))
        s.later(now: now.addingTimeInterval(30 * day))
        #expect(!s.isDue(now: now.addingTimeInterval(365 * day)))
    }

    @Test func dontAskAgainAndStarAreFinal() {
        var never = engaged()
        never.dontAskAgain()
        #expect(!never.isDue(now: now))

        var starred = engaged()
        starred.didOpenGitHub()
        #expect(!starred.isDue(now: now))
    }

    @Test func finishedTurn() {
        #expect(StarPrompt.isFinishedTurn(from: .working, to: .idle))
        #expect(StarPrompt.isFinishedTurn(from: .waiting, to: .idle))
        #expect(!StarPrompt.isFinishedTurn(from: .starting, to: .idle)) // launch, not a turn
        #expect(!StarPrompt.isFinishedTurn(from: .idle, to: .idle))
        #expect(!StarPrompt.isFinishedTurn(from: .working, to: .waiting))
    }

    @Test func survivesEncoding() throws {
        var s = engaged()
        s.later(now: now)
        let back = try JSONDecoder().decode(StarPromptState.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }

    @Test func dayKeyIsLocalCalendarDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        #expect(StarPrompt.dayKey(Date(timeIntervalSince1970: 0), calendar: cal) == "1970-01-01")
    }
}

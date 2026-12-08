import Foundation
import Testing
@testable import BubblegumCore

@Suite struct UpdatesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 60 * 60

    // MARK: Mode → Sparkle

    @Test func modesMapToSparkle() {
        #expect(UpdateMode.default == .ask)
        #expect(UpdateMode.ask.checksAutomatically && !UpdateMode.ask.downloadsAutomatically)
        #expect(UpdateMode.automatic.checksAutomatically && UpdateMode.automatic.downloadsAutomatically)
        #expect(!UpdateMode.never.checksAutomatically && !UpdateMode.never.downloadsAutomatically)
    }

    // MARK: Remind me tomorrow

    @Test func dismissedVersionWaitsADay() {
        var r = UpdateReminder()
        #expect(r.mayShow(version: "0.8.0", now: now))
        r.remindLater(version: "0.8.0", now: now)
        #expect(!r.mayShow(version: "0.8.0", now: now.addingTimeInterval(23 * hour)))
        #expect(r.mayShow(version: "0.8.0", now: now.addingTimeInterval(24 * hour)))
    }

    @Test func newerVersionShowsAtOnce() {
        var r = UpdateReminder()
        r.remindLater(version: "0.8.0", now: now)
        #expect(r.mayShow(version: "0.9.0", now: now.addingTimeInterval(hour)))
    }

    @Test func reminderRoundTrips() throws {
        var r = UpdateReminder()
        r.remindLater(version: "0.8.0", now: now)
        let back = try JSONDecoder().decode(UpdateReminder.self, from: JSONEncoder().encode(r))
        #expect(back == r)
    }

    // MARK: Text

    @Test func progressText() {
        #expect(UpdateText.progress(received: 14_300_000, expected: 38_600_000) == "14.3 MB of 38.6 MB")
        #expect(UpdateText.progress(received: 14_300_000, expected: nil) == "14.3 MB")
        #expect(UpdateText.progress(received: 14_300_000, expected: 0) == "14.3 MB")
        // A wrong expected size never reads "40 MB of 38 MB".
        #expect(UpdateText.progress(received: 40_000_000, expected: 38_600_000) == "40.0 MB of 40.0 MB")
        #expect(UpdateText.fraction(received: 19_300_000, expected: 38_600_000) == 0.5)
        #expect(UpdateText.fraction(received: 50, expected: 10) == 1)
        #expect(UpdateText.fraction(received: 5, expected: nil) == nil)
    }

    @Test func workingWarning() {
        #expect(UpdateText.workingWarning(count: 0) == nil)
        #expect(UpdateText.workingWarning(count: 1) == "1 session is still working. Relaunching stops it; it reopens as an ended session you can resume.")
        #expect(UpdateText.workingWarning(count: 2) == "2 sessions are still working. Relaunching stops them; they reopen as ended sessions you can resume.")
    }

    @Test func lastChecked() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Madrid")!
        let locale = Locale(identifier: "en_GB")
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 18))!
        let at = { (d: Int, h: Int, m: Int) in cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
        #expect(UpdateText.lastChecked(nil, now: today, calendar: cal, locale: locale) == "Not checked yet")
        #expect(UpdateText.lastChecked(at(8, 16, 40), now: today, calendar: cal, locale: locale) == "Last checked today at 16:40")
        #expect(UpdateText.lastChecked(at(7, 9, 5), now: today, calendar: cal, locale: locale) == "Last checked yesterday at 09:05")
        #expect(UpdateText.lastChecked(at(3, 9, 5), now: today, calendar: cal, locale: locale) == "Last checked on 3 Dec at 09:05")
    }

    // MARK: Release notes

    @Test func generatedGitHubNotesAreTrimmed() {
        let body = """
        <!-- Release notes generated using configuration in .github/release.yml at main -->
        ## What's Changed
        * [BUB-34]: Move the dictation mic into the terminal's right margin by @ysafr7 in https://github.com/Bubblegum-sh/bubblegum/pull/17
        * Fix the release build on Xcode 26 by @ysafr7 in https://github.com/Bubblegum-sh/bubblegum/pull/25
        * Bump deps by @dependabot[bot] in https://github.com/Bubblegum-sh/bubblegum/pull/30

        ## New Contributors
        * @someone made their first contribution in https://github.com/Bubblegum-sh/bubblegum/pull/12

        **Full Changelog**: https://github.com/Bubblegum-sh/bubblegum/compare/v0.6.0-alpha...v0.7.0-alpha
        """
        #expect(ReleaseNotes.blocks(markdown: body) == [
            .bullet("Move the dictation mic into the terminal's right margin"),
            .bullet("Fix the release build on Xcode 26"),
            .bullet("Bump deps"),
        ])
    }

    @Test func handWrittenNotesKeepTheirShape() {
        let body = "Big one.\r\n\r\n### Dictation\r\n- Speak your prompt, **on device**.\r\n+ `⌥Space` to talk\r\n"
        #expect(ReleaseNotes.blocks(markdown: body) == [
            .paragraph("Big one."),
            .heading("Dictation"),
            .bullet("Speak your prompt, **on device**."),
            .bullet("`⌥Space` to talk"),
        ])
    }

    @Test func htmlNotes() {
        let html = "<h2>Fixes</h2><ul><li>Faster &amp; smaller</li><li>[BUB-9]: Install help</li></ul>"
        #expect(ReleaseNotes.blocks(html: html) == [.heading("Fixes"), .bullet("Faster & smaller"), .bullet("Install help")])
    }
}

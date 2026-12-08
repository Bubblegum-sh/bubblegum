import Foundation

/// BUB-39: Settings › Updates › Install updates.
public enum UpdateMode: String, CaseIterable, Sendable {
    /// Check once a day and show the update window when a new version is out.
    case ask
    /// Check once a day, download in the background, install when the app quits.
    case automatic
    /// No automatic checks. Bubblegum › Check for Updates… still works.
    case never

    public static let `default` = UpdateMode.ask

    /// Sparkle's `automaticallyChecksForUpdates`.
    public var checksAutomatically: Bool { self != .never }
    /// Sparkle's `automaticallyDownloadsUpdates`.
    public var downloadsAutomatically: Bool { self == .automatic }

    public var label: String {
        switch self {
        case .ask: return "Ask me"
        case .automatic: return "Automatic"
        case .never: return "Never"
        }
    }

    public var hint: String {
        switch self {
        case .ask: return "Checks once a day and shows a window when a new version is out."
        case .automatic: return "Checks once a day, downloads in the background and installs when you quit."
        case .never: return "No automatic checks. Use Check Now or Bubblegum › Check for Updates…"
        }
    }
}

/// × or Esc on the update window means "remind me tomorrow": a background check doesn't show the same
/// version again until a day has passed. A check the user starts always shows it.
public struct UpdateReminder: Codable, Equatable, Sendable {
    public static let interval: TimeInterval = 24 * 60 * 60

    public var dismissedVersion: String?
    public var dismissedAt: Date?

    public init(dismissedVersion: String? = nil, dismissedAt: Date? = nil) {
        self.dismissedVersion = dismissedVersion
        self.dismissedAt = dismissedAt
    }

    public mutating func remindLater(version: String, now: Date) {
        dismissedVersion = version
        dismissedAt = now
    }

    /// Whether a background check may show `version` now.
    public func mayShow(version: String, now: Date) -> Bool {
        guard version == dismissedVersion, let at = dismissedAt else { return true }
        return now.timeIntervalSince(at) >= Self.interval
    }
}

/// Text for the update window and Settings › Updates.
public enum UpdateText {
    /// "14.3 MB of 38.6 MB", or "14.3 MB" while the size is unknown.
    public static func progress(received: UInt64, expected: UInt64?) -> String {
        let got = megabytes(received)
        guard let expected, expected > 0 else { return got }
        return "\(got) of \(megabytes(max(expected, received)))"
    }

    /// 0…1, or nil while the size is unknown.
    public static func fraction(received: UInt64, expected: UInt64?) -> Double? {
        guard let expected, expected > 0 else { return nil }
        return min(Double(received) / Double(expected), 1)
    }

    static func megabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }

    /// "2 sessions are still working. Relaunching stops them; …", or nil when none are.
    public static func workingWarning(count: Int) -> String? {
        guard count > 0 else { return nil }
        let subject = count == 1 ? "1 session is" : "\(count) sessions are"
        let them = count == 1 ? "it" : "them"
        let they = count == 1 ? "it reopens as an ended session" : "they reopen as ended sessions"
        return "\(subject) still working. Relaunching stops \(them); \(they) you can resume."
    }

    /// "Last checked today at 16:40" / "yesterday at …" / "on 3 Dec at …" / "Not checked yet".
    public static func lastChecked(_ date: Date?, now: Date, calendar: Calendar = .current,
                                   locale: Locale = .current) -> String {
        guard let date else { return "Not checked yet" }
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = locale
        time.dateStyle = .none
        time.timeStyle = .short
        let at = time.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return "Last checked today at \(at)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Last checked yesterday at \(at)"
        }
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = locale
        day.setLocalizedDateFormatFromTemplate(calendar.isDate(date, equalTo: now, toGranularity: .year) ? "d MMM" : "d MMM yyyy")
        return "Last checked on \(day.string(from: date)) at \(at)"
    }
}

/// The update window's "What’s new": the GitHub Release body (Markdown, embedded in the appcast),
/// cut down to what a user reads. GitHub's generated notes end each line with "by @user in <PR URL>",
/// start PR titles with a ticket ("[BUB-34]: "), and add "Full Changelog" and "New Contributors";
/// those are dropped.
public enum ReleaseNotes {
    public enum Block: Equatable, Sendable {
        case heading(String)
        case bullet(String)
        case paragraph(String)
    }

    public static func blocks(markdown: String) -> [Block] {
        var blocks: [Block] = []
        var skippingSection = false
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("<!--") { continue }
            if line.hasPrefix("#") {
                let title = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                skippingSection = ignoredSections.contains(title.lowercased())
                if !skippingSection, !redundantHeadings.contains(title.lowercased()), !title.isEmpty {
                    blocks.append(.heading(title))
                }
                continue
            }
            if skippingSection { continue }
            if line.lowercased().hasPrefix("**full changelog**") { continue }
            var isBullet = false
            for marker in ["* ", "- ", "+ "] where line.hasPrefix(marker) {
                line = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
                isBullet = true
                break
            }
            line = clean(line)
            guard !line.isEmpty else { continue }
            blocks.append(isBullet ? .bullet(line) : .paragraph(line))
        }
        return blocks
    }

    /// Plain text of HTML notes (`sparkle:format="html"`), one block per line.
    public static func blocks(html: String) -> [Block] {
        var text = html
        for tag in ["</li>", "</p>", "<br>", "<br/>", "<br />", "</h1>", "</h2>", "</h3>"] {
            text = text.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
        }
        text = text.replacingOccurrences(of: "<h[1-6][^>]*>", with: "\n## ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<li[^>]*>", with: "\n* ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, char) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            text = text.replacingOccurrences(of: entity, with: char)
        }
        return blocks(markdown: text)
    }

    private static let redundantHeadings: Set<String> = ["what's changed", "what’s changed", "what's new", "what’s new"]
    private static let ignoredSections: Set<String> = ["new contributors"]

    static func clean(_ line: String) -> String {
        var s = line
        // "… by @ysafr7 in https://github.com/org/repo/pull/17"
        s = s.replacingOccurrences(of: #"\s+by @[\w-]+(\[bot\])? in https?://\S+$"#, with: "", options: .regularExpression)
        // "[BUB-34]: Move the mic" / "[BUB-X]: …"
        s = s.replacingOccurrences(of: #"^\[[A-Z]+-[0-9X]+\]:?\s*"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }
}

import AppKit
import Combine
import Foundation
import BubblegumCore

enum AppAppearance: String, CaseIterable {
    case dark, light
}

/// The Settings window's toolbar tabs.
enum SettingsTab: String, CaseIterable {
    case general, providers, dictation, updates
}

/// The user settings (P-1): theme, font size, the quick-session folder and the default provider, stored in
/// UserDefaults and applied immediately (P-2).
@MainActor
final class AppSettings: ObservableObject {
    static let fontRange = 10...24
    static let defaultFontSize = 13

    @Published var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppAppearance()
        }
    }

    /// Always within `fontRange`: change it through `setFontSize` / increase / decrease / reset.
    /// (Clamping inside `didSet` would re-enter the `@Published` setter and recurse forever.)
    @Published private(set) var fontSize: Int {
        didSet { defaults.set(fontSize, forKey: Keys.fontSize) }
    }

    func setFontSize(_ size: Int) {
        let clamped = min(max(size, Self.fontRange.lowerBound), Self.fontRange.upperBound)
        if clamped != fontSize { fontSize = clamped }
    }

    var theme: Theme { Theme.forAppearance(appearance) }

    /// BUB-11: where a Quick session (⌘N) starts. Defaults to ~/Documents.
    @Published var quickSessionFolder: String {
        didSet {
            if quickSessionFolder == Self.defaultQuickSessionFolder {
                defaults.removeObject(forKey: Keys.quickSessionFolder)
            } else {
                defaults.set(quickSessionFolder, forKey: Keys.quickSessionFolder)
            }
            if RecentProjects.directoryExists(quickSessionFolder) { quickFolderMissing = false }
        }
    }

    /// BUB-10: the provider new sessions use unless another is picked in the New session sheet.
    /// Claude by default. When it stops being Ready, `SessionStore` falls back to another Ready
    /// provider without changing this choice.
    @Published var defaultProvider: ProviderID {
        didSet { defaults.set(defaultProvider.rawValue, forKey: Keys.defaultProvider) }
    }

    /// BUB-40: new sessions go at the top or the bottom of their group. Only affects sessions
    /// created afterwards. At the bottom by default.
    @Published var newSessionPosition: NewSessionPosition {
        didSet { defaults.set(newSessionPosition.rawValue, forKey: Keys.newSessionPosition) }
    }

    // MARK: BUB-38 Inactive sessions

    /// Ask me (the modal), Automatic or Never.
    @Published var autoArchiveMode: AutoArchiveMode {
        didSet { defaults.set(autoArchiveMode.rawValue, forKey: Keys.autoArchiveMode) }
    }
    /// "Inactive for more than": one of `AutoArchive.thresholdChoices` days.
    @Published var autoArchiveDays: Int {
        didSet { defaults.set(autoArchiveDays, forKey: Keys.autoArchiveDays) }
    }
    /// When to ask next and when Automatic last ran (not shown in Settings).
    var autoArchiveState: AutoArchiveState {
        didSet {
            if let data = try? JSONEncoder().encode(autoArchiveState) { defaults.set(data, forKey: Keys.autoArchiveState) }
        }
    }

    // MARK: BUB-39 Updates

    /// Install updates: Ask me (the update window), Automatic or Never. `UpdateController` applies it to Sparkle.
    /// BUB-41: the welcome window was shown (also set after Skip setup or Esc).
    var welcomeSeen: Bool {
        didSet { defaults.set(welcomeSeen, forKey: Keys.welcomeSeen) }
    }

    @Published var updateMode: UpdateMode {
        didSet { defaults.set(updateMode.rawValue, forKey: Keys.updateMode) }
    }
    /// Which version × / Esc put off, and when (not shown in Settings).
    var updateReminder: UpdateReminder {
        didSet {
            if let data = try? JSONEncoder().encode(updateReminder) { defaults.set(data, forKey: Keys.updateReminder) }
        }
    }

    // MARK: BUB-34 Dictation

    @Published var dictationEnabled: Bool {
        didSet { defaults.set(dictationEnabled, forKey: Keys.dictationEnabled) }
    }
    @Published var dictationShortcutMode: DictationShortcutMode {
        didSet { defaults.set(dictationShortcutMode.rawValue, forKey: Keys.dictationShortcutMode) }
    }
    /// Pass file and symbol names from the session folder to the recogniser.
    @Published var dictationCodeWords: Bool {
        didSet { defaults.set(dictationCodeWords, forKey: Keys.dictationCodeWords) }
    }
    /// Where words show while listening: the panel (default) or at the cursor.
    @Published var dictationLiveText: DictationLiveText {
        didSet { defaults.set(dictationLiveText.rawValue, forKey: Keys.dictationLiveText) }
    }
    @Published var dictationAfter: DictationAfter {
        didSet { defaults.set(dictationAfter.rawValue, forKey: Keys.dictationAfter) }
    }
    /// BCP-47 identifier of the dictation language. English (US) until another is picked.
    @Published var dictationLanguage: String {
        didSet { defaults.set(dictationLanguage, forKey: Keys.dictationLanguage) }
    }
    static let defaultDictationLanguage = "en-US"

    /// The tab Settings opens on next (not stored).
    @Published var settingsTab: SettingsTab = .general

    /// Set when a Quick session couldn't start because its folder is gone; Settings then
    /// highlights the Quick session folder row until a folder that exists is picked.
    @Published var quickFolderMissing = false

    static var defaultQuickSessionFolder: String {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Documents")
    }

    var isDefaultQuickSessionFolder: Bool { quickSessionFolder == Self.defaultQuickSessionFolder }

    func resetQuickSessionFolder() { quickSessionFolder = Self.defaultQuickSessionFolder }

    /// Folder picker for the Quick session folder; keeps the current one on cancel.
    func chooseQuickSessionFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder Quick sessions start in"
        let current = quickSessionFolder
        let start = RecentProjects.directoryExists(current) ? current : NSHomeDirectory()
        panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        quickSessionFolder = url.path
    }

    private let defaults: UserDefaults
    private enum Keys {
        static let appearance = "theme"
        static let fontSize = "terminalFontSize"
        static let quickSessionFolder = "quickSessionFolder"
        static let defaultProvider = "defaultProvider"
        static let newSessionPosition = "newSessionPosition"
        static let autoArchiveMode = "autoArchiveMode"
        static let autoArchiveDays = "autoArchiveDays"
        static let autoArchiveState = "autoArchiveState"
        static let updateMode = "updateMode"
        static let welcomeSeen = "welcomeSeen"
        static let updateReminder = "updateReminder"
        static let dictationEnabled = "dictationEnabled"
        static let dictationShortcutMode = "dictationShortcutMode"
        static let dictationCodeWords = "dictationCodeWords"
        static let dictationAfter = "dictationAfter"
        static let dictationLiveText = "dictationLiveText"
        static let dictationLanguage = "dictationLanguage"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        Self.migrateLegacyDefaults(into: defaults)
        appearance = AppAppearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .dark
        let stored = defaults.integer(forKey: Keys.fontSize)
        fontSize = Self.fontRange.contains(stored) ? stored : Self.defaultFontSize
        let folder = defaults.string(forKey: Keys.quickSessionFolder) ?? ""
        quickSessionFolder = folder.isEmpty ? Self.defaultQuickSessionFolder : folder
        defaultProvider = ProviderID(rawValue: defaults.string(forKey: Keys.defaultProvider) ?? "") ?? .claude
        newSessionPosition = NewSessionPosition(rawValue: defaults.string(forKey: Keys.newSessionPosition) ?? "") ?? .default
        autoArchiveMode = AutoArchiveMode(rawValue: defaults.string(forKey: Keys.autoArchiveMode) ?? "") ?? .default
        autoArchiveDays = AutoArchive.validThreshold(defaults.integer(forKey: Keys.autoArchiveDays))
        autoArchiveState = defaults.data(forKey: Keys.autoArchiveState)
            .flatMap { try? JSONDecoder().decode(AutoArchiveState.self, from: $0) } ?? AutoArchiveState()
        updateMode = UpdateMode(rawValue: defaults.string(forKey: Keys.updateMode) ?? "") ?? .default
        welcomeSeen = defaults.bool(forKey: Keys.welcomeSeen)
        updateReminder = defaults.data(forKey: Keys.updateReminder)
            .flatMap { try? JSONDecoder().decode(UpdateReminder.self, from: $0) } ?? UpdateReminder()
        dictationEnabled = defaults.object(forKey: Keys.dictationEnabled) as? Bool ?? true
        dictationShortcutMode = DictationShortcutMode(rawValue: defaults.string(forKey: Keys.dictationShortcutMode) ?? "") ?? .hold
        dictationCodeWords = defaults.object(forKey: Keys.dictationCodeWords) as? Bool ?? true
        dictationLiveText = DictationLiveText(rawValue: defaults.string(forKey: Keys.dictationLiveText) ?? "") ?? .panel
        dictationAfter = DictationAfter(rawValue: defaults.string(forKey: Keys.dictationAfter) ?? "") ?? .insert
        dictationLanguage = defaults.string(forKey: Keys.dictationLanguage) ?? Self.defaultDictationLanguage
    }

    /// The app used to be "Flamingo" (bundle id dev.flamingo.app) and before that "Terminal Flamingo"
    /// (dev.terminalflamingo.app); as a bare executable (e.g. from Xcode) the domain is the plain
    /// name. Copy the newest preferences once so theme, font size and the hook-sheet flag carry over.
    private static func migrateLegacyDefaults(into defaults: UserDefaults) {
        let done = "migratedLegacyDefaults"
        guard !defaults.bool(forKey: done) else { return }
        for domain in ["dev.flamingo.app", "Flamingo", "dev.terminalflamingo.app", "TerminalFlamingo"] {
            guard let old = UserDefaults(suiteName: domain) else { continue }
            for key in [Keys.appearance, Keys.fontSize, "didOfferHookInstall"] where defaults.object(forKey: key) == nil {
                if let value = old.object(forKey: key) { defaults.set(value, forKey: key) }
            }
        }
        defaults.set(true, forKey: done)
    }

    func increaseFont() { setFontSize(fontSize + 1) }
    func decreaseFont() { setFontSize(fontSize - 1) }
    func resetFont() { setFontSize(Self.defaultFontSize) }

    /// Menus, alerts and sheets follow the app theme too.
    func applyAppAppearance() {
        NSApp?.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
    }
}

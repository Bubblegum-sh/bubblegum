import AppKit
import Combine
import Sparkle
import BubblegumCore

/// BUB-39: in-app updates with Sparkle 2. The feed is `appcast.xml` on the latest GitHub Release
/// (`SUFeedURL` in Info.plist); there is no backend.
///
/// This is Sparkle's user driver: our own update window (`UpdateDialog`) and toasts instead of
/// Sparkle's standard UI. Settings › Updates picks the mode, which maps onto Sparkle like this:
///   Ask me    → checks on, downloads off: a new version shows the window.
///   Automatic → checks and downloads on: installs when the app quits, with a "ready" toast.
///   Never     → checks off. Check for Updates… still works.
@MainActor
final class UpdateController: NSObject, ObservableObject {
    struct Update: Equatable {
        let version: String
        let notes: [ReleaseNotes.Block]
    }

    /// What the update window shows.
    enum Dialog: Equatable {
        /// "A new version of Bubblegum is available": Never update · Install now · Always update automatically.
        case available(Update)
        /// Install now: progress in the same window, with Cancel.
        case downloading(Update, received: UInt64, expected: UInt64?)
        /// Downloaded; Sparkle is unpacking and checking it (can't be cancelled).
        case preparing(Update)
        /// Install when I quit · Install and Relaunch (warns about working sessions).
        case ready(Update)

        var update: Update {
            switch self {
            case .available(let u), .downloading(let u, _, _), .preparing(let u), .ready(let u): return u
            }
        }
    }

    struct Toast: Equatable, Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        /// Shows Restart, which installs the update and relaunches.
        var restart = false
        /// Stays until dismissed (it carries an action) rather than fading after a few seconds.
        var sticky = false
    }

    @Published private(set) var dialog: Dialog? {
        didSet { store.updateDialogVisible = dialog != nil }
    }
    @Published private(set) var toast: Toast?
    /// A check the user started (menu or Check Now) is running.
    @Published private(set) var isChecking = false
    @Published private(set) var lastChecked: Date?
    /// False when this build can't update itself (not an .app, or no feed or update key in
    /// Info.plist, as in a local dev build). `unavailableReason` says why.
    @Published private(set) var isAvailable = false
    private(set) var unavailableReason = "Updates aren’t set up in this build."

    private let settings: AppSettings
    private let store: SessionStore
    private var updater: SPUUpdater?
    private var modeObserver: AnyCancellable?
    private var toastTimer: Timer?

    /// Sparkle's pending question: from `showUpdateFound` (install / dismiss / skip) or `showReady`.
    private var reply: ((SPUUserUpdateChoice) -> Void)?
    private var cancelDownload: (() -> Void)?
    /// Automatic mode's "install now and relaunch", from `willInstallUpdateOnQuit`.
    private var immediateInstall: (() -> Void)?
    /// The update Sparkle is working on.
    private var current: Update?
    /// "Always update automatically" was clicked: download without the window, toast when ready.
    private var silent = false
    /// Restart in the "ready" toast asked Sparkle to resume the pending install; relaunch when it does.
    private var relaunchWhenFound = false

    init(settings: AppSettings, store: SessionStore) {
        self.settings = settings
        self.store = store
        super.init()
    }

    // MARK: Start

    func start() {
        let info = Bundle.main.infoDictionary ?? [:]
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            unavailableReason = "Updates work only in the Bubblegum app."
            return
        }
        guard let feed = info["SUFeedURL"] as? String, !feed.isEmpty,
              let key = info["SUPublicEDKey"] as? String, !key.isEmpty else {
            unavailableReason = "Updates aren’t set up in this build (no update key)."
            return
        }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        self.updater = updater
        apply(settings.updateMode)
        do {
            try updater.start()
        } catch {
            NSLog("Bubblegum: Sparkle didn’t start: \(error.localizedDescription)")
            unavailableReason = "Updates couldn’t start: \(error.localizedDescription)"
            self.updater = nil
            return
        }
        isAvailable = true
        lastChecked = updater.lastUpdateCheckDate
        modeObserver = settings.$updateMode.dropFirst().removeDuplicates().sink { [weak self] mode in
            self?.apply(mode)
        }
    }

    private func apply(_ mode: UpdateMode) {
        guard let updater else { return }
        updater.automaticallyChecksForUpdates = mode.checksAutomatically
        updater.automaticallyDownloadsUpdates = mode.downloadsAutomatically
    }

    // MARK: Actions

    var canCheck: Bool { isAvailable && !isChecking }

    /// Bubblegum › Check for Updates… and Settings › Check Now: works in every mode.
    func checkForUpdates() {
        guard let updater else {
            showToast(Toast(title: "Can’t check for updates", subtitle: unavailableReason))
            return
        }
        if dialog != nil { showUpdateInFocus(); return }
        updater.checkForUpdates()
    }

    /// Install now: download in the window, then ask to relaunch.
    func installNow() {
        guard case .available(let update) = dialog else { return }
        dialog = .downloading(update, received: 0, expected: nil)
        answer(.install)
    }

    /// Always update automatically: mode → Automatic, download in the background, install on quit.
    func updateAutomatically() {
        guard let update = dialog?.update else { return }
        settings.updateMode = .automatic
        silent = true
        dialog = nil
        showToast(Toast(title: "Automatic updates are on",
                        subtitle: "\(update.version) is downloading. It installs when you quit Bubblegum."))
        answer(.install)
    }

    /// Never update: mode → Never.
    func neverUpdate() {
        settings.updateMode = .never
        dialog = nil
        answer(.dismiss)
        showToast(Toast(title: "Updates are off", subtitle: "Turn them on in Settings › Updates."))
    }

    /// × or Esc on "available": remind me tomorrow.
    func remindLater() {
        guard case .available(let update) = dialog else { return }
        settings.updateReminder.remindLater(version: update.version, now: Date())
        dialog = nil
        answer(.dismiss)
    }

    /// Cancel while downloading. Sparkle then dismisses the installation.
    func cancelDownloading() {
        if let update = dialog?.update { settings.updateReminder.remindLater(version: update.version, now: Date()) }
        let cancel = cancelDownload
        cancelDownload = nil
        dialog = nil
        cancel?()
    }

    func installAndRelaunch() {
        guard case .ready = dialog else { return }
        answer(.install)
    }

    /// Install when I quit: Sparkle keeps the prepared update and installs it when the app quits.
    func installWhenQuitting() {
        guard case .ready(let update) = dialog else { return }
        dialog = nil
        answer(.dismiss)
        showReadyToast(version: update.version)
    }

    /// Restart in the "ready" toast.
    func restartToUpdate() {
        dismissToast()
        if let immediateInstall {
            immediateInstall()
        } else if let updater {
            // Sparkle still holds the prepared install: a check resumes it (stage .installing),
            // and `showUpdateFound` answers Install, which relaunches.
            relaunchWhenFound = true
            updater.checkForUpdates()
        }
    }

    func dismissToast() {
        toastTimer?.invalidate()
        toast = nil
    }

    private func answer(_ choice: SPUUserUpdateChoice) {
        let reply = self.reply
        self.reply = nil
        reply?(choice)
    }

    private func showReadyToast(version: String) {
        showToast(Toast(title: "Bubblegum \(version) is ready", subtitle: "It installs the next time you quit.",
                        restart: true, sticky: true))
    }

    private func showToast(_ toast: Toast) {
        self.toast = toast
        toastTimer?.invalidate()
        guard !toast.sticky else { return }
        toastTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if self?.toast?.id == toast.id { self?.toast = nil } }
        }
    }

    /// The update window lives in the main window; bring it forward (a check from Settings, say).
    private func bringMainWindowForward() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first { $0.toolbar?.identifier == WindowChrome.toolbarIdentifier }?.makeKeyAndOrderFront(nil)
    }

    private func refreshLastChecked() {
        lastChecked = updater?.lastUpdateCheckDate ?? lastChecked
    }

    private static func update(from item: SUAppcastItem) -> Update {
        let text = item.itemDescription ?? ""
        let notes = item.itemDescriptionFormat == "html"
            ? ReleaseNotes.blocks(html: text)
            : ReleaseNotes.blocks(markdown: text)
        return Update(version: item.displayVersionString, notes: notes)
    }

    // MARK: Debug

    #if DEBUG
    /// `BUBBLEGUM_SNAPSHOT_STEPS`: the window and toasts with sample data, no Sparkle.
    func debugShow(_ step: String) {
        let sample = Update(version: "0.8.0", notes: ReleaseNotes.blocks(markdown: """
        ## What's Changed
        * [BUB-39]: Updates inside the app, this window by @ysafr7 in https://github.com/Bubblegum-sh/bubblegum/pull/31
        * [BUB-38]: Auto-archive for sessions inactive for over a week by @ysafr7 in https://github.com/Bubblegum-sh/bubblegum/pull/28
        * Dictation: speak your prompt, **on device** by @ysafr7 in https://github.com/Bubblegum-sh/bubblegum/pull/17
        * Setting to add new sessions at the top or bottom of the list by @ysafr7 in https://github.com/Bubblegum-sh/bubblegum/pull/27
        """))
        switch step {
        case "updateprompt": dialog = .available(sample)
        case "updatedownloading": dialog = .downloading(sample, received: 14_300_000, expected: 38_600_000)
        case "updateready": dialog = .ready(sample)
        case "updateauto": dialog = .available(sample); updateAutomatically()
        case "updatenever": dialog = .available(sample); neverUpdate()
        case "updateonquit": dialog = .ready(sample); installWhenQuitting()
        case "updateclose": dialog = nil
        default: break
        }
    }
    #endif
}

// MARK: - SPUUserDriver

extension UpdateController: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // Our mode decides; Sparkle's own "check automatically?" question never shows.
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: settings.updateMode.checksAutomatically, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        isChecking = true
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        isChecking = false
        refreshLastChecked()
        let update = Self.update(from: appcastItem)

        if relaunchWhenFound, state.stage == .installing {
            relaunchWhenFound = false
            reply(.install)
            return
        }
        relaunchWhenFound = false
        if appcastItem.isInformationOnlyUpdate {
            reply(.dismiss)
            // Only a web page: the feed shouldn't be able to open a file or another app's URL scheme.
            if state.userInitiated, let url = appcastItem.infoURL, url.scheme?.lowercased() == "https" {
                NSWorkspace.shared.open(url)
            }
            return
        }
        // A background check doesn't bring back a version put off with × today.
        if !state.userInitiated, settings.updateMode == .ask,
           !settings.updateReminder.mayShow(version: update.version, now: Date()) {
            reply(.dismiss)
            return
        }

        self.reply = reply
        current = update
        silent = false
        dialog = state.stage == .installing ? .ready(update) : .available(update)
        bringMainWindowForward()
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        // Only for notes linked from the appcast; ours are embedded, but handle it anyway.
        guard let update = current, let text = String(data: downloadData.data, encoding: .utf8) else { return }
        let isHTML = downloadData.mimeType?.contains("html") == true || text.contains("<li")
        let withNotes = Update(version: update.version, notes: isHTML ? ReleaseNotes.blocks(html: text) : ReleaseNotes.blocks(markdown: text))
        current = withNotes
        if case .available = dialog { dialog = .available(withNotes) }
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        isChecking = false
        refreshLastChecked()
        // Sparkle's text covers "up to date" and the cases where a newer version needs a newer macOS.
        let ns = error as NSError
        let detail = ns.localizedRecoverySuggestion ?? "Bubblegum \(AppVersion.version) is the newest version."
        showToast(Toast(title: "You’re up to date", subtitle: detail))
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let wasChecking = isChecking
        isChecking = false
        refreshLastChecked()
        dialog = nil
        reply = nil
        cancelDownload = nil
        silent = false
        showToast(Toast(title: wasChecking ? "Couldn’t check for updates" : "Couldn’t update Bubblegum",
                        subtitle: error.localizedDescription))
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
        if !silent, let update = current { dialog = .downloading(update, received: 0, expected: nil) }
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        guard case .downloading(let update, _, _) = dialog else { return }
        dialog = .downloading(update, received: 0, expected: expectedContentLength)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard case .downloading(let update, let received, let expected) = dialog else { return }
        dialog = .downloading(update, received: received + length, expected: expected)
    }

    func showDownloadDidStartExtractingUpdate() {
        cancelDownload = nil
        if !silent, let update = dialog?.update ?? current { dialog = .preparing(update) }
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard let update = dialog?.update ?? current else { reply(.dismiss); return }
        if silent {
            // Always update automatically: keep it for when the app quits, and say it's ready.
            silent = false
            reply(.dismiss)
            showReadyToast(version: update.version)
            return
        }
        self.reply = reply
        dialog = .ready(update)
        bringMainWindowForward()
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        dialog = nil
        reply = nil
        cancelDownload = nil
        isChecking = false
        silent = false
        refreshLastChecked()
    }

    func showUpdateInFocus() {
        bringMainWindowForward()
    }
}

// MARK: - SPUUpdaterDelegate

extension UpdateController: SPUUpdaterDelegate {
    /// Automatic mode: Sparkle downloaded and prepared an update in the background. It installs when the
    /// app quits; the toast's Restart installs it now.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        immediateInstall = immediateInstallHandler
        showReadyToast(version: item.displayVersionString)
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        refreshLastChecked()
    }
}

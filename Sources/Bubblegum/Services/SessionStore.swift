import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import BubblegumCore

/// Source of truth for sessions, selection, search and archive state.
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [Session] = [] {
        didSet { updateBadge() }
    }
    @Published private(set) var selectedId: UUID? {
        didSet {
            guard selectedId != oldValue else { return }
            git.track(selected?.directory)
            // Session Info closes when another session is selected.
            if infoSessionId != nil && infoSessionId != selectedId { infoSessionId = nil }
        }
    }
    @Published private(set) var groups: [SessionGroup] = []
    @Published var query: String = ""
    @Published var archivedOpen: Bool = true { didSet { if archivedOpen != oldValue { persist() } } }
    @Published var ungroupedOpen: Bool = true { didSet { if ungroupedOpen != oldValue { persist() } } }

    // UI state
    @Published var renamingId: UUID?
    /// True when `renamingId` is being edited in the top bar rather than its sidebar row.
    @Published private(set) var renamingInHeader = false
    @Published var showQuickSwitcher = false
    /// BUB-24: ⌘ is being held alone, so sidebar rows show their ⌘1…⌘9 badges.
    @Published var shortcutHintsVisible = false
    /// The New session sheet (⌘T) and its filter / focused row.
    @Published var showNewSession = false
    @Published var newSessionFilter = ""
    @Published var newSessionIndex = 0
    @Published private(set) var recents = RecentProjects()
    /// BUB-10: the provider picked in the New session sheet (preselected with the default, or
    /// Terminal from ⌥⌘T, BUB-19).
    @Published var newSessionProvider: ProviderID = .claude
    @Published var quickSwitcherHighlight: UUID?
    /// Hooks are installed for every installed provider (Claude until detection has run).
    @Published var hooksInstalled = false
    @Published var showHookSheet = false
    @Published var errorMessage: String?
    @Published var errorTitle = "Something went wrong"
    @Published var confirmRestartId: UUID?
    @Published var confirmDeleteId: UUID?
    /// The session whose Session Info popover is open.
    @Published private(set) var infoSessionId: UUID?
    /// A just-created session whose name goes into edit mode once the "start a group" sheet
    /// offered for it closes (BUB-8).
    private var pendingRenameId: UUID?
    /// Group heading being renamed inline.
    @Published var renamingGroupId: UUID?
    /// Group waiting for the Delete group confirmation.
    @Published var confirmDeleteGroupId: UUID?
    /// The Create group sheet, when open.
    @Published var groupSheet: GroupSheetRequest?
    /// Sidebar drag in progress, and where its drop would land.
    @Published var sidebarDrag: SidebarDragItem?
    @Published var dropMark: SidebarDropMark?
    /// Set while the New session sheet was opened from a group's "Add new session".
    @Published private(set) var newSessionGroupId: UUID?
    /// Incremented to ask the sidebar to focus the search field (⌘F).
    @Published private(set) var searchFocusRequest = 0
    /// Incremented to ask the main window to open Settings (a Quick session whose folder is gone).
    @Published private(set) var settingsOpenRequest = 0
    /// Incremented to ask the terminal host to take keyboard focus (T-2).
    @Published private(set) var terminalFocusRequest = 0
    /// BUB-41: the welcome window, and the step it shows.
    @Published private(set) var showWelcome = false
    @Published var welcomeStep: WelcomeStep = .welcome
    /// The hooks sheet waits until the welcome window closes.
    private var hookSheetAfterWelcome = false
    /// BUB-38: the "N sessions inactive" modal, when shown.
    @Published private(set) var autoArchivePrompt: AutoArchivePrompt?
    /// BUB-38: the bottom-right toast after an archive run (or "We won’t ask again").
    @Published private(set) var archiveToast: ArchiveToast?
    /// BUB-39: the update window is up (set by `UpdateController`). It counts as modal UI, and the
    /// terminal gets the keyboard back when it closes.
    @Published var updateDialogVisible = false {
        didSet { if oldValue && !updateDialogVisible { terminalFocusRequest += 1 } }
    }

    let terminals = TerminalRegistry()
    let git = GitMonitor()
    let notifier = Notifier()
    let paths: AppPaths
    let settings: AppSettings
    let providers: ProviderDetector
    /// BUB-26: the GitHub star prompt.
    let starPrompt: StarPromptController
    private let installer: HookInstaller
    private var providerObservers: Set<AnyCancellable> = []
    private var watcher: HookEventWatcher?
    private var started = false
    private var mouseDownMonitor: Any?
    /// BUB-19: polls terminal sessions' foreground process (Running status, agent exit fallback).
    private var foregroundTimer: Timer?
    /// BUB-21: checks every session's folder every few seconds.
    private var folderTimer: Timer?
    /// A folder check is still running (a stalled network drive must not pile them up).
    private var folderCheckInFlight = false
    /// BUB-38: looks for inactive sessions every hour (Automatic runs once a day of these).
    private var autoArchiveTimer: Timer?
    private var archiveToastTimer: Timer?
    /// The last foreground process group seen per terminal session, and what it runs.
    private var foregroundSeen: [UUID: (pid: pid_t, command: ForegroundProcess.Command?)] = [:]

    init(paths: AppPaths = .standard, settings: AppSettings, providers: ProviderDetector, starPrompt: StarPromptController) {
        self.paths = paths
        self.settings = settings
        self.providers = providers
        self.starPrompt = starPrompt
        self.installer = HookInstaller(paths: paths)
        LegacyMigration.run(paths: paths) // from "Flamingo" / "Terminal Flamingo": data folder + hook paths
        installer.updateScriptIfOutdated()
        let loaded = PersistedState.loadForApp(from: paths.sessionsFile)
        if let state = loaded.state {
            sessions = state.sessions.map { var s = $0; s.status = .paused; return s }
            groups = state.groups
            selectedId = state.selectedId.flatMap { id in sessions.contains { $0.id == id } ? id : nil }
            archivedOpen = state.archivedOpen
            ungroupedOpen = state.ungroupedOpen
        }
        if let backup = loaded.backup {
            let what = loaded.state == nil ? "Saved sessions couldn’t be read" : "Some saved sessions couldn’t be read"
            showError(what, "The original file was kept at \(Session.abbreviate(backup.path)).")
        }
        if selectedId == nil { selectedId = sessions.first { !$0.isArchived }?.id }
        recents = RecentProjects.load(from: paths.recentsFile)
        if recents.prune() { saveRecents() }
    }

    /// Called once the app has finished launching.
    func start() {
        guard !started else { return }
        started = true

        terminals.onExit = { [weak self] id, code in self?.processExited(id, exitCode: code) }
        terminals.onTitle = { [weak self] id, title in self?.titleChanged(id, title: title) }
        terminals.onAgentStatus = { [weak self] id, status in self?.agentStatusReported(id, status) }
        notifier.onOpen = { [weak self] id in self?.select(id, focusTerminal: true) }
        // BUB-41: on the first launch the welcome window asks for notifications (step 3).
        let hookKey = "didOfferHookInstall"
        let firstLaunch = Welcome.shouldShowAtLaunch(seen: settings.welcomeSeen, hasSessions: !sessions.isEmpty,
                                                     wasOfferedHooks: UserDefaults.standard.bool(forKey: hookKey))
        notifier.setUp(requestPermission: !firstLaunch)
        if firstLaunch { openWelcome() }

        // Views read provider state through the store (default fallback, row prefix, footer).
        providers.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &providerObservers)
        providers.$statuses
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshHookState() }
            .store(in: &providerObservers)
        settings.$defaultProvider
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &providerObservers)
        providers.refresh()

        watcher = HookEventWatcher(directory: paths.eventsDirectory) { [weak self] events in
            self?.handle(events)
        }
        watcher?.start()
        mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.clearStaleSidebarDrag()
            return event
        }
        git.start()
        git.track(selected?.directory)
        foregroundTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollForeground() }
        }
        folderTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkFolders() }
        }
        checkFolders()

        refreshHookState()
        if !hooksInstalled && !UserDefaults.standard.bool(forKey: hookKey) {
            UserDefaults.standard.set(true, forKey: hookKey)
            // Never on top of the welcome window: it comes once that closes.
            if showWelcome { hookSheetAfterWelcome = true } else { showHookSheet = true }
        }

        if let id = selectedId { open(id) }
        updateBadge()

        // BUB-38: existing users have been using Bubblegum since their oldest session.
        if settings.autoArchiveState.firstUseAt == nil {
            settings.autoArchiveState.firstUseAt = min(Date(), sessions.map(\.createdAt).min() ?? Date())
        }
        checkInactiveSessions(atLaunch: true)
        autoArchiveTimer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkInactiveSessions(atLaunch: false) }
        }
    }

    // MARK: Lookup

    func session(_ id: UUID?) -> Session? {
        guard let id else { return nil }
        return sessions.first { $0.id == id }
    }

    var selected: Session? { session(selectedId) }

    var sidebarItems: [SidebarItem] {
        SidebarLayout.items(sessions: sessions, groups: groups, query: query, archivedOpen: archivedOpen, ungroupedOpen: ungroupedOpen)
    }

    var visibleIds: [UUID] { SidebarLayout.visibleIds(sidebarItems) }

    /// Sessions ⌘1…⌘9 switch to, in order (BUB-24).
    var shortcutIds: [UUID] { SidebarLayout.shortcutIds(sidebarItems, sessions: sessions) }

    func group(_ id: UUID?) -> SessionGroup? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }

    /// Groups in sidebar order.
    var sortedGroups: [SessionGroup] { GroupOps.sorted(groups) }

    // MARK: Providers (BUB-10)

    /// The provider new sessions use: the default from Settings while it is Ready, otherwise
    /// the first Ready one (`defaultProviderFellBack`).
    var effectiveDefaultProvider: ProviderID {
        ProviderRules.effectiveDefault(stored: settings.defaultProvider, statuses: providers.statuses).provider
    }

    var defaultProviderFellBack: Bool {
        ProviderRules.effectiveDefault(stored: settings.defaultProvider, statuses: providers.statuses).fellBack
    }

    /// Providers whose hooks should be installed: every installed one (Claude before detection).
    var hookProviders: [ProviderID] {
        guard let statuses = providers.statuses else { return [.claude] }
        return statuses.filter(\.isInstalled).map(\.id)
    }

    /// Installed providers that are missing hooks (updated by `refreshHookState`).
    @Published private(set) var providersMissingHooks: [ProviderID] = []

    private func isFocused(_ id: UUID) -> Bool {
        NSApp.isActive && selectedId == id
    }

    // MARK: Create / open

    /// S-1: ⌘T or "+" opens the New session sheet. From a group's "Add new session" it is
    /// titled for that group and the new session goes into it; any other way, Ungrouped.
    /// `terminal` (⌥⌘T, BUB-19) opens it with Terminal picked instead of the default provider.
    func showNewSessionSheet(inGroup groupId: UUID? = nil, terminal: Bool = false) {
        showQuickSwitcher = false
        newSessionGroupId = group(groupId)?.id
        if recents.prune() { saveRecents() }
        newSessionFilter = ""
        newSessionIndex = 0
        newSessionProvider = terminal ? .terminal : effectiveDefaultProvider
        showNewSession = true
    }

    /// The sheet is set to start a terminal rather than an agent.
    var newSessionIsTerminal: Bool { newSessionProvider == .terminal }

    func closeNewSessionSheet() {
        showNewSession = false
        newSessionGroupId = nil
        terminalFocusRequest += 1
    }

    /// Recent rows as shown in the sheet (filtered, newest first, max 9).
    var visibleRecents: [RecentProject] { recents.visible(filter: newSessionFilter) }

    func sessionCount(inFolder path: String) -> Int {
        let p = (path as NSString).standardizingPath
        return sessions.filter { ($0.directory as NSString).standardizingPath == p }.count
    }

    /// The group a session created right now goes into: the sheet's group while it is open.
    private func takeNewSessionGroup() -> UUID? {
        defer { newSessionGroupId = nil }
        return showNewSession ? newSessionGroupId : nil
    }

    /// The provider for a project session created right now: the sheet's pick while it is open
    /// (if still Ready), otherwise the default.
    private func takeNewSessionProvider() -> ProviderID {
        let fallback = effectiveDefaultProvider
        guard showNewSession else { return fallback }
        if newSessionProvider == .terminal { return .terminal } // always available
        if let statuses = providers.statuses, !ProviderRules.ready(statuses).contains(newSessionProvider) { return fallback }
        return newSessionProvider
    }

    /// Opening a recent project always creates a new session in that folder.
    func openRecent(at index: Int) {
        let list = visibleRecents
        guard list.indices.contains(index) else { return }
        let path = list[index].path
        let provider = takeNewSessionProvider()
        let groupId = takeNewSessionGroup()
        showNewSession = false
        guard RecentProjects.directoryExists(path) else {
            recents.prune()
            saveRecents()
            showError("Project folder not found", "\(Session.abbreviate(path)) no longer exists.")
            return
        }
        createSession(directory: path, groupId: groupId, provider: provider)
    }

    /// Quick session (⌘N): no project, starts in the Quick session folder from Settings
    /// (~/Documents by default) with the default provider, or as a terminal when the sheet has
    /// Terminal picked (BUB-19). If that folder is gone, Settings opens with the row highlighted.
    func startQuickSession() {
        let folder = settings.quickSessionFolder
        guard RecentProjects.directoryExists(folder) else {
            showNewSession = false
            newSessionGroupId = nil
            settings.quickFolderMissing = true
            settingsOpenRequest += 1
            return
        }
        let provider: ProviderID = showNewSession && newSessionIsTerminal ? .terminal : effectiveDefaultProvider
        let groupId = takeNewSessionGroup()
        showNewSession = false
        let base = provider == .terminal ? SessionNaming.quickTerminalName : SessionNaming.quickSessionName
        let name = SessionNaming.unique(base, existing: sessions.map(\.name))
        createSession(directory: folder, name: name, groupId: groupId, quick: true, provider: provider)
    }

    /// Open project… (⌘O): folder picker.
    func openProjectWithPicker() {
        let provider = takeNewSessionProvider()
        let groupId = takeNewSessionGroup()
        showNewSession = false
        showQuickSwitcher = false
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = provider == .terminal ? "Open Terminal" : "Start Session"
        panel.message = provider == .terminal
            ? "Choose a folder to open a \(LaunchCommand.shellName()) prompt in"
            : "Choose a project folder to run \(provider.descriptor.fullName) in"
        if let dir = selected?.directory { panel.directoryURL = URL(fileURLWithPath: dir) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        createSession(directory: url.path, groupId: groupId, provider: provider)
    }

    func createSession(directory: String, name: String? = nil, groupId: UUID? = nil, quick: Bool = false,
                       provider: ProviderID? = nil) {
        let name = name ?? SessionNaming.unique(SessionNaming.defaultName(for: directory), existing: sessions.map(\.name))
        let groupId = group(groupId)?.id
        // First session in a folder (not a quick one, not one in ~, not one already put in a
        // group): offer to start a group for it.
        let firstInFolder = !quick && groupId == nil && directory != NSHomeDirectory() && sessionCount(inFolder: directory) == 0
        let s = Session(name: name, directory: directory, provider: provider ?? effectiveDefaultProvider, groupId: groupId,
                        order: GroupOps.newOrder(in: groupId, at: settings.newSessionPosition, sessions: sessions),
                        status: .paused)
        sessions.append(s)
        query = ""
        if let groupId { setCollapsed(groupId, false) }
        // BUB-8: the new row's name starts in edit mode, so the session can be named right away;
        // the terminal takes focus once the name is saved or cancelled. When the "start a group"
        // sheet is offered, editing starts after it closes.
        renamingInHeader = false
        if firstInFolder {
            renamingId = nil
            pendingRenameId = s.id
        } else {
            renamingId = s.id
        }
        select(s.id, focusTerminal: false)
        persist()
        if firstInFolder {
            groupSheet = GroupSheetRequest(mode: .newFolder, sessionId: s.id, suggestedName: SessionNaming.defaultName(for: directory))
        }
    }

    /// Selecting is "opening": a Paused session resumes (S-5).
    func select(_ id: UUID, focusTerminal: Bool = true) {
        guard session(id) != nil else { return }
        if renamingId != nil && renamingId != id { renamingId = nil }
        reveal(id)
        selectedId = id
        open(id)
        if NSApp.isActive { markRead(id) }
        if focusTerminal { terminalFocusRequest += 1 }
        persist()
    }

    private func open(_ id: UUID) {
        guard let s = session(id) else { return }
        if s.status == .paused || s.status == .folderMissing || (s.status.isRunning && !terminals.isRunning(id)) {
            launch(id, resume: true)
        }
    }

    private func launch(_ id: UUID, resume requested: Bool) {
        guard let s = session(id) else { return }
        // BUB-21: nothing starts without its folder, and nothing about the session changes (a
        // "New session" here must not drop the link to its saved conversation).
        guard SessionFolder.state(of: s.directory) == .present else {
            folderMissing(id)
            return
        }
        // Resume only a conversation the CLI actually saved (a session that never got a message
        // has none, and `--resume` would fail on it). Claude and Gemini get a new conversation's
        // id up front (`--session-id`); Codex reports its id through its SessionStart hook.
        let claimed = Set(sessions.filter { $0.id != id }.compactMap(\.providerSessionId))
        let plan = ProviderResume.plan(for: s, resume: requested, claimedIds: claimed, paths: paths)
        var isNew = false
        if case .new = plan.mode { isNew = true }
        terminals.start(s, mode: plan.mode)
        // Every project session start updates recents (sessions in ~ or in the Quick session
        // folder are skipped).
        recents.record(path: s.directory, skipping: [settings.quickSessionFolder])
        saveRecents()
        foregroundSeen[id] = nil
        mutate(id) {
            $0.status = s.isTerminal ? .shell : .starting
            $0.commandNotFound = false
            $0.statusFromTerminal = false
            $0.exitCode = nil
            $0.terminalTitle = nil
            $0.lastMessage = nil
            $0.activeAgent = nil
            $0.exitedAgent = nil
            $0.foregroundCommand = nil
            if s.isTerminal {
                // A fresh shell; the last agent's conversation stays for export and Session Info.
            } else if isNew {
                $0.providerSessionId = plan.storeId
                $0.launchedAt = Date()
                $0.modelInfo = nil
            } else if let found = plan.storeId {
                $0.providerSessionId = found
            }
        }
        // Not while its new name is being typed (or about to be, see `pendingRenameId`).
        if id == selectedId && renamingId != id && pendingRenameId != id { terminalFocusRequest += 1 }
    }

    /// S-7: "Resume" on an ended session.
    func resume(_ id: UUID) { launch(id, resume: true) }

    /// S-7: "New session" on an ended session: a fresh conversation in the same folder, same provider.
    func startFresh(_ id: UUID) {
        launch(id, resume: false)
        persist()
    }

    // MARK: Restart / delete

    /// S-6: confirm only when Working (or, in a terminal, running a command).
    func requestRestart(_ id: UUID? = nil) {
        guard let id = id ?? selectedId, let s = session(id) else { return }
        if s.status == .working || s.status == .running { confirmRestartId = id } else { restart(id) }
    }

    func restart(_ id: UUID) {
        confirmRestartId = nil
        launch(id, resume: true)
    }

    func requestDelete(_ id: UUID) { confirmDeleteId = id }

    /// S-8: terminates the process and removes it; the provider's transcript on disk is untouched.
    func delete(_ id: UUID) {
        confirmDeleteId = nil
        delete(Set([id]))
    }

    /// Removes several sessions in one pass (Delete group and its sessions). The selection moves
    /// once, to the nearest visible session that is not being deleted, so no session that is
    /// about to go away gets selected (and launched) on the way.
    private func delete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if let r = renamingId, ids.contains(r) { renamingId = nil }
        if let i = infoSessionId, ids.contains(i) { infoSessionId = nil }
        for id in ids {
            terminals.remove(id)
            notifier.clear(sessionId: id)
        }
        let visible = visibleIds
        sessions.removeAll { ids.contains($0.id) }
        if let sel = selectedId, ids.contains(sel) {
            let idx = visible.firstIndex(of: sel) ?? 0
            let before = visible[..<min(idx, visible.count)].reversed().filter { session($0) != nil }
            let after = visible[min(idx, visible.count)...].filter { session($0) != nil }
            selectedId = after.first ?? before.first ?? sessions.first { !$0.isArchived }?.id ?? sessions.first?.id
            if let next = selectedId { select(next) }
        }
        persist()
    }

    // MARK: Archive / rename

    /// L-6: a running process keeps running.
    func toggleArchive(_ id: UUID? = nil) {
        guard let id = id ?? selectedId else { return }
        mutate(id) { $0.isArchived.toggle() }
        if session(id)?.isArchived == true { archivedOpen = true }
        persist()
    }

    /// `inHeader` edits the name in the top bar (double-click on the title) instead of the sidebar row.
    func beginRename(_ id: UUID? = nil, inHeader: Bool = false) {
        if showQuickSwitcher, let h = quickSwitcherHighlight {
            showQuickSwitcher = false
            select(h, focusTerminal: false)
            beginRename(h)
            return
        }
        guard let id = id ?? selectedId, let s = session(id) else { return }
        renamingInHeader = inHeader
        if inHeader {
            if selectedId != id { select(id, focusTerminal: false) }
            renamingId = id
            return
        }
        // A search that hides the row is cleared first, then its group / Archived is opened.
        if !query.isEmpty && !SidebarLayout.matches(s, query: query) { query = "" }
        reveal(id)
        if selectedId != id { select(id, focusTerminal: false) }
        renamingId = id
    }

    /// Expands what hides a session's row (its collapsed group, the closed Archived section),
    /// e.g. when the quick switcher or a notification selects it. Also while a search is shown,
    /// so the row is still visible once the search is cleared.
    private func reveal(_ id: UUID) {
        guard let s = session(id) else { return }
        if s.isArchived {
            if !archivedOpen { archivedOpen = true }
        } else if let g = group(s.groupId) {
            if g.isCollapsed { setCollapsed(g.id, false) }
        } else if !ungroupedOpen {
            ungroupedOpen = true
        }
    }

    /// Returns false when the name is rejected (empty).
    @discardableResult
    func commitRename(_ id: UUID, to name: String) -> Bool {
        guard let valid = SessionNaming.validatedRename(name) else { return false }
        mutate(id) { $0.name = valid }
        renamingId = nil
        persist()
        terminalFocusRequest += 1
        return true
    }

    func cancelRename() {
        renamingId = nil
        terminalFocusRequest += 1
    }

    // MARK: Welcome (BUB-41)

    /// First launch, or Help › Welcome to Bubblegum. Marked as seen right away, so Skip setup,
    /// Esc or quitting don't bring it back.
    func openWelcome() {
        showNewSession = false
        showQuickSwitcher = false
        welcomeStep = .welcome
        showWelcome = true
        settings.welcomeSeen = true
        providers.refresh()
        // Keys go to the welcome window, not a terminal.
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// Skip setup, Esc, or Start first session (`startSession`): close, then the hooks sheet
    /// if it was waiting, then the New session window.
    func closeWelcome(startSession: Bool) {
        guard showWelcome else { return }
        showWelcome = false
        if hookSheetAfterWelcome {
            hookSheetAfterWelcome = false
            showHookSheet = true
        }
        if startSession {
            showNewSessionSheet()
        } else {
            terminalFocusRequest += 1
        }
    }

    // MARK: Inactive sessions (BUB-38)

    /// Sessions with no input or output for longer than the Settings threshold, oldest first.
    /// Working, Needs you and other busy sessions are never in it.
    func inactiveSessions(now: Date = Date()) -> [Session] {
        AutoArchive.inactive(sessions, thresholdDays: settings.autoArchiveDays, now: now)
    }

    /// At launch and every hour: Automatic archives (at launch, then once a day); Ask me shows
    /// the modal when it is due and nothing else is open.
    func checkInactiveSessions(atLaunch: Bool, now: Date = Date()) {
        switch settings.autoArchiveMode {
        case .never:
            return
        case .automatic:
            guard settings.autoArchiveState.isAutoRunDue(now: now, atLaunch: atLaunch) else { return }
            settings.autoArchiveState.lastAutoRunAt = now
            let run = archive(inactiveSessions(now: now).map(\.id))
            guard run.count > 0 else { return }
            showArchiveToast("Auto-archived \(AutoArchive.sessions(run.count))",
                             "Inactive for more than \(settings.autoArchiveDays) days.", undo: run)
        case .ask:
            let blocked = hasModalUI || confirmRestartId != nil || confirmDeleteId != nil || errorMessage != nil
                || infoSessionId != nil || starPrompt.stage != .hidden
            let inactive = inactiveSessions(now: now)
            guard autoArchivePrompt == nil, !blocked,
                  settings.autoArchiveState.shouldAsk(inactiveCount: inactive.count, now: now) else { return }
            autoArchivePrompt = AutoArchivePrompt(ids: inactive.map(\.id), thresholdDays: settings.autoArchiveDays)
        }
    }

    /// The modal's sessions that are still inactive (one may have become busy while it was open).
    private func promptBatch() -> [UUID] {
        guard let prompt = autoArchivePrompt else { return [] }
        let still = Set(inactiveSessions().map(\.id))
        return prompt.ids.filter { still.contains($0) }
    }

    /// "Archive now": archive this batch; ask again after the "Inactive for more than" days if
    /// inactive sessions pile up again.
    func archiveInactiveNow() {
        let run = archive(promptBatch())
        let days = settings.autoArchiveDays
        settings.autoArchiveState.askLater(now: Date(), thresholdDays: days)
        closeAutoArchivePrompt()
        if run.count > 0 {
            showArchiveToast("Archived \(AutoArchive.sessions(run.count))", "We’ll check again in \(days) days.", undo: run)
        }
    }

    /// "Always archive automatically": archive this batch and switch to Automatic.
    func archiveInactiveAlways() {
        let run = archive(promptBatch())
        settings.autoArchiveMode = .automatic
        settings.autoArchiveState.lastAutoRunAt = Date()
        closeAutoArchivePrompt()
        if run.count > 0 {
            showArchiveToast("Archived \(AutoArchive.sessions(run.count))", "Auto-archive is now on.", undo: run)
        }
    }

    /// "Never ask": archive nothing and never show the modal again.
    func neverAskAboutInactive() {
        settings.autoArchiveMode = .never
        closeAutoArchivePrompt()
        showArchiveToast("We won’t ask again", "Auto-archive is in Settings › General.", undo: nil)
    }

    /// Esc or a click outside the modal: "not now", ask again after the "Inactive for more than" days.
    func dismissAutoArchivePrompt() {
        guard autoArchivePrompt != nil else { return }
        settings.autoArchiveState.askLater(now: Date(), thresholdDays: settings.autoArchiveDays)
        closeAutoArchivePrompt()
    }

    private func closeAutoArchivePrompt() {
        autoArchivePrompt = nil
        terminalFocusRequest += 1
    }

    /// Archives `ids` (each keeps its group). Archived stays as it is, open or closed: a run can
    /// move dozens of sessions there.
    private func archive(_ ids: [UUID]) -> ArchiveRun {
        let run = ArchiveRun.archive(ids, in: &sessions)
        guard run.count > 0 else { return run }
        if let r = renamingId, run.ids.contains(r) { renamingId = nil }
        persist()
        return run
    }

    /// Toast "Undo": every session of the run goes back where it was, groups included.
    func undoArchiveRun() {
        guard let run = archiveToast?.run else { return }
        run.undo(in: &sessions, existingGroups: Set(groups.map(\.id)))
        persist()
        dismissArchiveToast()
    }

    func dismissArchiveToast() {
        archiveToastTimer?.invalidate()
        archiveToast = nil
    }

    private func showArchiveToast(_ title: String, _ subtitle: String, undo run: ArchiveRun?) {
        let toast = ArchiveToast(title: title, subtitle: subtitle, run: run)
        archiveToast = toast
        archiveToastTimer?.invalidate()
        archiveToastTimer = Timer.scheduledTimer(withTimeInterval: AutoArchive.toastDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if self?.archiveToast?.id == toast.id { self?.archiveToast = nil } }
        }
    }

    // MARK: Session Info

    /// The session menu or Session › Session Info: opens Session Info for the session (the selected one by
    /// default), anchored to its row; asking again for the same session closes it.
    func toggleSessionInfo(_ id: UUID? = nil) {
        guard let id = id ?? selectedId, session(id) != nil else { return }
        if infoSessionId == id { closeSessionInfo(); return }
        showQuickSwitcher = false
        showNewSession = false
        if renamingId != nil { renamingId = nil }
        // Its row has to be on screen for the popover to point at it.
        if let s = session(id), !query.isEmpty && !SidebarLayout.matches(s, query: query) { query = "" }
        reveal(id)
        infoSessionId = id
    }

    func closeSessionInfo() {
        guard infoSessionId != nil else { return }
        infoSessionId = nil
        terminalFocusRequest += 1
    }

    func showError(_ title: String, _ message: String) {
        errorTitle = title
        errorMessage = message
    }

    // MARK: Groups

    func toggleCollapsed(_ id: UUID) {
        guard let g = group(id) else { return }
        setCollapsed(id, !g.isCollapsed)
    }

    private func setCollapsed(_ id: UUID, _ collapsed: Bool) {
        guard let i = groups.firstIndex(where: { $0.id == id }), groups[i].isCollapsed != collapsed else { return }
        groups[i].isCollapsed = collapsed
        persist()
    }

    /// Sidebar "New group…" (no Move option) or the session header's group chip (with Move).
    func showGroupSheet(movingSession sessionId: UUID? = nil) {
        showQuickSwitcher = false
        showNewSession = false
        groupSheet = GroupSheetRequest(mode: sessionId == nil ? .scratch : .fromSession, sessionId: sessionId, suggestedName: "")
    }

    func closeGroupSheet() {
        groupSheet = nil
        focusAfterGroupSheet()
    }

    /// The terminal, or the name of the session just created (BUB-8) when the sheet was offered for it.
    private func focusAfterGroupSheet() {
        defer { pendingRenameId = nil }
        if let id = pendingRenameId, session(id) != nil {
            beginRename(id)
        } else {
            terminalFocusRequest += 1
        }
    }

    /// Creates the group from the sheet and moves the session into it when asked.
    /// Returns false when the name is empty or taken.
    @discardableResult
    func createGroup(name: String, color: GroupColor, moving sessionId: UUID?) -> Bool {
        guard case .valid(let valid) = GroupNaming.validate(name, groups: groups) else { return false }
        let g = GroupOps.create(name: valid, color: color, groups: &groups)
        if let sessionId, session(sessionId) != nil {
            GroupOps.move(sessionId, to: g.id, sessions: &sessions)
        }
        groupSheet = nil
        persist()
        focusAfterGroupSheet()
        return true
    }

    func beginRenameGroup(_ id: UUID) {
        guard group(id) != nil else { return }
        renamingId = nil
        query = ""
        renamingGroupId = id
    }

    /// Returns false when the name is empty or used by another group (it is not saved).
    @discardableResult
    func commitRenameGroup(_ id: UUID, to name: String) -> Bool {
        guard case .valid(let valid) = GroupNaming.validate(name, groups: groups, excluding: id),
              let i = groups.firstIndex(where: { $0.id == id }) else { return false }
        groups[i].name = valid
        renamingGroupId = nil
        persist()
        terminalFocusRequest += 1
        return true
    }

    func cancelRenameGroup() {
        renamingGroupId = nil
        terminalFocusRequest += 1
    }

    func setGroupColor(_ id: UUID, _ color: GroupColor) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].color = color
        persist()
    }

    func requestDeleteGroup(_ id: UUID) {
        guard group(id) != nil else { return }
        confirmDeleteGroupId = id
    }

    /// Sessions the Delete group dialog talks about (archived ones included).
    func sessionCount(inGroup id: UUID) -> Int {
        sessions.filter { $0.groupId == id }.count
    }

    /// Deletes the group. Its sessions move to Ungrouped, or are deleted too (their claude
    /// processes are stopped; Claude's transcripts on disk are untouched).
    func deleteGroup(_ id: UUID, deleteSessions: Bool) {
        confirmDeleteGroupId = nil
        guard group(id) != nil else { return }
        if renamingGroupId == id { renamingGroupId = nil }
        if deleteSessions {
            delete(Set(GroupOps.allMembers(of: id, in: sessions).map(\.id)))
        } else {
            GroupOps.ungroupAll(id, sessions: &sessions)
        }
        groups.removeAll { $0.id == id }
        persist()
    }

    /// Drag and drop: into a group (nil = Ungrouped), before a row or at the end.
    /// An archived session dropped here is unarchived.
    func moveSession(_ id: UUID, toGroup groupId: UUID?, before: UUID? = nil) {
        guard session(id) != nil, groupId == nil || group(groupId) != nil else { return }
        GroupOps.move(id, to: groupId, before: before, sessions: &sessions)
        persist()
    }

    /// Drag and drop onto Archived.
    func archive(_ id: UUID) {
        guard session(id)?.isArchived == false else { return }
        toggleArchive(id)
    }

    /// Drag a group heading: before another group (nil = last, above Ungrouped).
    func moveGroup(_ id: UUID, before: UUID?) {
        GroupOps.moveGroup(id, before: before, groups: &groups)
        persist()
    }

    /// A drag starting on a session row or group heading. Ignored (no drop will accept it) while
    /// that item is being renamed or a search is shown.
    func beginSidebarDrag(_ drag: SidebarDragItem) {
        dropMark = nil
        switch drag {
        case .session(let id) where renamingId == id: sidebarDrag = nil
        case .group(let id) where renamingGroupId == id: sidebarDrag = nil
        default: sidebarDrag = query.isEmpty ? drag : nil
        }
    }

    /// A drag cancelled with Esc or dropped outside the sidebar never reaches performDrop, so
    /// its state is cleared on the next click.
    private func clearStaleSidebarDrag() {
        if sidebarDrag != nil { sidebarDrag = nil }
        if dropMark != nil { dropMark = nil }
    }

    func perform(_ action: SidebarDropAction) {
        switch action {
        case .moveSession(let id, let groupId, let before): moveSession(id, toGroup: groupId, before: before)
        case .archive(let id): archive(id)
        case .moveGroup(let id, let before): moveGroup(id, before: before)
        }
    }

    // MARK: Missing folder (BUB-21)

    /// The folder isn't there: a running session keeps running (the header warns); otherwise
    /// the session shows Folder not found instead of a terminal.
    private func folderMissing(_ id: UUID) {
        guard let s = session(id) else { return }
        if terminals.isRunning(id) {
            if !s.folderGone { mutate(id) { $0.folderGone = true } }
            return
        }
        terminals.remove(id)
        foregroundSeen[id] = nil
        mutate(id) {
            $0.status = .folderMissing
            $0.folderGone = false
            $0.activeAgent = nil
            $0.foregroundCommand = nil
        }
    }

    /// "Try again": the folder may be back (a drive was reconnected).
    func retryFolder(_ id: UUID) {
        launch(id, resume: true)
        persist()
    }

    /// "Locate folder…": the session (and, if the user agrees, the other sessions from the same
    /// folder) now uses the folder picked. A stopped session starts there, continuing its
    /// conversation when the CLI can; a running one keeps running.
    func locateFolder(_ id: UUID) {
        guard let s = session(id) else { return }
        let old = s.directory
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Use Folder"
        panel.message = "Where is “\(SessionNaming.defaultName(for: old))” now? “\(s.name)” will use the folder you choose."
        if let start = SessionFolder.nearestExistingAncestor(of: old) { panel.directoryURL = URL(fileURLWithPath: start) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let new = url.path
        guard !SessionFolder.same(new, old) else {
            retryFolder(id)
            return
        }

        var ids = [id]
        let siblings = sessions.filter { $0.id != id && SessionFolder.same($0.directory, old) }
        if !siblings.isEmpty {
            let alert = NSAlert()
            let count = siblings.count == 1 ? "1 other session" : "\(siblings.count) other sessions"
            alert.messageText = "Use this folder for \(count) too?"
            alert.informativeText = "\(count.prefix(1).uppercased() + count.dropFirst()) also used \(Session.abbreviate(old))."
            alert.addButton(withTitle: "Update All")
            alert.addButton(withTitle: "Only “\(s.name)”")
            if alert.runModal() == .alertFirstButtonReturn { ids += siblings.map(\.id) }
        }

        for sid in ids { relocate(sid, to: new) }
        if id == selectedId { git.track(new) }
        if recents.prune() { saveRecents() }
        if !terminals.isRunning(id) { launch(id, resume: true) }
        persist()
    }

    private func relocate(_ id: UUID, to directory: String) {
        guard var s = session(id) else { return }
        // A Codex conversation whose id never arrived is found by its folder: look in the old one.
        if !s.isTerminal, s.provider == .codex, s.providerSessionId == nil, let launched = s.launchedAt {
            let claimed = Set(sessions.filter { $0.id != id }.compactMap(\.providerSessionId))
            s.providerSessionId = CodexSessions.find(directory: s.directory, launchedAt: launched, excluding: claimed, paths: paths)
        }
        if !s.relocate(to: directory) {
            s.notice = "\(s.provider.descriptor.fullName) can’t continue a conversation from another folder, "
                + "so a new one starts in \(Session.abbreviate(directory)). The old one is still saved."
        }
        mutate(id) { $0 = s }
    }

    func dismissNotice(_ id: UUID) {
        mutate(id) { $0.notice = nil }
    }

    /// Every few seconds, off the main thread (a stalled network drive must not freeze the app):
    /// a stopped session whose folder is gone shows Folder not found; a running one gets the
    /// header warning, cleared when the folder is back.
    private func checkFolders() {
        guard !folderCheckInFlight else { return }
        let dirs = Set(sessions.map(\.directory))
        guard !dirs.isEmpty else { return }
        folderCheckInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let missing = Set(dirs.filter { SessionFolder.state(of: $0) != .present })
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.applyFolderCheck(missing: missing) }
            }
        }
    }

    private func applyFolderCheck(missing: Set<String>) {
        folderCheckInFlight = false
        for s in sessions {
            let gone = missing.contains(s.directory)
            if s.status.isRunning {
                if s.folderGone != gone { mutate(s.id) { $0.folderGone = gone } }
            } else if gone && (s.status == .paused || s.status == .ended) {
                mutate(s.id) { $0.status = .folderMissing }
            }
        }
    }

    // MARK: Export

    /// Saves the session's whole conversation as Markdown (from Claude Code's transcript).
    func exportSession(_ id: UUID? = nil) {
        guard let s = session(id ?? selectedId) else { return }
        guard let agent = s.conversationProvider else {
            showError("Nothing to export yet", "No agent has run in “\(s.name)” yet. Start claude in it first.")
            return
        }
        guard agent == .claude else {
            showError("Export isn’t available for \(agent.descriptor.displayName) sessions",
                      "Bubblegum can export Claude Code conversations only for now.")
            return
        }
        guard let claudeId = s.providerSessionId, let transcript = ClaudeTranscripts.url(sessionId: claudeId) else {
            showError("Nothing to export yet", "“\(s.name)” has no saved conversation. Claude Code saves it after the first message.")
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export Session"
        panel.message = "Save the whole conversation of “\(s.name)” as Markdown"
        panel.nameFieldStringValue = TranscriptExporter.suggestedFileName(for: s.name)
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let metadata = TranscriptExporter.Metadata(title: s.name, directory: s.directory, model: s.modelInfo, claudeSessionId: claudeId)
        Task.detached(priority: .userInitiated) {
            do {
                let data = try Data(contentsOf: transcript)
                let markdown = TranscriptExporter.markdown(transcript: data, metadata: metadata)
                try Data(markdown.utf8).write(to: destination, options: .atomic)
            } catch {
                await MainActor.run { [weak self] in
                    self?.showError("Couldn’t export “\(metadata.title)”", error.localizedDescription)
                }
            }
        }
    }

    // MARK: Navigation

    func focusSearch() {
        showQuickSwitcher = false
        showNewSession = false
        searchFocusRequest += 1
    }

    func focusTerminal() { terminalFocusRequest += 1 }

    /// A sheet, switcher or name field has the keyboard (BUB-34: ⌥Space is left to it).
    var hasModalUI: Bool {
        showNewSession || showQuickSwitcher || groupSheet != nil || confirmDeleteGroupId != nil
            || renamingId != nil || renamingGroupId != nil || showHookSheet || autoArchivePrompt != nil || showWelcome
            || updateDialogVisible
    }

    /// Opens Settings on `tab` (BUB-34: "Other languages…" opens the Dictation tab).
    func openSettings(tab: SettingsTab) {
        settings.settingsTab = tab
        settingsOpenRequest += 1
    }

    func toggleQuickSwitcher() {
        showNewSession = false
        showQuickSwitcher.toggle()
        if !showQuickSwitcher { terminalFocusRequest += 1 }
    }

    func closeQuickSwitcher() {
        showQuickSwitcher = false
        terminalFocusRequest += 1
    }

    /// F-3: ⌘1…⌘9. Archived sessions are skipped (BUB-24), matching the shortcut hints.
    func selectVisible(index: Int) {
        shortcutHintsVisible = false
        if showNewSession { openRecent(at: index); return }
        let ids = shortcutIds
        guard ids.indices.contains(index) else { return }
        select(ids[index])
    }

    func selectNext(_ delta: Int) {
        let ids = visibleIds
        guard !ids.isEmpty else { return }
        let cur = selectedId.flatMap { ids.firstIndex(of: $0) } ?? (delta > 0 ? -1 : 0)
        let next = (cur + delta + ids.count) % ids.count
        select(ids[next])
    }

    // MARK: App activation / unread

    func appDidBecomeActive() {
        starPrompt.appWasActive()
        if let id = selectedId { markRead(id) }
        git.refresh()
    }

    private func markRead(_ id: UUID) {
        guard session(id)?.unread == true else { return }
        mutate(id) { $0.unread = false }
        notifier.clear(sessionId: id)
        persist()
    }

    private func updateBadge() {
        notifier.setBadge(sessions.filter(\.unread).count)
    }

    // MARK: Hooks

    func refreshHookState() {
        providersMissingHooks = hookProviders.filter { !HookInstaller(paths: paths, provider: $0).isInstalled() }
        hooksInstalled = providersMissingHooks.isEmpty
    }

    /// Installs hooks for every installed provider that lacks them (Claude, Codex, Gemini).
    func installHooks() {
        var failures: [String] = []
        for provider in providersMissingHooks {
            do {
                try HookInstaller(paths: paths, provider: provider).install()
            } catch {
                failures.append("\(provider.descriptor.fullName): " + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
            }
        }
        if failures.isEmpty {
            showHookSheet = false
        } else {
            showError("Couldn’t install hooks", failures.joined(separator: "\n\n"))
        }
        refreshHookState()
    }

    private func handle(_ events: [HookEvent]) {
        var changed = false
        for event in events {
            guard let i = sessions.firstIndex(where: { $0.id == event.appSessionId }) else { continue }
            var s = sessions[i]
            var event = event
            if s.isTerminal {
                // BUB-19: only while an agent runs in the shell. A late event after it exited (the
                // shell is back at its prompt) or after the shell ended must not bring it back.
                guard case .command(let pid)? = terminals.foreground(s.id) else { continue }
                if event.agent == nil { event.agent = foregroundCommand(s.id, pid: pid)?.agent }
                // Codex typed in a shell runs its hooks in its shared background server, with the
                // environment of whichever Codex started it: an event may be another session's.
                if event.agent == .codex, let cwd = event.cwd,
                   (cwd as NSString).standardizingPath != (s.directory as NSString).standardizingPath { continue }
            }
            let before = s.status
            let alert = SessionReducer.apply(event, to: &s, isFocused: isFocused(s.id))
            sessions[i] = s
            changed = true
            if let alert { notifier.post(alert) }
            if StarPrompt.isFinishedTurn(from: before, to: s.status) { turnFinished() }
            if s.id == selectedId { git.refresh() } // Claude may have committed or switched branches
        }
        if changed { persist() }
    }

    /// An agent reported its turn state through the terminal (Codex, OSC 7501).
    private func agentStatusReported(_ id: UUID, _ status: AgentTerminalStatus) {
        guard var s = session(id), s.status.isRunning else { return }
        if s.isTerminal {
            // Only while the agent runs in the shell (a late report after it exited is dropped).
            guard case .command? = terminals.foreground(id) else { return }
            if s.activeAgent == nil, let agent = status.agent { s.agentStarted(agent) }
            guard s.activeAgent != nil else { return }
        }
        let alert = SessionReducer.apply(status, to: &s, isFocused: isFocused(id))
        if status.state == .done, !s.isTerminal, s.provider == .codex, s.providerSessionId == nil, let launched = s.launchedAt {
            // No hook brought the conversation id (hooks not trusted yet): its file exists by now.
            let claimed = Set(sessions.filter { $0.id != id }.compactMap(\.providerSessionId))
            s.providerSessionId = CodexSessions.find(directory: s.directory, launchedAt: launched, excluding: claimed, paths: paths)
        }
        guard let before = session(id), s != before else { return }
        mutate(id) { $0 = s }
        if let alert { notifier.post(alert) }
        if alert != nil || status.state == .done { persist() }
        if StarPrompt.isFinishedTurn(from: before.status, to: s.status) { turnFinished() }
    }

    /// BUB-26: a turn finished; the star prompt may appear, but not over a sheet, dialog or popover.
    private func turnFinished() {
        let blocked = showNewSession || showQuickSwitcher || showHookSheet || groupSheet != nil
            || confirmDeleteGroupId != nil || confirmRestartId != nil || confirmDeleteId != nil
            || errorMessage != nil || infoSessionId != nil || autoArchivePrompt != nil || showWelcome
        starPrompt.turnFinished(blocked: blocked)
    }

    private func processExited(_ id: UUID, exitCode: Int32?) {
        foregroundSeen[id] = nil
        let folderGone = session(id).map { SessionFolder.state(of: $0.directory) != .present } ?? false
        mutate(id) {
            // BUB-21: it ended because (or after) its folder went away: say that, not "Ended".
            $0.status = folderGone ? .folderMissing : .ended
            $0.folderGone = false
            $0.exitCode = exitCode
            $0.activeAgent = nil
            $0.foregroundCommand = nil
            $0.commandNotFound = !$0.isTerminal && exitCode == LaunchCommand.commandNotFoundExitCode
            $0.lastActivity = Date()
        }
        persist()
    }

    // MARK: Terminal sessions (BUB-19)

    private func titleChanged(_ id: UUID, title: String) {
        guard title == LaunchCommand.agentExitedTitle else {
            mutate(id) { $0.terminalTitle = title }
            return
        }
        // The agent session's CLI exited (`/exit`): its shell takes over as a plain terminal.
        guard session(id)?.isTerminal == false else { return }
        foregroundSeen[id] = nil
        mutate(id) { $0.agentSessionBecameTerminal(); $0.lastActivity = Date() }
        persist()
    }

    /// What the shell in each running terminal session is doing: at its prompt (Shell), running a
    /// command (Running), or running an agent. An agent's own status comes from its hooks; this
    /// only notices it start (when no hook has yet) and exit (when it has no exit hook).
    private func pollForeground() {
        var agentsChanged = false
        for s in sessions where s.isTerminal && s.status.isRunning {
            guard let state = terminals.foreground(s.id) else { continue }
            switch state {
            case .shell:
                foregroundSeen[s.id] = nil
                if s.activeAgent != nil {
                    mutate(s.id) { $0.agentExited(); $0.lastActivity = Date() }
                } else if s.status != .shell {
                    mutate(s.id) { $0.status = .shell; $0.foregroundCommand = nil; $0.lastActivity = Date() }
                }
            case .command(let pid):
                guard s.activeAgent == nil, let command = foregroundCommand(s.id, pid: pid) else { continue }
                if let agent = command.agent {
                    mutate(s.id) { $0.agentStarted(agent); $0.lastActivity = Date() }
                    agentsChanged = true
                } else if s.status != .running || s.foregroundCommand != command.text {
                    mutate(s.id) {
                        $0.status = .running
                        $0.foregroundCommand = command.text
                        $0.exitedAgent = nil
                        $0.lastActivity = Date()
                    }
                }
            }
        }
        if agentsChanged { persist() } // lastAgent
    }

    /// The command a terminal session's foreground process group runs, read once per group.
    private func foregroundCommand(_ id: UUID, pid: pid_t) -> ForegroundProcess.Command? {
        if let seen = foregroundSeen[id], seen.pid == pid { return seen.command }
        let command = ForegroundProcess.command(pid: pid)
        foregroundSeen[id] = (pid, command)
        return command
    }

    // MARK: Persistence

    private func mutate(_ id: UUID, _ f: (inout Session) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        f(&sessions[i])
    }

    private func saveRecents() {
        do { try recents.save(to: paths.recentsFile) } catch {
            NSLog("Bubblegum: could not save recent projects: \(error)")
        }
    }

    private func persist() {
        let state = PersistedState(sessions: sessions, groups: groups, selectedId: selectedId, archivedOpen: archivedOpen,
                                   ungroupedOpen: ungroupedOpen)
        do { try state.save(to: paths.sessionsFile) } catch {
            NSLog("Bubblegum: could not save sessions: \(error)")
        }
    }

    #if DEBUG
    /// Snapshot aid: the inactive-sessions modal for every session that may be archived.
    func debugShowAutoArchivePrompt() {
        let ids = sessions.filter { !$0.isArchived && !AutoArchive.isProtected($0.status) }
            .sorted { $0.lastActivity < $1.lastActivity }.map(\.id)
        autoArchivePrompt = AutoArchivePrompt(ids: ids, thresholdDays: settings.autoArchiveDays)
    }

    /// Snapshot aid: end the selected session's process to show the Ended bar.
    func debugEnd() {
        if let id = selectedId { terminals.remove(id); processExited(id, exitCode: 0) }
    }
    #endif

    func shutdown() {
        foregroundTimer?.invalidate()
        folderTimer?.invalidate()
        autoArchiveTimer?.invalidate()
        persist()
        watcher?.stop()
        terminals.terminateAll()
    }
}

/// What the Create group sheet was opened for.
struct GroupSheetRequest: Identifiable, Equatable {
    enum Mode: Equatable {
        /// Sidebar "New group…": no Move option.
        case scratch
        /// The session header's group chip: "Move <session> into this group", on by default.
        case fromSession
        /// Opened after the first session in a folder was created; Cancel keeps it in Ungrouped.
        case newFolder
    }

    let id = UUID()
    var mode: Mode
    var sessionId: UUID?
    var suggestedName: String
}

/// BUB-38: the inactive-sessions modal: the sessions it offers to archive, oldest first.
struct AutoArchivePrompt: Identifiable, Equatable {
    let id = UUID()
    var ids: [UUID]
    var thresholdDays: Int
}

/// BUB-38: a toast after an archive run. `run` is set when it offers Undo.
struct ArchiveToast: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var subtitle: String
    var run: ArchiveRun?
}

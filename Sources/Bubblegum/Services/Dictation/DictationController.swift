import AppKit
import AVFoundation
import Combine
import Speech
import BubblegumCore

/// Where the terminal cursor is, in cells and points (top-left origin), for the dictation
/// overlay. Re-read on every frame while listening, so it follows TUI redraws.
struct TerminalCursor: Equatable {
    var row: Int
    var col: Int
    var rows: Int
    var cols: Int
    var cell: CGSize
    /// The cursor is on the agent's prompt line, after its marker.
    var inPrompt: Bool
    /// First input column of the prompt line (after the marker and its space).
    var inputCol: Int
    /// The agent's status line under its input box, when its right end is free for the mic.
    var micRow: Int?

    var caret: CGPoint { CGPoint(x: CGFloat(col) * cell.width, y: CGFloat(row) * cell.height) }
}

/// BUB-34: the dictation state machine. Started by ⌥Space or the mic pill; text goes into the
/// selected session's PTY as a bracketed paste and is not sent unless Settings says so.
@MainActor
final class DictationController: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// The language isn't installed: offer to download it.
        case offer(String)
        case downloading(String, Double)
        case starting
        case listening
        case finishing
        /// Microphone or speech recognition access was refused.
        case denied(Permission)
        case failed(String)
    }

    enum Permission: Equatable {
        case microphone, speech

        var settingsURL: URL {
            let anchor = self == .microphone ? "Privacy_Microphone" : "Privacy_SpeechRecognition"
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
        }
    }

    struct Inserted: Equatable {
        let id = UUID()
        let words: Int
        let sent: Bool
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var transcript = DictationTranscript()
    /// Microphone level, 0…1, for the waveform.
    @Published private(set) var level: Float = 0
    @Published private(set) var cursor: TerminalCursor?
    @Published private(set) var inserted: Inserted?
    /// The language being dictated (or offered).
    @Published private(set) var languageId: String

    let languages = DictationLanguages()
    let engineKind = SpeechEngineKind.current

    private let store: SessionStore
    private let settings: AppSettings
    private var engine: SpeechEngine?
    /// The session dictation writes into: the one selected when it started.
    private var targetId: UUID?
    /// When the key press that started this run happened (hold mode).
    private var pressedAt: Date? {
        didSet { if holding != (pressedAt != nil) { holding = pressedAt != nil } }
    }
    /// ⌥Space is held down (hold mode): the hint says "release ⌥Space to insert".
    @Published private(set) var holding = false
    /// Bumped on every start or cancel, so a slow start that was cancelled meanwhile stops.
    private var runToken = 0
    private var cursorTimer: Timer?
    private var codeWordsCache: [String: (words: [String], at: Date)] = [:]
    private var observers: Set<AnyCancellable> = []

    init(store: SessionStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        languageId = settings.dictationLanguage
        store.$selectedId.removeDuplicates().dropFirst().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.selectionChanged() }
        }.store(in: &observers)
        settings.$dictationEnabled.dropFirst().sink { [weak self] on in
            MainActor.assumeIsolated {
                if !on { self?.cancel() }
                self?.scheduleCursorTimer(enabled: on)
            }
        }.store(in: &observers)
        settings.$dictationLanguage.dropFirst().sink { [weak self] id in
            MainActor.assumeIsolated { self?.languageId = id }
        }.store(in: &observers)
    }

    func start() {
        scheduleCursorTimer(enabled: settings.dictationEnabled)
        Task { await languages.refresh() }
    }

    var isActive: Bool { phase != .idle }
    var isListening: Bool { phase == .listening || phase == .starting }
    var language: DictationLanguage? { languages.language(languageId) }

    // MARK: Shortcut and buttons

    /// ⌥Space went down.
    func shortcutPressed() {
        switch DictationShortcut.onPress(mode: settings.dictationShortcutMode, active: isListening) {
        case .start:
            pressedAt = Date()
            begin()
        case .insert:
            insert()
        case .none:
            break
        }
    }

    /// ⌥Space (or ⌥) went up.
    func shortcutReleased() {
        let heldFor = pressedAt.map { Date().timeIntervalSince($0) }
        pressedAt = nil
        let action = DictationShortcut.onRelease(mode: settings.dictationShortcutMode, active: isListening, heldFor: heldFor)
        if action == .insert {
            if phase == .starting { cancel() } else { insert() }
        }
    }

    /// The mic pill: starts listening (until Insert or ⌥Space), or inserts.
    func micPillClicked() {
        pressedAt = nil
        if isListening { insert() } else { begin() }
    }

    /// Starts dictation in the selected session, asking for access and offering the
    /// language download first when needed.
    func begin() {
        guard settings.dictationEnabled, let session = store.selected, store.terminals.isRunning(session.id) else { return }
        if isListening { return }
        engine?.cancel()
        engine = nil
        runToken += 1
        let token = runToken
        targetId = session.id
        transcript = DictationTranscript()
        inserted = nil
        Task { await prepareAndListen(token: token, directory: session.directory) }
    }

    private func prepareAndListen(token: Int, directory: String) async {
        phase = .starting
        guard await ensurePermissions(token: token) else { return }
        guard token == runToken else { return }
        if languages.all.isEmpty { await languages.refresh() }
        guard let lang = languages.resolve(settings.dictationLanguage) else {
            phase = .failed("No dictation languages are available on this Mac.")
            return
        }
        languageId = lang.id
        guard lang.isInstalled else {
            if languages.canDownload {
                phase = .offer(lang.id)
            } else {
                phase = .failed("Turn on \(lang.name) in System Settings › Keyboard › Dictation, then press ⌥Space again.")
            }
            return
        }
        await listen(lang, token: token, directory: directory)
    }

    private func listen(_ lang: DictationLanguage, token: Int, directory: String) async {
        phase = .starting
        let words = settings.dictationCodeWords ? await codeWords(for: directory) : []
        guard token == runToken else { return }
        let engine = engineKind.make()
        self.engine = engine
        do {
            try await engine.start(locale: lang.locale, contextualStrings: words, onResult: { [weak self] text, isFinal in
                guard let self, token == self.runToken else { return }
                self.transcript.apply(text, isFinal: isFinal)
            }, onLevel: { [weak self] level in
                guard let self, token == self.runToken else { return }
                self.level = level
            }, onError: { [weak self] error in
                guard let self, token == self.runToken, self.phase == .listening else { return }
                self.fail(error)
            })
            guard token == runToken else { engine.cancel(); return }
            phase = .listening
            scheduleCursorTimer(enabled: true)
        } catch {
            guard token == runToken else { return }
            fail(error)
        }
    }

    /// Stops listening and writes what was heard into the target session's prompt.
    func insert() {
        guard phase == .listening || phase == .starting, let engine else {
            if phase != .idle { cancel() }
            return
        }
        // The token stays the same: final results that arrive while finishing still count.
        let token = runToken
        phase = .finishing
        Task {
            await engine.finish()
            guard token == runToken, phase == .finishing else { return }
            commit()
        }
    }

    private func commit() {
        let text = transcript.full
        let target = targetId
        engine = nil
        phase = .idle
        level = 0
        transcript = DictationTranscript()
        guard !text.isEmpty, let target, let view = store.terminals.view(for: target), store.terminals.isRunning(target) else {
            store.focusTerminal()
            return
        }
        let send = settings.dictationAfter == .send
        view.send(txt: DictationInsert.sequence(for: text, send: send))
        let note = Inserted(words: text.split(whereSeparator: \.isWhitespace).count, sent: send)
        inserted = note
        store.focusTerminal()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.inserted == note { self?.inserted = nil }
        }
    }

    /// Esc, Not now, Cancel: stops without inserting anything.
    func cancel() {
        runToken += 1
        if case .downloading(let id, _) = phase { languages.cancelDownload(id) }
        engine?.cancel()
        engine = nil
        pressedAt = nil
        let wasActive = phase != .idle
        phase = .idle
        level = 0
        transcript = DictationTranscript()
        if wasActive { store.focusTerminal() }
    }

    /// "Download English": downloads the model, then starts listening on its own.
    func downloadOffered() {
        guard case .offer(let id) = phase, let session = store.session(targetId) else { return }
        runToken += 1
        let token = runToken
        phase = .downloading(id, 0)
        Task { [weak self] in
            guard let self else { return }
            let ok = await languages.download(id) { [weak self] p in
                guard let self, token == self.runToken else { return }
                self.phase = .downloading(id, p)
            }
            guard token == runToken else { return }
            guard ok, let lang = languages.language(id) else {
                phase = .failed("The \(languages.language(id)?.name ?? "speech") model couldn't be downloaded. Check your connection and try again.")
                return
            }
            await listen(lang, token: token, directory: session.directory)
        }
    }

    /// The language chip: dictate in another installed language from here on, keeping what
    /// was heard so far.
    func switchLanguage(_ id: String) {
        settings.dictationLanguage = id
        languageId = id
        guard isListening, let lang = languages.language(id), lang.isInstalled,
              let session = store.session(targetId) else { return }
        transcript.apply(transcript.volatile, isFinal: true)
        engine?.cancel()
        engine = nil
        runToken += 1
        let token = runToken
        Task { await listen(lang, token: token, directory: session.directory) }
    }

    /// "Other languages…": the Dictation tab in Settings.
    func showLanguages() {
        cancel()
        store.openSettings(tab: .dictation)
    }

    func openPrivacySettings() {
        if case .denied(let p) = phase { NSWorkspace.shared.open(p.settingsURL) }
        cancel()
    }

    private func fail(_ error: Error) {
        engine?.cancel()
        engine = nil
        level = 0
        phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }

    private func selectionChanged() {
        if isActive, targetId != store.selectedId { cancel() }
        updateCursor()
    }

    #if DEBUG
    /// Snapshot aid: shows a state without the microphone.
    func debugShow(_ phase: Phase, final: String = "", volatile: String = "") {
        targetId = store.selectedId
        transcript = DictationTranscript(final: final, volatile: volatile)
        level = 0.6
        self.phase = phase
        if phase == .idle, !final.isEmpty {
            inserted = Inserted(words: final.split(separator: " ").count, sent: false)
        }
    }
    #endif

    // MARK: Permissions

    static var microphoneStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
    static var speechStatus: SFSpeechRecognizerAuthorizationStatus { SFSpeechRecognizer.authorizationStatus() }

    /// Asked on the first press, not at launch.
    private func ensurePermissions(token: Int) async -> Bool {
        switch Self.microphoneStatus {
        case .authorized: break
        case .notDetermined:
            pressedAt = nil // the system prompt takes the key-up
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                if token == runToken { phase = .denied(.microphone) }
                return false
            }
        default:
            phase = .denied(.microphone)
            return false
        }
        switch Self.speechStatus {
        case .authorized: return true
        case .notDetermined:
            pressedAt = nil
            let status = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
            }
            guard status == .authorized else {
                if token == runToken { phase = .denied(.speech) }
                return false
            }
            return true
        default:
            phase = .denied(.speech)
            return false
        }
    }

    // MARK: Code words

    private func codeWords(for directory: String) async -> [String] {
        if let cached = codeWordsCache[directory], Date().timeIntervalSince(cached.at) < 300 { return cached.words }
        let words = await Task.detached(priority: .userInitiated) { CodeWords.collect(in: directory) }.value
        codeWordsCache[directory] = (words, Date())
        return words
    }

    // MARK: Cursor tracking

    /// Every frame while dictating; a few times a second otherwise, for the mic pill.
    private func scheduleCursorTimer(enabled: Bool) {
        cursorTimer?.invalidate()
        cursorTimer = nil
        guard enabled else { cursor = nil; return }
        let interval: TimeInterval = isActive ? 1.0 / 30 : 0.2
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        cursorTimer = timer
        tick()
    }

    private var lastTickWasActive = false

    private func tick() {
        if isActive != lastTickWasActive {
            lastTickWasActive = isActive
            scheduleCursorTimer(enabled: settings.dictationEnabled)
            return
        }
        updateCursor()
    }

    private func updateCursor() {
        let next = store.selected.flatMap { s in store.terminals.view(for: s.id).flatMap(Self.cursor(in:)) }
        if next != cursor { cursor = next }
    }

    static func cursor(in view: TFTerminalView) -> TerminalCursor? {
        guard let snap = view.terminalContentSnapshot(region: .viewport), let top = snap.rows.first?.absoluteRow else { return nil }
        let row = snap.cursorRow - top
        guard row >= 0, row < snap.rows.count else { return nil }
        let cols = snap.dimensions.cols
        let rows = snap.dimensions.rows
        guard cols > 0, rows > 0 else { return nil }
        var cell = view.caretFrame.size
        if cell.width <= 0 || cell.height <= 0 {
            cell = CGSize(width: view.bounds.width / CGFloat(cols), height: view.bounds.height / CGFloat(rows))
        }
        // A wide glyph under the cursor makes the caret two cells wide.
        let font = view.font
        let advance = ("W" as NSString).size(withAttributes: [.font: font]).width
        if advance > 0, cell.width > advance * 1.5 { cell.width /= 2 }
        let line = snap.rows[row].text
        let marker = PromptLine.markerColumn(in: line)
        let inPrompt = PromptLine.isPrompt(line, cursorColumn: snap.cursorColumn)
        let micCells = Int((MicButtonMetrics.size / max(cell.width, 1)).rounded(.up)) + 2
        let micRow = inPrompt ? PromptLine.statusRow(below: row, rows: snap.rows.map(\.text), cols: cols, freeCells: micCells) : nil
        return TerminalCursor(row: row, col: snap.cursorColumn, rows: rows, cols: cols, cell: cell,
                              inPrompt: inPrompt, inputCol: min((marker ?? 0) + 2, cols - 1), micRow: micRow)
    }
}

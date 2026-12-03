import AppKit
import Combine
import Foundation
import BubblegumCore

/// BUB-26: the "Enjoying Bubblegum?" card in the main window's bottom-right corner, and the
/// "Thanks for the support" card after Star on GitHub. When to ask lives in `StarPromptState`.
@MainActor
final class StarPromptController: ObservableObject {
    enum Stage: Equatable { case hidden, prompt, thanks }

    @Published private(set) var stage: Stage = .hidden

    private var state: StarPromptState {
        didSet { save() }
    }
    private let defaults: UserDefaults
    private var thanksTimer: Timer?
    /// Open menus (menu bar, context menus, pop-up buttons): the card doesn't appear over them.
    private var openMenus = 0
    private var menuObservers: [NSObjectProtocol] = []
    private static let key = "starPrompt"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(StarPromptState.self, from: data) {
            state = saved
        } else {
            state = StarPromptState()
        }
        let center = NotificationCenter.default
        menuObservers = [
            center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.openMenus += 1 }
            },
            center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.openMenus = max(0, self.openMenus - 1) } }
            },
        ]
    }

    /// The app was opened or brought to the front.
    func appWasActive(now: Date = Date()) {
        state.recordActive(day: StarPrompt.dayKey(now))
    }

    /// A session reached Your turn after working. `blocked`: a sheet, dialog or popover is open.
    func turnFinished(blocked: Bool, now: Date = Date()) {
        state.recordFinishedTurn()
        guard stage == .hidden, !blocked, openMenus == 0, state.isDue(now: now) else { return }
        stage = .prompt
    }

    /// "Star on GitHub" on the card: open the repo, thank them for 4 s, never ask again.
    func star() {
        openGitHub()
        stage = .thanks
        thanksTimer?.invalidate()
        thanksTimer = Timer.scheduledTimer(withTimeInterval: StarPrompt.thanksDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if self?.stage == .thanks { self?.stage = .hidden } }
        }
    }

    /// Help › Star Bubblegum on GitHub… and the Settings footer link.
    func openGitHub() {
        NSWorkspace.shared.open(StarPrompt.repositoryURL)
        state.didOpenGitHub()
        if stage == .prompt { stage = .hidden }
    }

    /// "Maybe later" or ×.
    func later(now: Date = Date()) {
        state.later(now: now)
        stage = .hidden
    }

    /// "Don't ask again".
    func dontAskAgain() {
        state.dontAskAgain()
        stage = .hidden
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Self.key) }
    }

    #if DEBUG
    /// Debug snapshots: show a stage without the usual conditions.
    func debugShow(_ stage: Stage) { self.stage = stage }
    #endif
}

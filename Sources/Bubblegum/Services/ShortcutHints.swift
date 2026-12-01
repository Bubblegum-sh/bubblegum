import AppKit
import SwiftUI

/// BUB-24: holding ⌘ alone for a moment shows ⌘1…⌘9 badges on the sidebar rows.
/// Any other key, a click, or another modifier cancels them, so ⌘C, ⌘V and friends never
/// flash the overlay. They hide when ⌘ is released, the window loses focus, or after a switch
/// (`SessionStore.selectVisible`).
@MainActor
final class ShortcutHintsController {
    static let delay: TimeInterval = 0.4

    private let store: SessionStore
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var pending: DispatchWorkItem?
    /// Set once another key or click happens during this ⌘ press; cleared when ⌘ is released.
    private var spoiled = false

    init(store: SessionStore) {
        self.store = store
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            self?.handle(event)
            return event
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            },
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            },
        ]
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            let mods = event.modifierFlags.intersection([.command, .shift, .option, .control, .function])
            if mods == .command {
                if !spoiled && pending == nil && !store.shortcutHintsVisible { schedule() }
            } else {
                // ⌘ released, or another modifier joined it (⌘⇧…): no hints until ⌘ is pressed again.
                cancel()
                spoiled = mods.contains(.command)
            }
        default:
            // A key or click while ⌘ is down is a shortcut or ⌘-click, not a hint request.
            if event.modifierFlags.contains(.command) { spoiled = true }
            cancel()
        }
    }

    private func schedule() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending = nil
            guard !self.spoiled, self.canShow else { return }
            self.set(true)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: work)
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
        if store.shortcutHintsVisible { set(false) }
    }

    /// Only over the main window with nothing in front of the sidebar (sheets, quick switcher).
    private var canShow: Bool {
        guard NSApp.isActive, let window = NSApp.keyWindow,
              window.toolbar?.identifier == WindowChrome.toolbarIdentifier,
              window.attachedSheet == nil
        else { return false }
        return !store.showNewSession && !store.showQuickSwitcher
            && store.groupSheet == nil && !store.showHookSheet
    }

    private func set(_ visible: Bool) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
            store.shortcutHintsVisible = visible
        }
    }
}

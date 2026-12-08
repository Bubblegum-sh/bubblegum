import AppKit
import SwiftUI

@main
struct BubblegumApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Bubblegum", id: "main") {
            ContentView()
                .environmentObject(appDelegate.store)
                .environmentObject(appDelegate.settings)
                .environmentObject(appDelegate.providers)
                .environmentObject(appDelegate.starPrompt)
                .environmentObject(appDelegate.dictation)
                .environmentObject(appDelegate.dictation.languages)
                .environmentObject(appDelegate.updates)
                .frame(minWidth: 900, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            AppCommands(store: appDelegate.store, settings: appDelegate.settings, starPrompt: appDelegate.starPrompt,
                        updates: appDelegate.updates)
        }

        Settings {
            SettingsView()
                .environmentObject(appDelegate.settings)
                .environmentObject(appDelegate.providers)
                .environmentObject(appDelegate.store)
                .environmentObject(appDelegate.starPrompt)
                .environmentObject(appDelegate.dictation)
                .environmentObject(appDelegate.dictation.languages)
                .environmentObject(appDelegate.updates)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings()
    let providers = ProviderDetector()
    let starPrompt = StarPromptController()
    lazy var store = SessionStore(settings: settings, providers: providers, starPrompt: starPrompt)
    /// BUB-34: dictation into the selected session.
    lazy var dictation = DictationController(store: store, settings: settings)
    /// BUB-39: in-app updates (Sparkle).
    lazy var updates = UpdateController(settings: settings, store: store)
    private var keyMonitor: Any?
    private var dictationMonitor: Any?
    private lazy var shortcutHints = ShortcutHintsController(store: store)

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Needed when run as a bare executable (`swift run`); a no-op inside the .app bundle.
        NSApp.setActivationPolicy(.regular)
        // Without a bundle (e.g. Run in Xcode) there is no AppIcon; use the drawn one for the Dock.
        if Bundle.main.bundleURL.pathExtension != "app" { NSApp.applicationIconImage = BubblegumIcon.image(size: 512) }
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.applyAppAppearance()
        store.start()
        dictation.start()
        starPrompt.appWasActive()
        shortcutHints.start()
        updates.start()
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        DebugSnapshot.runIfRequested(store: store, settings: settings, dictation: dictation, updates: updates)
        #endif

        // ⌘= is the unshifted key for ⌘+ on most layouts; treat it as "Bigger".
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == .command, event.charactersIgnoringModifiers == "=" {
                self?.settings.increaseFont()
                return nil
            }
            return event
        }
        dictationMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.handleDictationKey(event) ? nil : event
        }
    }

    /// BUB-34: ⌥Space starts dictation (hold to talk, or press to start/stop) and Esc cancels
    /// it, in the main window only, and not while a sheet or name field has the keyboard.
    /// Returns whether the event was used.
    private func handleDictationKey(_ event: NSEvent) -> Bool {
        let space: UInt16 = 49, escape: UInt16 = 53
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        switch event.type {
        case .keyDown where event.keyCode == space && mods == .option:
            guard settings.dictationEnabled, isMainWindow(event.window), !store.hasModalUI else { return false }
            if !event.isARepeat { dictation.shortcutPressed() }
            return true
        case .keyDown where event.keyCode == escape && mods.isEmpty:
            guard dictation.isActive, isMainWindow(event.window) else { return false }
            dictation.cancel()
            return true
        case .keyUp where event.keyCode == space:
            guard dictation.holding else { return false }
            dictation.shortcutReleased()
            return true
        case .flagsChanged where !mods.contains(.option):
            if dictation.holding { dictation.shortcutReleased() }
            return false
        default:
            return false
        }
    }

    private func isMainWindow(_ window: NSWindow?) -> Bool {
        window?.toolbar?.identifier == WindowChrome.toolbarIdentifier
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        store.appDidBecomeActive()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        // Default quit behavior: end all session processes; they resume next time.
        store.shutdown()
    }
}

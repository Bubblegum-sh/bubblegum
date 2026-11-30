import SwiftUI
import BubblegumCore

/// H-1: sheet offering to install the hooks for every installed provider (Claude Code, and
/// Codex / Gemini CLI when found, BUB-10).
struct HookSetupSheet: View {
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme

    var body: some View {
        let providers = store.providersMissingHooks.isEmpty ? [ProviderID.claude] : store.providersMissingHooks
        let names = ListFormatter.localizedString(byJoining: providers.map(\.descriptor.fullName))
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect to \(names)")
                .font(.system(size: 17, weight: .semibold))
            Text("Bubblegum learns when a session is working, needs you, or is done through each CLI’s official hooks. Without them, statuses and notifications won’t update.")
                .font(.system(size: 13))
                .foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Label("Adds a small hook script to Application Support/Bubblegum", systemImage: "doc.badge.plus")
                ForEach(providers, id: \.self) { p in
                    Label("Adds four hook entries to \(Session.abbreviate(store.paths.hookSettingsFile(p).path)) (backed up to \(store.paths.hookSettingsFile(p).lastPathComponent).bubblegum-backup first)",
                          systemImage: "gearshape.2")
                }
                if providers.contains(.codex) {
                    Label("Codex asks you once to review and trust the new hooks the next time it starts", systemImage: "hand.raised")
                }
                Label("The hook does nothing outside Bubblegum sessions", systemImage: "checkmark.shield")
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.text2)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Not Now") { store.showHookSheet = false }
                    .keyboardShortcut(.cancelAction)
                Button("Install hooks") { store.installHooks() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 460)
    }
}

import SwiftUI
import BubblegumCore

/// Settings, in toolbar tabs (BUB-34): General · Providers · Dictation. Applies immediately (P-2).
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var providers: ProviderDetector

    var body: some View {
        let theme = settings.theme
        TabView(selection: $settings.settingsTab) {
            GeneralSettingsPane()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            settingsPane { ProvidersSection() }
                .tabItem { Label("Providers", systemImage: "terminal") }
                .tag(SettingsTab.providers)
            settingsPane { DictationSettingsPane() }
                .tabItem { Label("Dictation", systemImage: "mic") }
                .tag(SettingsTab.dictation)
            settingsPane { UpdatesSettingsPane() }
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
                .tag(SettingsTab.updates)
        }
        .frame(width: 560)
        .onAppear { providers.refresh() }
        .background(theme.windowC)
        .foregroundStyle(theme.text1)
        .tint(theme.accentFillC)
        .environment(\.theme, theme)
        .preferredColorScheme(theme.isDark ? .dark : .light)
    }

    private func settingsPane<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(width: 560, alignment: .topLeading)
            .background(settings.theme.windowC)
    }
}

/// P-1: Theme, Font size and the Quick session folder, with a live terminal preview.
private struct GeneralSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var starPrompt: StarPromptController
    private let labelWidth: CGFloat = 150

    var body: some View {
        let theme = settings.theme
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Text("Theme")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.text2)
                    .frame(width: labelWidth, alignment: .leading)
                Picker("Theme", selection: $settings.appearance) {
                    Text("Dark").tag(AppAppearance.dark)
                    Text("Light").tag(AppAppearance.light)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            HStack(spacing: 16) {
                Text("Font size")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.text2)
                    .frame(width: labelWidth, alignment: .leading)
                HStack(spacing: 4) {
                    stepButton("−", label: "Smaller (⌘−)", enabled: settings.fontSize > AppSettings.fontRange.lowerBound) {
                        settings.decreaseFont()
                    }
                    Text("\(settings.fontSize) pt")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .frame(width: 54)
                        .accessibilityLabel("Font size \(settings.fontSize) points")
                    stepButton("+", label: "Larger (⌘+)", enabled: settings.fontSize < AppSettings.fontRange.upperBound) {
                        settings.increaseFont()
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevatedC))
                Text("⌘+ / ⌘−")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                Spacer()
            }

            quickFolderRow(theme)

            newSessionPositionRow(theme)

            preview(theme)

            inactiveSessionsRows(theme)

            Rectangle().fill(theme.borderC).frame(height: 1).padding(.horizontal, -28)

            footer(theme)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(width: 560)
        .background(theme.windowC)
    }

    /// BUB-11: where Quick sessions (⌘N) start. Highlighted when a Quick session couldn't
    /// start because the folder is gone.
    private func quickFolderRow(_ theme: Theme) -> some View {
        let missing = settings.quickFolderMissing
        return HStack(alignment: .top, spacing: 16) {
            Text("Quick session folder")
                .font(.system(size: 13))
                .foregroundStyle(missing ? theme.accentTextC : theme.text2)
                .frame(width: labelWidth, alignment: .leading)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    HStack(spacing: 7) {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.text2)
                            .accessibilityHidden(true)
                        Text(Session.abbreviate(settings.quickSessionFolder))
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 6).fill(theme.terminalC))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(missing ? theme.accentC : theme.borderC, lineWidth: missing ? 2 : 1))
                    .help(settings.quickSessionFolder)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Quick session folder \(Session.abbreviate(settings.quickSessionFolder))")

                    Button("Choose…") { settings.chooseQuickSessionFolder() }
                        .controlSize(.regular)
                }
                if missing {
                    Text("This folder no longer exists. Choose a new one.")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.accentTextC)
                }
                if !settings.isDefaultQuickSessionFolder {
                    HStack {
                        Spacer()
                        Button("Reset to \(Session.abbreviate(AppSettings.defaultQuickSessionFolder))") {
                            settings.resetQuickSessionFolder()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.accentTextC)
                    }
                }
            }
        }
        .onDisappear { settings.quickFolderMissing = false }
    }

    /// BUB-40: where a new session appears in its group (or Ungrouped).
    private func newSessionPositionRow(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Text("Add new sessions")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.text2)
                    .frame(width: labelWidth, alignment: .leading)
                Picker("Add new sessions", selection: $settings.newSessionPosition) {
                    Text("At the top").tag(NewSessionPosition.top)
                    Text("At the bottom").tag(NewSessionPosition.bottom)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            Text(settings.newSessionPosition == .top
                 ? "Newest first: a new session appears at the top of its group."
                 : "Default. A new session appears at the end of its group.")
                .font(.system(size: 11))
                .foregroundStyle(theme.text3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, labelWidth + 16)
        }
    }

    /// BUB-38: what happens to inactive sessions, and after how long.
    private func inactiveSessionsRows(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    Text("Inactive sessions")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text2)
                        .frame(width: labelWidth, alignment: .leading)
                    Picker("Inactive sessions", selection: $settings.autoArchiveMode) {
                        Text("Ask me").tag(AutoArchiveMode.ask)
                        Text("Automatic").tag(AutoArchiveMode.automatic)
                        Text("Never").tag(AutoArchiveMode.never)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Text(inactiveHint)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, labelWidth + 16)
            }
            if settings.autoArchiveMode != .never {
                HStack(spacing: 16) {
                    Text("Inactive for more than")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text2)
                        .frame(width: labelWidth, alignment: .leading)
                    Picker("Inactive for more than", selection: $settings.autoArchiveDays) {
                        ForEach(AutoArchive.thresholdChoices, id: \.self) { Text("\($0) days").tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                }
            }
        }
    }

    private var inactiveHint: String {
        switch settings.autoArchiveMode {
        case .ask: return "Shows the modal when inactive sessions pile up, at most \(AutoArchive.oncePhrase(days: settings.autoArchiveDays))."
        case .automatic: return "Checked when Bubblegum opens and once a day. Working sessions and ones waiting for you are skipped."
        case .never: return "Sessions stay until you archive them yourself."
        }
    }

    /// BUB-26: the version, and a link to star the repo on GitHub.
    private func footer(_ theme: Theme) -> some View {
        HStack(spacing: 10) {
            (Text("Bubblegum ") + Text(AppVersion.version).font(.system(size: 12, design: .monospaced)))
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .textSelection(.enabled)
            Spacer()
            Button { starPrompt.openGitHub() } label: {
                Label("Star on GitHub", systemImage: "star")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.accentTextC)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
            .help(StarPrompt.repositoryURL.absoluteString)
        }
    }

    private func stepButton(_ title: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(label)
        .accessibilityLabel(label)
    }

    private func preview(_ theme: Theme) -> some View {
        let size = CGFloat(settings.fontSize)
        let mono = Font(terminalFont(size: size))
        return VStack(alignment: .leading, spacing: size * 0.5) {
            (Text("> ").foregroundColor(theme.accentTextC).bold() + Text("run the tests"))
            (Text("● ").foregroundColor(theme.statusC(.idle)) + Text("Bash").bold() + Text("(npm test)").foregroundColor(theme.text2))
            Text("  └  42 passed").foregroundColor(theme.text3)
        }
        .font(mono)
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 104, maxHeight: 104, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.terminalC))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderC))
        .clipped()
        .accessibilityLabel("Terminal preview")
    }
}

/// Settings › Providers (BUB-10): status of Claude Code, Codex and Gemini CLI, the default
/// provider, install guides and sign-in hints.
private struct ProvidersSection: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var providers: ProviderDetector
    @Environment(\.theme) private var theme
    private let labelWidth: CGFloat = 132

    var body: some View {
        let statuses = providers.statuses ?? []
        let ready = ProviderRules.ready(statuses)
        let effective = ProviderRules.effectiveDefault(stored: settings.defaultProvider, statuses: providers.statuses)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                GroupLabel(text: "Providers")
                Spacer()
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(checkedText(now: context.date))
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text3)
                }
                Button {
                    providers.refresh()
                } label: {
                    Label(providers.isChecking ? "Checking…" : "Refresh", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(providers.isChecking)
                .help("Look for Claude Code, Codex and Gemini CLI again")
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    Text("Default provider")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text2)
                        .frame(width: labelWidth, alignment: .leading)
                    if ready.isEmpty {
                        Text(providers.statuses == nil ? "Checking…" : "No provider is ready")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.text3)
                    } else {
                        HStack(spacing: 2) {
                            ForEach(ready, id: \.self) { id in
                                defaultOption(id, on: id == effective.provider)
                            }
                        }
                        .padding(2)
                        .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevatedC))
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Default provider")
                    }
                }
                Text("Used for ⌘N and preselected in New session. Only Ready providers are listed.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                    .padding(.leading, labelWidth + 16)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, status in
                    ProviderRow(status: status, isDefault: status.id == effective.provider && status.isReady,
                                isLoading: providers.statuses == nil)
                        .overlay(alignment: .top) {
                            if i > 0 { Rectangle().fill(theme.borderC).frame(height: 1) }
                        }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.terminalC.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderC))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Providers")

            if effective.fellBack {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(theme.signInWarningC).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text("\(settings.defaultProvider.descriptor.displayName) is no longer ready, so new sessions use \(effective.provider.descriptor.displayName).")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.signInWarningC.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.signInWarningC.opacity(0.35)))
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Every provider, in registry order; placeholders until the first detection finishes.
    private var rows: [ProviderStatus] {
        ProviderID.agents.map { id in providers.status(id) ?? ProviderStatus(id: id, state: .notInstalled) }
    }

    private func checkedText(now: Date) -> String {
        if providers.isChecking { return "" }
        guard let at = providers.lastChecked else { return "" }
        let s = RelativeTime.short(from: at, now: now)
        return s == "now" ? "Checked just now" : "Checked \(s) ago"
    }

    private func defaultOption(_ id: ProviderID, on: Bool) -> some View {
        Button { settings.defaultProvider = id } label: {
            HStack(spacing: 6) {
                ProviderTagText(provider: id)
                Text(id.descriptor.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(on ? theme.text1 : theme.text2)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? theme.selectedRowC : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(id.descriptor.displayName)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

private struct ProviderRow: View {
    let status: ProviderStatus
    let isDefault: Bool
    let isLoading: Bool
    @Environment(\.theme) private var theme
    @State private var copied = false

    private var d: ProviderDescriptor { status.id.descriptor }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ProviderTagText(provider: status.id, size: 12, color: status.isReady ? theme.text1 : theme.text3)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevatedC))
                .overlay(alignment: .topTrailing) {
                    if status.state == .notSignedIn { SignInWarningDot(size: 9, ring: theme.windowC).offset(x: 2, y: -2) }
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(d.displayName).font(.system(size: 13, weight: .semibold))
                    if isDefault {
                        Text("Default")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.accentTextC)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(theme.selectedRowC))
                    }
                }
                HStack(spacing: 6) {
                    Circle().fill(dotColor).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(isLoading ? "Checking…" : ProviderStatusText.long(status))
                }
                .font(.system(size: 12))
                .foregroundStyle(statusColor)
                if let path = status.path {
                    Text(Session.abbreviate(path))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(path)
                }
                if status.state == .notSignedIn {
                    HStack(spacing: 6) {
                        Text("Run")
                        Text(d.signInCommand)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.text1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(theme.terminalC))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(theme.borderC))
                            .textSelection(.enabled)
                        Text("in a terminal to sign in, then press Refresh.")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text2)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 8)

            if !isLoading {
                if status.state == .notInstalled {
                    Link("Open install guide ↗", destination: d.installDocsURL)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.accentTextC)
                        .accessibilityLabel("Open \(d.fullName) install guide")
                        .frame(maxHeight: .infinity)
                } else if status.state == .notSignedIn {
                    Button(copied ? "Copied" : "Copy command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(d.signInCommand, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    .controlSize(.small)
                    .frame(maxHeight: .infinity)
                    .help("Copy “\(d.signInCommand)” to the clipboard")
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(d.fullName): \(isLoading ? "checking" : ProviderStatusText.long(status))")
    }

    private var dotColor: Color {
        switch status.state {
        case .ready: return theme.statusC(.idle)
        case .notSignedIn: return theme.signInWarningC
        case .notInstalled: return theme.text3.opacity(0.6)
        }
    }

    private var statusColor: Color {
        switch status.state {
        case .ready: return theme.text1
        case .notSignedIn: return theme.signInWarningC
        case .notInstalled: return theme.text2
        }
    }
}

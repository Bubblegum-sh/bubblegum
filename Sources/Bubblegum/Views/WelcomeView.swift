import SwiftUI
import UserNotifications
import BubblegumCore

/// BUB-41 (Welcome artboards): a 580×580 modal over the main window on the first launch, and from
/// Help › Welcome to Bubblegum. Welcome → Your AI tools → A few quick choices.
/// Return = the primary button, Esc = Skip setup, ⌘[ = Back, ↑/↓ = the default provider.
struct WelcomeView: View {
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme

    var body: some View {
        let step = store.welcomeStep
        ZStack {
            Color.black.opacity(theme.isDark ? 0.6 : 0.3)
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                Group {
                    switch step {
                    case .welcome: WelcomeIntroStep()
                    case .providers: WelcomeProvidersStep()
                    case .choices: WelcomeChoicesStep()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                footer(step)
            }
            .frame(width: 580, height: 580)
            .background(RoundedRectangle(cornerRadius: 14).fill(theme.popoverC))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.popoverBorderC))
            .shadow(color: .black.opacity(theme.isDark ? 0.6 : 0.2), radius: 40, y: 30)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityLabel("Welcome to Bubblegum, \(step.label)")
        }
        .onExitCommand { store.closeWelcome(startSession: false) }
        .onAppear {
            // At launch the search field takes focus once the window is up: keys belong to the
            // welcome window (Return, Esc, ⌘[, ↑/↓), not the field behind it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
    }

    private func footer(_ step: WelcomeStep) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(WelcomeStep.allCases, id: \.self) { s in
                    Button { store.welcomeStep = s } label: {
                        Capsule()
                            .fill(s == step ? theme.accentC : theme.text3.opacity(0.45))
                            .frame(width: s == step ? 18 : 6, height: 6)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(s.label)
                    .accessibilityAddTraits(s == step ? .isSelected : [])
                }
            }
            .animation(.easeOut(duration: 0.2), value: step)
            Spacer()
            if step.canSkip {
                Button { store.closeWelcome(startSession: false) } label: {
                    Text("Skip setup")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.text3)
                        .padding(.horizontal, 8)
                        .frame(height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let previous = step.previous {
                Button { store.welcomeStep = previous } label: {
                    Text("Back")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.text1)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevatedC))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.popoverBorderC))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)
                .help("Back (⌘[)")
            }
            Button {
                if let next = step.next { store.welcomeStep = next } else { store.closeWelcome(startSession: true) }
            } label: {
                Text(step.primaryTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.shortcutBadgeOnAccentC)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 7).fill(theme.accentC))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .overlay(alignment: .top) { Rectangle().fill(theme.borderC).frame(height: 1) }
    }
}

// MARK: Step 1

private struct WelcomeIntroStep: View {
    @Environment(\.theme) private var theme

    private let features: [(icon: String, title: String, body: String)] = [
        ("rectangle.stack", "Named sessions, in groups", "Every session gets a name. Group them by project with a colour."),
        ("bell", "Know when you’re needed", "A notification and a Dock badge when a session waits for you."),
        ("magnifyingglass", "Jump anywhere", "⌘K to search sessions, hold ⌘ and press 1–9 to switch."),
        ("mic", "Speak your prompt", "On-device dictation. Hold ⌥Space and talk."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: BubblegumIcon.image(size: 152))
                .resizable()
                .frame(width: 76, height: 76)
                .accessibilityHidden(true)
            Text("Welcome to Bubblegum")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 18)
                .accessibilityAddTraits(.isHeader)
            Text("One window for all your Claude Code, Codex and Gemini sessions.")
                .font(.system(size: 13))
                .foregroundStyle(theme.text2)
                .padding(.top, 8)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(features, id: \.title) { f in
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: f.icon)
                            .font(.system(size: 13))
                            .foregroundStyle(theme.accentTextC)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.selectedRowC))
                            .accessibilityHidden(true)
                        Text(f.title).font(.system(size: 13, weight: .semibold))
                        Text(f.body)
                            .font(.system(size: 12))
                            .foregroundStyle(theme.text2)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 10).fill(theme.windowC))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderC))
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 26)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 40)
        .padding(.top, 36)
    }
}

// MARK: Step 2

private struct WelcomeProvidersStep: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var providers: ProviderDetector
    @Environment(\.theme) private var theme

    var body: some View {
        let statuses = providers.statuses
        let noneReady = statuses != nil && ProviderRules.ready(statuses ?? []).isEmpty
        let shown = Welcome.shownDefault(stored: settings.defaultProvider, statuses: statuses)
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(step: .providers,
                       title: noneReady ? "Install an AI tool" : "Your AI tools",
                       subtitle: noneReady
                           ? "Bubblegum runs Claude Code, Codex and Gemini CLI. None of them is ready on this Mac yet."
                           : "Bubblegum found these on your Mac. Pick the one new sessions start with.")
            if let statuses {
                VStack(spacing: 8) {
                    ForEach(ProviderID.agents, id: \.self) { id in
                        row(statuses.first { $0.id == id } ?? ProviderStatus(id: id, state: .notInstalled), isDefault: id == shown)
                    }
                }
                .padding(.top, 20)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for Claude Code, Codex and Gemini CLI…")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                }
                .padding(.top, 24)
            }
            if noneReady {
                HStack(spacing: 10) {
                    Button(providers.isChecking ? "Checking…" : "Check again") { providers.refresh() }
                        .disabled(providers.isChecking)
                    Text("Installed one in a terminal? Check again. You can also start a plain Terminal session.")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14)
            } else {
                Text("Only ready tools can be the default. You can change all of this in Settings › Providers.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                    .padding(.top, 14)
            }
            // ↑ / ↓ move the default among the Ready providers.
            arrowKey(.upArrow, -1)
            arrowKey(.downArrow, 1)
        }
        .padding(.horizontal, 36)
        .padding(.top, 32)
    }

    private func row(_ status: ProviderStatus, isDefault: Bool) -> some View {
        let ready = status.isReady
        return HStack(spacing: 0) {
            Button {
                if ready { settings.defaultProvider = status.id }
            } label: {
                HStack(spacing: 12) {
                    radio(on: isDefault, enabled: ready)
                    ProviderTagText(provider: status.id, size: 11, color: ready ? theme.text1 : theme.text3)
                        .frame(width: 28, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(theme.elevatedC))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.id.descriptor.fullName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.text1)
                        HStack(spacing: 6) {
                            Circle().fill(dotColor(status.state)).frame(width: 7, height: 7).accessibilityHidden(true)
                            Text(statusText(status.state))
                                .font(.system(size: 12))
                                .foregroundStyle(theme.text2)
                        }
                    }
                    Spacer(minLength: 8)
                    if isDefault {
                        Text("Default")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accentTextC)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(theme.selectedRowC))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .accessibilityLabel("\(status.id.descriptor.fullName), \(statusText(status.state))")
            .accessibilityAddTraits(isDefault ? [.isSelected] : [])
            .accessibilityHint(ready ? "Makes it the default provider" : "Only ready tools can be the default")

            switch status.state {
            case .notSignedIn:
                Text("You need to log in")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.signInWarningC)
                    .padding(.trailing, 14)
            case .notInstalled:
                Link(destination: status.id.descriptor.installDocsURL) {
                    HStack(spacing: 4) {
                        Text("Install guide")
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.accentTextC)
                }
                .padding(.trailing, 14)
                .help(status.id.descriptor.installDocsURL.absoluteString)
            case .ready:
                EmptyView()
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.windowC))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isDefault ? theme.accentC : theme.borderC, lineWidth: isDefault ? 1.5 : 1))
    }

    private func radio(on: Bool, enabled: Bool) -> some View {
        Circle()
            .strokeBorder(on ? theme.accentC : theme.text3.opacity(enabled ? 0.9 : 0.4), lineWidth: 1.5)
            .frame(width: 14, height: 14)
            .overlay(Circle().fill(theme.accentC).padding(3.5).opacity(on ? 1 : 0))
            .accessibilityHidden(true)
    }

    private func dotColor(_ state: ProviderState) -> Color {
        switch state {
        case .ready: return theme.statusC(.idle)
        case .notSignedIn: return theme.signInWarningC
        case .notInstalled: return theme.text3
        }
    }

    private func statusText(_ state: ProviderState) -> String {
        switch state {
        case .ready: return "Ready · signed in"
        case .notSignedIn: return "Installed"
        case .notInstalled: return "Not installed"
        }
    }

    private func arrowKey(_ key: KeyEquivalent, _ delta: Int) -> some View {
        Button("") {
            let current = Welcome.shownDefault(stored: settings.defaultProvider, statuses: providers.statuses)
            if let next = Welcome.move(current, by: delta, statuses: providers.statuses) { settings.defaultProvider = next }
        }
        .keyboardShortcut(key, modifiers: [])
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

// MARK: Step 3

private struct WelcomeChoicesStep: View {
    @EnvironmentObject private var store: SessionStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme
    @State private var permission: UNAuthorizationStatus?
    @State private var asking = false
    private let labelWidth: CGFloat = 130

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(step: .choices, title: "A few quick choices", subtitle: "All of these live in Settings later.")
            VStack(alignment: .leading, spacing: 18) {
                notifications
                HStack(spacing: 16) {
                    label("Theme")
                    Picker("Theme", selection: $settings.appearance) {
                        Text("Dark").tag(AppAppearance.dark)
                        Text("Light").tag(AppAppearance.light)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 16) {
                        label("Install updates")
                        Picker("Install updates", selection: $settings.updateMode) {
                            ForEach(UpdateMode.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    Text(settings.updateMode.hint)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, labelWidth + 16)
                }
            }
            .padding(.top, 22)
        }
        .padding(.horizontal, 36)
        .padding(.top, 32)
        .task { permission = await store.notifier.permission() }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(theme.text2)
            .frame(width: labelWidth, alignment: .leading)
    }

    private var notifications: some View {
        HStack(spacing: 14) {
            Image(systemName: "bell")
                .font(.system(size: 14))
                .foregroundStyle(theme.accentTextC)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.selectedRowC))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Notifications").font(.system(size: 13, weight: .semibold))
                Text(notificationText)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
            }
            Spacer(minLength: 8)
            switch permission {
            case .authorized?, .provisional?, .ephemeral?:
                Label("Allowed", systemImage: "checkmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.statusC(.idle))
            case .denied?:
                Button("Open System Settings…") { store.notifier.openSystemSettings() }
                    .controlSize(.small)
            default:
                Button {
                    asking = true
                    Task {
                        permission = await store.notifier.requestPermission()
                        asking = false
                    }
                } label: {
                    Text("Allow…")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.shortcutBadgeOnAccentC)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(theme.accentC))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(asking)
                .keyboardShortcut("a", modifiers: .command)
                .help("Allow notifications (⌘A)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.windowC))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderC))
    }

    private var notificationText: String {
        switch permission {
        case .authorized?, .provisional?, .ephemeral?: return "You’ll hear when a session needs you."
        case .denied?: return "Turned off in System Settings."
        default: return "Get told when a session needs you."
        }
    }
}

/// "STEP 2 OF 3", the title and a line under it.
private struct StepHeader: View {
    let step: WelcomeStep
    let title: String
    let subtitle: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(step.label.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(theme.text3)
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }
}

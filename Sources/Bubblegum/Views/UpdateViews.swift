import SwiftUI
import BubblegumCore

/// BUB-39 (Updates · “new version available” artboard): the update window over the main window.
/// Available → Never update · Install now · Always update automatically (× / Esc = remind me tomorrow).
/// Install now downloads in the same window, then asks to relaunch, warning about working sessions.
struct UpdateDialogView: View {
    let dialog: UpdateController.Dialog
    @EnvironmentObject private var updates: UpdateController
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme
    @State private var hoverClose = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(theme.isDark ? 0.55 : 0.28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                header
                switch dialog {
                case .available(let update):
                    notes(update)
                    footer { availableButtons }
                case .downloading(_, let received, let expected):
                    progress(fraction: UpdateText.fraction(received: received, expected: expected),
                             label: UpdateText.progress(received: received, expected: expected))
                    footer {
                        Spacer()
                        secondaryButton("Cancel") { updates.cancelDownloading() }
                    }
                case .preparing:
                    progress(fraction: nil, label: "Checking the download…")
                    footer { Spacer() }
                case .ready:
                    if let warning = UpdateText.workingWarning(count: workingCount) { warningBox(warning) }
                    footer {
                        Spacer()
                        secondaryButton("Install when I quit") { updates.installWhenQuitting() }
                        primaryButton("Install and Relaunch", icon: nil) { updates.installAndRelaunch() }
                    }
                }
            }
            .frame(width: 520)
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.popoverC))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.popoverBorderC))
            .shadow(color: .black.opacity(theme.isDark ? 0.6 : 0.2), radius: 30, y: 24)
            .padding(.top, 140)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .onExitCommand {
            switch dialog {
            case .available: updates.remindLater()
            case .ready: updates.installWhenQuitting()
            case .downloading, .preparing: break
            }
        }
    }

    /// Working sessions stop when the app relaunches (the ready state warns about them).
    private var workingCount: Int {
        store.sessions.filter { [.starting, .working, .running].contains($0.status) }.count
    }

    private var title: (String, String) {
        let v = dialog.update.version
        switch dialog {
        case .available: return ("A new version of Bubblegum is available", "Bubblegum \(v) is out. You have \(AppVersion.version).")
        case .downloading: return ("Downloading Bubblegum \(v)…", "You can keep working while it downloads.")
        case .preparing: return ("Downloading Bubblegum \(v)…", "Almost done.")
        case .ready: return ("Bubblegum \(v) is ready to install", "Bubblegum will quit, update and open again.")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title.0)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text1)
                    .accessibilityAddTraits(.isHeader)
                Text(title.1)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
            }
            .padding(.top, 2)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if case .available = dialog {
                Button { updates.remindLater() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.text2)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(hoverClose ? theme.text3.opacity(0.18) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoverClose = $0 }
                .help("Remind me tomorrow")
                .accessibilityLabel("Close — remind me tomorrow")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }

    private func notes(_ update: UpdateController.Update) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("What’s new")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.text1)
                    Text(update.version)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.text3)
                }
                if update.notes.isEmpty {
                    Text("No release notes for this version.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text3)
                }
                ForEach(Array(update.notes.enumerated()), id: \.offset) { _, block in
                    noteBlock(block)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(height: 168)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.terminalC))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderC))
        .padding(.horizontal, 20)
        .padding(.top, 16)
    }

    @ViewBuilder private func noteBlock(_ block: ReleaseNotes.Block) -> some View {
        switch block {
        case .heading(let text):
            Text(inline(text))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.text1)
                .padding(.top, 4)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•").foregroundStyle(theme.text3).accessibilityHidden(true)
                Text(inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.text2)
        case .paragraph(let text):
            Text(inline(text))
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// **bold**, `code` and links inside one line of the notes.
    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private func progress(fraction: Double?, label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
            }
            .progressViewStyle(.linear)
            .tint(theme.accentC)
            .accessibilityLabel("Download progress")
            Text(label)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.text3)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    private func warningBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundStyle(theme.signInWarningC)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(theme.text1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.signInWarningC.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.signInWarningC.opacity(0.35)))
        .padding(.horizontal, 20)
        .padding(.top, 16)
    }

    private func footer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(theme.borderC).frame(height: 1).padding(.top, 18)
            HStack(spacing: 8) { content() }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
    }

    @ViewBuilder private var availableButtons: some View {
        Button { updates.neverUpdate() } label: {
            Text("Never update")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.text3)
                .padding(.horizontal, 4)
                .frame(height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Spacer()
        secondaryButton("Install now") { updates.installNow() }
        primaryButton("Always update automatically", icon: "arrow.clockwise") { updates.updateAutomatically() }
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.text1)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevatedC))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.popoverBorderC))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func primaryButton(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).accessibilityHidden(true) }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.shortcutBadgeOnAccentC)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(theme.accentC))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }
}

/// BUB-39: bottom-right toast: "Automatic updates are on", "Bubblegum X is ready" + Restart,
/// "Updates are off", "You’re up to date", errors.
struct UpdateToastView: View {
    let toast: UpdateController.Toast
    @EnvironmentObject private var updates: UpdateController
    @Environment(\.theme) private var theme
    @State private var hoverClose = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.accentTextC)
                .frame(width: 32, height: 32)
                .background(Circle().fill(theme.selectedRowC))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text1)
                Text(toast.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if toast.restart {
                Button { updates.restartToUpdate() } label: {
                    Text("Restart")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.text1)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(theme.elevatedC))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.popoverBorderC))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { updates.dismissToast() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.text2)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(hoverClose ? theme.text3.opacity(0.18) : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoverClose = $0 }
            .accessibilityLabel("Dismiss")
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 12))
        .frame(width: 380)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.popoverC))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.popoverBorderC))
        .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.18), radius: 20, y: 16)
        .accessibilityElement(children: .contain)
        .onAppear {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: "\(toast.title). \(toast.subtitle)",
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        }
    }
}

/// BUB-39: Settings › Updates. Install updates (Ask me · Automatic · Never), the version,
/// "Last checked …" and Check Now.
struct UpdatesSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var updates: UpdateController
    @Environment(\.theme) private var theme
    private let labelWidth: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    Text("Install updates")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text2)
                        .frame(width: labelWidth, alignment: .leading)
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

            Rectangle().fill(theme.borderC).frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    (Text("Bubblegum ") + Text(AppVersion.version).font(.system(size: 12, design: .monospaced)))
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text1)
                        .textSelection(.enabled)
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(updates.isAvailable
                             ? (updates.isChecking ? "Checking…" : UpdateText.lastChecked(updates.lastChecked, now: context.date))
                             : updates.unavailableReason)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.text3)
                    }
                }
                Spacer()
                Button(updates.isChecking ? "Checking…" : "Check Now") { updates.checkForUpdates() }
                    .disabled(!updates.canCheck)
                    .help("Check for a new version of Bubblegum")
            }
        }
    }
}

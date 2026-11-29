import SwiftUI
import BubblegumCore

/// P-1: Theme, Font size and the Quick session folder, with a live terminal preview. Applies immediately (P-2).
struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    private let labelWidth: CGFloat = 132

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

            preview(theme)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(width: 480)
        .background(theme.windowC)
        .foregroundStyle(theme.text1)
        .tint(theme.accentFillC)
        .environment(\.theme, theme)
        .preferredColorScheme(theme.isDark ? .dark : .light)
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

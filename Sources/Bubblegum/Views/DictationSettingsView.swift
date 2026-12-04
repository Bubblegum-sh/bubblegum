import AVFoundation
import Speech
import SwiftUI
import BubblegumCore

/// Settings › Dictation (BUB-34): on/off, the ⌥Space shortcut and its mode, code words, what
/// happens after dictating, the languages macOS offers, and engine/microphone status.
struct DictationSettingsPane: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var dictation: DictationController
    @EnvironmentObject private var languages: DictationLanguages
    @Environment(\.theme) private var theme
    @State private var micStatus = DictationController.microphoneStatus
    @State private var speechStatus = DictationController.speechStatus
    private let labelWidth: CGFloat = 134

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text("Dictation in sessions")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(settings.dictationEnabled ? "On" : "Off")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
                Toggle("Dictation in sessions", isOn: $settings.dictationEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 16) {
                row("Shortcut") {
                    HStack(spacing: 4) {
                        KeyCap(text: "⌥")
                        KeyCap(text: "Space", minWidth: 56)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Option Space")
                }

                VStack(alignment: .leading, spacing: 6) {
                    row("Shortcut works as") {
                        Picker("Shortcut works as", selection: $settings.dictationShortcutMode) {
                            Text("Hold to talk").tag(DictationShortcutMode.hold)
                            Text("Press to start / stop").tag(DictationShortcutMode.toggle)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    hint(settings.dictationShortcutMode == .hold
                         ? "Hold ⌥Space while you speak; release to insert. Esc cancels."
                         : "Press ⌥Space to start and again to insert. Esc cancels.")
                }

                HStack(alignment: .top, spacing: 16) {
                    label("Code words").padding(.top, 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Use names from the session folder")
                            .font(.system(size: 13))
                        (Text("File and symbol names help terms like ")
                         + Text("useEffect").font(.system(size: 11, design: .monospaced)).foregroundColor(theme.accentTextC)
                         + Text(" come out right. Nothing leaves this Mac."))
                            .font(.system(size: 11))
                            .foregroundStyle(theme.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("Use names from the session folder", isOn: $settings.dictationCodeWords)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                }

                row("Show words") {
                    Picker("Show words", selection: $settings.dictationLiveText) {
                        Text("In a panel").tag(DictationLiveText.panel)
                        Text("At the cursor").tag(DictationLiveText.cursor)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                row("After dictating") {
                    Picker("After dictating", selection: $settings.dictationAfter) {
                        Text("Insert, I press ⏎").tag(DictationAfter.insert)
                        Text("Insert and send").tag(DictationAfter.send)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                languagesSection
                statusSection
            }
            .disabled(!settings.dictationEnabled)
            .opacity(settings.dictationEnabled ? 1 : 0.4)
        }
        .onAppear {
            micStatus = DictationController.microphoneStatus
            speechStatus = DictationController.speechStatus
            Task { await languages.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            micStatus = DictationController.microphoneStatus
            speechStatus = DictationController.speechStatus
        }
    }

    // MARK: Languages

    private var languagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                SectionCaption(text: "Languages")
                Spacer()
                Text(languages.all.isEmpty ? (languages.isLoading ? "Checking…" : "")
                     : "\(languages.installedCount) installed · \(languages.all.count) available")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(orderedLanguages.enumerated()), id: \.element.id) { i, lang in
                        LanguageRow(language: lang, selected: lang.id == settings.dictationLanguage,
                                    canDownload: languages.canDownload) {
                            pick(lang)
                        } download: {
                            Task { await languages.download(lang.id) }
                        }
                        .overlay(alignment: .top) {
                            if i > 0 { Rectangle().fill(theme.borderC).frame(height: 1) }
                        }
                    }
                }
            }
            .frame(height: 146)
            .overlay {
                if languages.all.isEmpty && !languages.isLoading {
                    Text("macOS offers no on-device dictation languages on this Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text3)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.terminalC.opacity(0.35)))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderC))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Languages")

            hint(languagesNote)
        }
    }

    /// The chosen language first, then installed ones, then the rest (as the catalog sorts them).
    private var orderedLanguages: [DictationLanguage] {
        let chosen = languages.all.filter { $0.id == settings.dictationLanguage }
        return chosen + languages.all.filter { $0.id != settings.dictationLanguage }
    }

    /// Never a hard-coded list: names the user's own languages macOS doesn't offer, if any.
    private var languagesNote: String {
        var note = languages.canDownload
            ? "This list comes from macOS and grows with system updates."
            : "This list comes from macOS. Add languages in System Settings › Keyboard › Dictation."
        guard !languages.all.isEmpty else { return note }
        let offered = Set(languages.all.compactMap { $0.locale.language.languageCode?.identifier })
        let missing = Locale.preferredLanguages
            .compactMap { Locale(identifier: $0).language.languageCode?.identifier }
            .filter { !offered.contains($0) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .compactMap { Locale.current.localizedString(forLanguageCode: $0)?.capitalized(with: Locale.current) }
        if !missing.isEmpty {
            let names = ListFormatter.localizedString(byJoining: missing)
            note += " \(names) \(missing.count == 1 ? "isn't" : "aren't") offered by Apple's on-device engine on this Mac yet."
        }
        return note
    }

    /// Picking a language that isn't installed downloads it first, then selects it.
    private func pick(_ lang: DictationLanguage) {
        if lang.isInstalled {
            settings.dictationLanguage = lang.id
        } else if languages.canDownload, case .available = lang.state {
            Task {
                if await languages.download(lang.id) { settings.dictationLanguage = lang.id }
            }
        }
    }

    // MARK: Status

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionCaption(text: "Status")
            VStack(spacing: 0) {
                StatusRow(label: "Speech engine", value: "Apple, on device · \(dictation.engineKind.displayName)", state: .good)
                    .accessibilityLabel("Speech engine: Apple, on device, \(dictation.engineKind.displayName)")
                micRow
                    .overlay(alignment: .top) { Rectangle().fill(theme.borderC).frame(height: 1) }
                if speechStatus == .denied || speechStatus == .restricted {
                    StatusRow(label: "Speech recognition", value: "Not allowed", state: .bad,
                              action: ("Open System Settings", { NSWorkspace.shared.open(DictationController.Permission.speech.settingsURL) }))
                        .overlay(alignment: .top) { Rectangle().fill(theme.borderC).frame(height: 1) }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.terminalC.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderC))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Dictation status")
        }
    }

    @ViewBuilder
    private var micRow: some View {
        switch micStatus {
        case .authorized:
            StatusRow(label: "Microphone", value: "Allowed", state: .good)
        case .notDetermined:
            StatusRow(label: "Microphone", value: "Asked the first time you dictate", state: .neutral)
        default:
            StatusRow(label: "Microphone", value: "Not allowed", state: .bad,
                      action: ("Open System Settings", { NSWorkspace.shared.open(DictationController.Permission.microphone.settingsURL) }))
        }
    }

    // MARK: Pieces

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(theme.text2)
            .frame(width: labelWidth, alignment: .leading)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 16) {
            label(title)
            content()
            Spacer(minLength: 0)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(theme.text3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, labelWidth + 16)
    }
}

/// "LANGUAGES", "STATUS".
private struct SectionCaption: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(theme.text3)
            .accessibilityAddTraits(.isHeader)
    }
}

struct KeyCap: View {
    let text: String
    var minWidth: CGFloat = 22
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.text1)
            .padding(.horizontal, 6)
            .frame(minWidth: minWidth, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(theme.elevatedC))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(theme.popoverBorderC))
    }
}

private struct LanguageRow: View {
    let language: DictationLanguage
    let selected: Bool
    let canDownload: Bool
    let pick: () -> Void
    let download: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Button(action: pick) {
                HStack(spacing: 8) {
                    Circle()
                        .strokeBorder(selected ? theme.accentC : theme.text3, lineWidth: 1.5)
                        .background(Circle().fill(selected ? theme.accentC : .clear).padding(3.5))
                        .frame(width: 14, height: 14)
                        .accessibilityHidden(true)
                    Text(language.name)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text1)
                    Text(language.region)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(language.name), \(language.region)")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            .help(language.isInstalled ? "Dictate in \(language.name)" : "Download \(language.name), then dictate in it")

            Spacer()

            switch language.state {
            case .installed:
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(theme.statusC(.idle))
                        .accessibilityHidden(true)
                    Text("Installed")
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.text3)
            case .downloading(let p):
                HStack(spacing: 8) {
                    ProgressBar(value: p)
                        .frame(width: 64, height: 4)
                        .accessibilityLabel("Downloading \(language.name)")
                        .accessibilityValue("\(Int(p * 100)) percent")
                    Text("\(Int(p * 100))%")
                        .monospacedDigit()
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.text2)
            case .available:
                if canDownload {
                    Button("Download", action: download)
                        .controlSize(.small)
                        .accessibilityLabel("Download \(language.name)")
                } else {
                    Text("Not on this Mac")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text3)
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .frame(minHeight: 36)
    }
}

private struct StatusRow: View {
    enum State { case good, neutral, bad }

    let label: String
    let value: String
    let state: State
    var action: (String, () -> Void)? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .frame(width: 150, alignment: .leading)
            Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(state == .bad ? theme.dangerC : theme.text1)
            Spacer()
            if let action {
                Button(action.0, action: action.1).controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }

    private var dot: Color {
        switch state {
        case .good: return theme.statusC(.idle)
        case .neutral: return theme.text3.opacity(0.6)
        case .bad: return theme.dangerC
        }
    }
}

/// A thin accent progress bar on the elevated fill.
struct ProgressBar: View {
    let value: Double
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.elevatedC)
                Capsule().fill(theme.accentC).frame(width: max(0, min(1, value)) * g.size.width)
            }
        }
    }
}

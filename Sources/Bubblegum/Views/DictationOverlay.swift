import SwiftUI
import BubblegumCore

// BUB-34: dictation in the terminal. Laid over the terminal view in its own coordinates
// (top-left origin, one cell = `cursor.cell`), so it follows every TUI redraw.

/// Over the terminal, in the "At the cursor" style: live text at the cursor and the plate
/// above it.
struct DictationInlineLayer: View {
    let sessionId: UUID
    @EnvironmentObject private var dictation: DictationController
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme

    /// Cells kept free at the right end of the prompt line by inline text.
    static let rightCells = 1

    var body: some View {
        GeometryReader { geo in
            if settings.dictationEnabled, let c = dictation.cursor, c.inPrompt {
                let font = terminalFont(size: CGFloat(settings.fontSize))
                ZStack(alignment: .topLeading) {
                    // Anchors the alignment guides to the terminal's top-left corner.
                    Color.clear.frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                    if showsInline {
                        liveText(c, font: font, width: geo.size.width)
                            .allowsHitTesting(false)
                        plate(c)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .allowsHitTesting(showsInline)
    }

    private var showsInline: Bool {
        guard settings.dictationLiveText == .cursor else { return false }
        switch dictation.phase {
        case .starting, .listening, .finishing: return true
        default: return false
        }
    }

    // MARK: Live text

    private func liveText(_ c: TerminalCursor, font: NSFont, width: CGFloat) -> some View {
        let usable = min(c.cols, Int(width / max(c.cell.width, 1))) - Self.rightCells
        let lines = DictationLayout.wrap(final: dictation.transcript.final, volatile: dictation.transcript.volatile,
                                         firstLineCells: max(usable - c.col, 4), lineCells: max(usable - c.inputCol, 8))
        let available = max(c.rows - c.row, 1)
        let shown = lines.count <= available ? lines : [lines[0]] + lines.suffix(available - 1)
        return ForEach(Array(shown.enumerated()), id: \.offset) { i, runs in
            HStack(spacing: 0) {
                ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                    runText(run, font: font)
                }
                if i == shown.count - 1 { caret(c) }
            }
            .frame(height: c.cell.height)
            .background(theme.terminalC)
            .offset(x: CGFloat(i == 0 ? c.col : c.inputCol) * c.cell.width, y: CGFloat(c.row + i) * c.cell.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dictated text")
        .accessibilityValue(dictation.transcript.full)
    }

    private func runText(_ run: DictationLayout.Run, font: NSFont) -> some View {
        Text(run.text)
            .font(Font(font))
            .fixedSize()
            .foregroundStyle(run.kind == .final ? theme.text1 : theme.text3)
            .underline(run.kind == .volatile, pattern: .dot, color: theme.text3)
            .background(run.kind == .final ? theme.accentC.opacity(theme.isDark ? 0.16 : 0.10) : .clear)
    }

    private func caret(_ c: TerminalCursor) -> some View {
        HStack(spacing: 7) {
            BlinkingCaret(height: c.cell.height * 0.9)
            PulsingDot(size: 7)
        }
        .padding(.leading, 1)
        .padding(.trailing, 4)
    }

    // MARK: Plate

    private func plate(_ c: TerminalCursor) -> some View {
        let above = c.row > 0
        return DictationPlate(holding: dictation.holding, mode: settings.dictationShortcutMode)
            .fixedSize()
            .alignmentGuide(.leading) { _ in -max(CGFloat(c.inputCol) * c.cell.width - 8, 0) }
            .alignmentGuide(.top) { d in
                above ? d.height - CGFloat(c.row) * c.cell.height + 6 : -CGFloat(c.row + 1) * c.cell.height - 6
            }
    }
}

/// The round dictation mic: outline when idle, filled while listening. ⌥Space is
/// in its tooltip; Insert lives in the panel (or the plate).
/// BUB-34: a thin bar under the terminal, like the session header above it, with the
/// dictation pill at its right end. Outside the terminal, so it never covers text.
struct DictationBar: View {
    @EnvironmentObject private var dictation: DictationController
    @Environment(\.theme) private var theme

    static let height: CGFloat = 44

    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            if dictation.isListening || dictation.phase == .finishing {
                ListeningPill()
            } else {
                IdlePill()
            }
        }
        .padding(.horizontal, 18)
        .frame(height: Self.height)
        .background(theme.windowC)
        .overlay(alignment: .top) { Rectangle().fill(theme.borderC).frame(height: 1) }
    }
}

private enum PillMetrics {
    static let height: CGFloat = 28
}

/// Idle: `🎙 ········ EN` in a pink outline. The mic and dots start dictation; EN picks the
/// language.
private struct IdlePill: View {
    @EnvironmentObject private var dictation: DictationController
    @Environment(\.theme) private var theme
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Button { dictation.micPillClicked() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "mic")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accentTextC)
                    HStack(spacing: 3) {
                        ForEach(0..<8, id: \.self) { _ in
                            Circle().fill(theme.text3.opacity(0.7)).frame(width: 2.5, height: 2.5)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dictate (⌥Space)")
            .accessibilityLabel("Dictate")
            LanguageChip(compact: true)
        }
        .padding(.leading, 11)
        .padding(.trailing, 4)
        .frame(height: PillMetrics.height)
        .background(Capsule().fill(theme.accentC.opacity(hover ? 0.08 : 0)))
        .overlay(Capsule().strokeBorder(theme.accentTextC, lineWidth: 1))
        .onHover { hover = $0 }
    }
}

/// Listening: recording dot, waveform, elapsed time, and `↩ Insert`.
private struct ListeningPill: View {
    @EnvironmentObject private var dictation: DictationController
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            PulsingDot(size: 8)
            Waveform(level: dictation.level, bars: 9, height: 16, barWidth: 2.5)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Self.elapsed(since: dictation.listeningSince, now: context.date))
                    .monospacedDigit()
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.text1)
            Button { dictation.insert() } label: {
                (Text(Image(systemName: "return")) + Text(" Insert"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.shortcutBadgeOnAccentC)
                    .padding(.horizontal, 9)
                    .frame(height: PillMetrics.height - 8)
                    .background(Capsule().fill(theme.accentC))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(dictation.phase == .finishing)
            .help("Stop and insert (⌥Space) · Esc cancels")
            .accessibilityLabel("Insert dictation")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: PillMetrics.height)
        .background(Capsule().fill(theme.accentC.opacity(0.1)))
        .overlay(Capsule().strokeBorder(theme.accentTextC, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Listening")
    }

    static func elapsed(since start: Date?, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start ?? now)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Above the prompt line: waveform, language chip, and how to finish.
private struct DictationPlate: View {
    let holding: Bool
    let mode: DictationShortcutMode
    @EnvironmentObject private var dictation: DictationController
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Waveform(level: dictation.level, bars: 6, height: 14, barWidth: 2)
            LanguageChip(compact: true)
            (Text(holding ? "release " : "") + Text("⌥Space").foregroundColor(theme.text1).bold()
             + Text(" to insert · ") + Text("Esc").foregroundColor(theme.text1).bold() + Text(" cancel"))
        }
        .font(.system(size: 11))
        .foregroundStyle(theme.text2)
        .padding(.vertical, 4)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.popoverC))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.accentC))
        .shadow(color: .black.opacity(0.32), radius: 11, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dictating in \(dictation.language?.name ?? "")")
    }
}

/// The language code; a menu of installed languages to switch to.
private struct LanguageChip: View {
    var compact = false
    @EnvironmentObject private var dictation: DictationController
    @Environment(\.theme) private var theme

    var body: some View {
        let lang = dictation.language
        Menu {
            ForEach(dictation.languages.all.filter(\.isInstalled)) { l in
                Button {
                    dictation.switchLanguage(l.id)
                } label: {
                    if l.id == lang?.id { Label("\(l.name) (\(l.region))", systemImage: "checkmark") } else { Text("\(l.name) (\(l.region))") }
                }
            }
            Divider()
            Button("Other languages…") { dictation.showLanguages() }
        } label: {
            (Text(lang?.shortCode ?? "—").foregroundColor(theme.text1)
             + Text(compact ? "" : "  \(Image(systemName: "chevron.down"))").font(.system(size: 8, weight: .bold)).foregroundColor(theme.text2))
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(compact ? theme.elevatedC : .clear))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Change language")
        .accessibilityLabel("Dictation language: \(lang?.name ?? "none"). Change language")
    }
}

// MARK: Panel (cursor not in the prompt line, first use, errors)

/// Floating panel over the bottom of the terminal.
struct DictationPanelLayer: View {
    @EnvironmentObject private var dictation: DictationController
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            if let toast = dictation.inserted {
                HStack { Spacer(); InsertedToast(note: toast) }
                    .padding(.horizontal, 22)
                    .transition(.opacity)
            }
            if showsPanel {
                panel
                    .frame(width: 620)
                    .padding(.bottom, 80)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: showsPanel)
        .animation(.easeOut(duration: 0.15), value: dictation.inserted)
    }

    private var inPrompt: Bool { dictation.cursor?.inPrompt == true }

    private var showsPanel: Bool {
        switch dictation.phase {
        case .idle: return false
        case .starting, .listening, .finishing: return settings.dictationLiveText == .panel || !inPrompt
        default: return true
        }
    }

    @ViewBuilder
    private var panel: some View {
        let ring = isQuiet ? Color.clear : theme.accentC.opacity(theme.isDark ? 0.18 : 0.14)
        VStack(alignment: .leading, spacing: 12) {
            switch dictation.phase {
            case .offer(let id): offer(id)
            case .downloading(let id, let p): downloading(id, p)
            case .denied(let what): denied(what)
            case .failed(let message): failed(message)
            default: listening
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(theme.popoverC))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isQuiet ? theme.popoverBorderC : theme.accentC))
        .background(RoundedRectangle(cornerRadius: 14).stroke(ring, lineWidth: 8))
        .shadow(color: .black.opacity(0.38), radius: 24, y: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panelLabel)
    }

    private var isQuiet: Bool {
        switch dictation.phase {
        case .denied, .failed: return true
        default: return false
        }
    }

    private var panelLabel: String {
        switch dictation.phase {
        case .offer(let id): return "Download \(name(id)) for dictation"
        case .downloading: return "Preparing dictation"
        case .denied: return "Microphone access needed"
        case .failed: return "Dictation unavailable"
        default: return "Dictation"
        }
    }

    private func name(_ id: String) -> String { dictation.languages.language(id)?.name ?? "the language" }

    private var listening: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                PulsingDot(size: 9)
                Text(dictation.phase == .starting ? "Starting…" : "Listening")
                    .font(.system(size: 13, weight: .semibold))
                LanguageChip()
                Spacer()
                Label("On this Mac", systemImage: "lock")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                IconButton(systemImage: "xmark", label: "Cancel dictation (Esc)", size: 11) { dictation.cancel() }
            }
            transcriptText
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            HStack(spacing: 12) {
                (Text(dictation.holding ? "Release " : "Press ") + Text("⌥Space").foregroundColor(theme.text2).bold()
                 + Text(" to insert · ") + Text("Esc").foregroundColor(theme.text2).bold() + Text(" to cancel"))
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                Spacer()
            }
            .padding(.top, 10)
            .overlay(alignment: .top) { Rectangle().fill(theme.borderC).frame(height: 1) }
        }
    }

    /// Heard words: finished ones in the text colour with code words as pink monospace chips,
    /// the still-changing tail in grey, then the caret.
    private var transcriptText: some View {
        let t = dictation.transcript
        var text = styled(t.final, volatile: false)
        if !t.final.isEmpty && !t.volatile.isEmpty { text += AttributedString(" ") }
        text += styled(t.volatile, volatile: true)
        if t.isEmpty {
            var placeholder = AttributedString("Speak now…")
            placeholder.foregroundColor = theme.text3
            text = placeholder
        }
        var caret = AttributedString("\u{258F}")
        caret.foregroundColor = theme.accentC
        text += caret
        return Text(text)
            .font(.system(size: 16))
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityLabel(t.isEmpty ? "Nothing heard yet" : t.full)
    }

    private func styled(_ s: String, volatile: Bool) -> AttributedString {
        var out = AttributedString()
        for (i, word) in s.split(separator: " ", omittingEmptySubsequences: false).enumerated() {
            if i > 0 { out += AttributedString(" ") }
            let core = word.trimmingCharacters(in: .punctuationCharacters)
            var piece = AttributedString(word)
            piece.foregroundColor = volatile ? theme.text3 : theme.text1
            if !volatile, !core.isEmpty, CodeWords.isCodeLike(core), let r = piece.range(of: core) {
                piece[r].font = .system(size: 15, design: .monospaced)
                piece[r].foregroundColor = theme.accentTextC
                piece[r].backgroundColor = theme.accentC.opacity(theme.isDark ? 0.14 : 0.10)
            }
            out += piece
        }
        return out
    }

    private func offer(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                PanelIcon(systemImage: "arrow.down.to.line", tint: theme.accentTextC, fill: theme.selectedRowC)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Download \(name(id)) for dictation?")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(name(id)) isn't on this Mac yet. macOS downloads the on-device speech model once and keeps it for every app. Speech never leaves your Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Button("Other languages…") { dictation.showLanguages() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.accentTextC)
                Spacer()
                Button("Not now") { dictation.cancel() }
                    .keyboardShortcut(.cancelAction)
                Button("Download \(name(id))") { dictation.downloadOffered() }
                    .buttonStyle(AccentButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func downloading(_ id: String, _ p: Double) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.accentC)
                    .accessibilityHidden(true)
                Text("Getting \(name(id)) dictation ready")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(Int(p * 100))%")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(theme.text2)
            }
            ProgressBar(value: p)
                .frame(height: 6)
                .accessibilityLabel("\(name(id)) speech model download")
                .accessibilityValue("\(Int(p * 100)) percent")
            HStack(spacing: 12) {
                Text("Recording starts as soon as it's ready. You can keep working meanwhile.")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
                Spacer()
                Button("Cancel") { dictation.cancel() }
            }
        }
    }

    private func denied(_ what: DictationController.Permission) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                PanelIcon(systemImage: "mic.slash", tint: theme.dangerC, fill: theme.dangerC.opacity(0.14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(what == .microphone ? "Bubblegum can't use the microphone" : "Bubblegum can't use speech recognition")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Turn on Bubblegum in System Settings › Privacy & Security › \(what == .microphone ? "Microphone" : "Speech Recognition"), then press ⌥Space again.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Not now") { dictation.cancel() }
                    .keyboardShortcut(.cancelAction)
                Button("Open System Settings") { dictation.openPrivacySettings() }
                    .buttonStyle(AccentButtonStyle())
            }
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                PanelIcon(systemImage: "exclamationmark.triangle", tint: theme.warningC, fill: theme.warningC.opacity(0.14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dictation didn't start")
                        .font(.system(size: 13, weight: .semibold))
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            HStack(spacing: 8) {
                Button("Dictation Settings…") { dictation.showLanguages() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.accentTextC)
                Spacer()
                Button("OK") { dictation.cancel() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct PanelIcon: View {
    let systemImage: String
    let tint: Color
    let fill: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(fill))
            .accessibilityHidden(true)
    }
}

/// "✓ Inserted 18 words · review, then ⏎ to send".
private struct InsertedToast: View {
    let note: DictationController.Inserted
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.statusC(.idle))
                .accessibilityHidden(true)
            Text("Inserted \(note.words) \(note.words == 1 ? "word" : "words")")
            Text(note.sent ? "· sent" : "· review, then ⏎ to send")
                .foregroundStyle(theme.text3)
        }
        .font(.system(size: 12))
        .padding(.vertical, 7)
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .background(Capsule().fill(theme.popoverC))
        .overlay(Capsule().stroke(theme.popoverBorderC))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 8)
        .padding(.bottom, 52)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Small pieces

struct AccentButtonStyle: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(theme.shortcutBadgeOnAccentC)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(theme.accentC.opacity(configuration.isPressed ? 0.8 : 1)))
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}

/// Bars that follow the microphone level, each a little out of step.
struct Waveform: View {
    let level: Float
    let bars: Int
    let height: CGFloat
    let barWidth: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: barWidth) {
                ForEach(0..<bars, id: \.self) { i in
                    let wobble = Self.wobble(bar: i, at: t)
                    RoundedRectangle(cornerRadius: barWidth / 2)
                        .fill(theme.accentC.opacity(0.55 + 0.45 * wobble))
                        .frame(width: barWidth, height: max(barHeight(wobble: wobble), barWidth))
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }

    // Kept out of the view builder with explicit types: inline, Swift 6.3 (Xcode 26.6) gave up
    // type-checking the height expression ("unable to type-check this expression in reasonable time").

    /// 0…1, each bar on its own phase and speed.
    private static func wobble(bar i: Int, at t: Double) -> Double {
        let speed: Double = 5.5 + Double(i % 5)
        let phase: Double = Double(i) * 1.3
        return 0.5 + 0.5 * sin(t * speed + phase)
    }

    private func barHeight(wobble: Double) -> CGFloat {
        let swing: Double = 0.55 + 0.45 * wobble
        let fraction: Double = 0.25 + 0.75 * Double(level) * swing
        return height * CGFloat(fraction)
    }
}

private struct BlinkingCaret: View {
    let height: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let on = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            Rectangle().fill(theme.accentC).frame(width: 2, height: height).opacity(on ? 1 : 0)
        }
        .accessibilityHidden(true)
    }
}

struct PulsingDot: View {
    let size: CGFloat
    @Environment(\.theme) private var theme
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(theme.accentC)
            .frame(width: size, height: size)
            .scaleEffect(dim ? 0.8 : 1)
            .opacity(dim ? 0.45 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { dim = true }
            }
            .accessibilityHidden(true)
    }
}

import Foundation
import Speech

/// BUB-34: one language the on-device engine offers on this Mac.
struct DictationLanguage: Identifiable, Equatable {
    enum State: Equatable {
        case installed
        case available
        case downloading(Double)
    }

    /// BCP-47 identifier, e.g. "en-US"; the stored setting.
    let id: String
    let locale: Locale
    var state: State

    var name: String {
        let code = locale.language.languageCode?.identifier ?? id
        return Locale.current.localizedString(forLanguageCode: code)?.capitalized(with: Locale.current) ?? id
    }

    var region: String {
        guard let r = locale.region?.identifier else { return "" }
        return Locale.current.localizedString(forRegionCode: r) ?? r
    }

    /// Two-letter chip for the listening plate: "EN".
    var shortCode: String { (locale.language.languageCode?.identifier ?? id).prefix(2).uppercased() }

    var isInstalled: Bool { state == .installed }
}

/// The language list, built from the system each time it's read (never hard-coded), and
/// speech-model downloads.
@MainActor
final class DictationLanguages: ObservableObject {
    @Published private(set) var all: [DictationLanguage] = []
    @Published private(set) var isLoading = false
    /// Can models be downloaded from here (SpeechAnalyzer), or only in System Settings (legacy)?
    let canDownload: Bool

    private var downloads: [String: Task<Void, Never>] = [:]

    init() {
        canDownload = SpeechEngineKind.current == .analyzer
    }

    static func id(_ locale: Locale) -> String { locale.identifier(.bcp47) }

    func language(_ id: String) -> DictationLanguage? { all.first { $0.id == id } }

    var installedCount: Int { all.filter(\.isInstalled).count }

    /// Reads the supported and installed locales again.
    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        let (supported, installed) = await Self.read()
        let installedIds = Set(installed.map(Self.id))
        var seen = Set<String>()
        var list: [DictationLanguage] = []
        for locale in supported {
            let id = Self.id(locale)
            guard seen.insert(id).inserted else { continue }
            let state: DictationLanguage.State
            if case .downloading(let p)? = all.first(where: { $0.id == id })?.state, downloads[id] != nil {
                state = .downloading(p)
            } else {
                state = installedIds.contains(id) ? .installed : .available
            }
            list.append(DictationLanguage(id: id, locale: locale, state: state))
        }
        all = list.sorted { a, b in
            if a.isInstalled != b.isInstalled { return a.isInstalled }
            return (a.name, a.region) < (b.name, b.region)
        }
    }

    private static func read() async -> ([Locale], [Locale]) {
        if #available(macOS 26, *), SpeechEngineKind.current == .analyzer {
            return (await SpeechTranscriber.supportedLocales, await SpeechTranscriber.installedLocales)
        }
        let supported = Array(SFSpeechRecognizer.supportedLocales())
        let installed = supported.filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
        return (supported, installed)
    }

    /// The installed language matching `id`, or for an id that isn't supported, the closest
    /// supported one ("en" → "en-US").
    func resolve(_ id: String) -> DictationLanguage? {
        if let exact = language(id) { return exact }
        let code = Locale(identifier: id).language.languageCode
        return all.first { $0.locale.language.languageCode == code && $0.isInstalled }
            ?? all.first { $0.locale.language.languageCode == code }
    }

    /// Downloads and installs the speech model; `progress` is called on the main actor.
    /// Returns whether the language is installed afterwards.
    @discardableResult
    func download(_ id: String, progress: ((Double) -> Void)? = nil) async -> Bool {
        guard canDownload, let lang = language(id) else { return false }
        if lang.isInstalled { return true }
        if let running = downloads[id] {
            await running.value
            return language(id)?.isInstalled == true
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.install(lang.locale, id: id, progress: progress)
        }
        downloads[id] = task
        set(id, .downloading(0))
        await task.value
        downloads[id] = nil
        await refresh()
        return language(id)?.isInstalled == true
    }

    func cancelDownload(_ id: String) {
        downloads[id]?.cancel()
    }

    private func install(_ locale: Locale, id: String, progress: ((Double) -> Void)?) async {
        guard #available(macOS 26, *) else { return }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        do {
            _ = try? await AssetInventory.reserve(locale: locale)
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
            let observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { [weak self] p, _ in
                let fraction = p.fractionCompleted
                Task { @MainActor in
                    self?.set(id, .downloading(fraction))
                    progress?(fraction)
                }
            }
            defer { observation.invalidate() }
            try await withTaskCancellationHandler {
                try await request.downloadAndInstall()
            } onCancel: {
                request.progress.cancel()
            }
        } catch {
            NSLog("Bubblegum dictation: download of \(id) failed: \(error)")
        }
    }

    private func set(_ id: String, _ state: DictationLanguage.State) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].state = state
    }
}

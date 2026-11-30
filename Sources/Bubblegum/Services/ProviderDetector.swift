import Combine
import Foundation
import BubblegumCore

/// Detects Claude Code, Codex and Gemini CLI in the user's zsh environment (BUB-10). Runs on app
/// launch, when Settings opens and from Settings' Refresh button; off the main thread, one shell
/// per provider in parallel, each with a timeout.
@MainActor
final class ProviderDetector: ObservableObject {
    /// nil until the first detection finishes.
    @Published private(set) var statuses: [ProviderStatus]?
    @Published private(set) var isChecking = false
    @Published private(set) var lastChecked: Date?

    /// A login shell that sources a slow ~/.zshrc, plus `gemini --version` (Node), can take a few seconds.
    nonisolated static let timeout: TimeInterval = 10

    private var generation = 0

    func status(_ id: ProviderID) -> ProviderStatus? { statuses?.first { $0.id == id } }

    var installed: [ProviderStatus] { (statuses ?? []).filter(\.isInstalled) }
    var ready: [ProviderID] { ProviderRules.ready(statuses ?? []) }

    func refresh() {
        guard !isChecking else { return }
        #if DEBUG
        // Snapshot aid: BUBBLEGUM_FAKE_PROVIDERS="claude=ready,codex=notSignedIn,gemini=notInstalled".
        if let fake = ProcessInfo.processInfo.environment["BUBBLEGUM_FAKE_PROVIDERS"] {
            let states = Dictionary(fake.split(separator: ",").compactMap { pair -> (ProviderID, ProviderState)? in
                let kv = pair.split(separator: "=").map(String.init)
                guard kv.count == 2, let id = ProviderID(rawValue: kv[0]), let st = ProviderState(rawValue: kv[1]) else { return nil }
                return (id, st)
            }, uniquingKeysWith: { $1 })
            statuses = ProviderID.allCases.map { id in
                let st = states[id] ?? .notInstalled
                return st == .notInstalled ? ProviderStatus(id: id, state: st)
                    : ProviderStatus(id: id, path: "/opt/homebrew/bin/\(id.descriptor.executable)", version: "1.2.3", state: st)
            }
            lastChecked = Date()
            return
        }
        #endif
        isChecking = true
        generation += 1
        let gen = generation
        let previous = statuses
        Task.detached(priority: .utility) {
            let results = await withTaskGroup(of: (ProviderID, ProviderDetection.Result?).self) { group in
                for id in ProviderID.allCases {
                    group.addTask { (id, Self.run(ProviderDetection.script(for: id))) }
                }
                var out: [ProviderID: ProviderDetection.Result?] = [:]
                for await (id, r) in group { out[id] = r }
                return out
            }
            let statuses = ProviderID.allCases.map { id -> ProviderStatus in
                if let r = results[id] ?? nil { return r.status(for: id) }
                // Timed out or the shell failed: keep what we knew. Never block Claude over it.
                if let old = previous?.first(where: { $0.id == id }) { return old }
                return ProviderStatus(id: id, state: id == .claude ? .ready : .notInstalled)
            }
            await MainActor.run { [weak self] in
                guard let self, self.generation == gen else { return }
                self.statuses = statuses
                self.lastChecked = Date()
                self.isChecking = false
            }
        }
    }

    /// Runs the script in a login + interactive zsh. nil on failure or timeout.
    nonisolated private static func run(_ script: String) -> ProviderDetection.Result? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-l", "-i", "-c", script]
        var env = ProcessInfo.processInfo.environment
        for key in LaunchCommand.inheritedSessionMarkers { env.removeValue(forKey: key) }
        proc.environment = env
        proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }
        do { try proc.run() } catch { return nil }
        // Read while it runs so a chatty ~/.zshrc can't fill the pipe and stall the shell.
        var data = Data()
        let reader = DispatchQueue(label: "dev.bubblegum.provider-detect")
        let readDone = DispatchSemaphore(value: 0)
        reader.async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            kill(proc.processIdentifier, SIGKILL)
            return nil
        }
        guard readDone.wait(timeout: .now() + 2) == .success else { return nil }
        return ProviderDetection.parse(String(decoding: data, as: UTF8.self))
    }
}

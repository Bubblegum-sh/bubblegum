import AVFoundation
import Foundation
import Speech

/// BUB-34: one dictation run. Audio comes from the default microphone and is recognised on
/// this Mac; nothing leaves it.
@MainActor
protocol SpeechEngine: AnyObject {
    /// Starts listening. `onResult` gets volatile (still changing) and final text; `onLevel`
    /// the input level, 0…1; `onError` a failure after the start.
    func start(locale: Locale, contextualStrings: [String],
               onResult: @escaping @MainActor (String, Bool) -> Void,
               onLevel: @escaping @MainActor (Float) -> Void,
               onError: @escaping @MainActor (Error) -> Void) async throws
    /// Stops the microphone and waits for the last words to be finalised.
    func finish() async
    /// Stops at once, dropping anything not yet finalised.
    func cancel()
}

enum DictationError: LocalizedError {
    case noMicrophone
    case noAudioFormat
    case languageUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .noMicrophone: return "No microphone is available."
        case .noAudioFormat: return "The speech engine can't use this microphone's audio."
        case .languageUnavailable(let name): return "\(name) isn't available for on-device dictation."
        }
    }
}

enum SpeechEngineKind {
    case analyzer, legacy

    static var current: SpeechEngineKind {
        if #available(macOS 26, *), SpeechTranscriber.isAvailable { return .analyzer }
        return .legacy
    }

    var displayName: String {
        switch self {
        case .analyzer: return "SpeechAnalyzer"
        case .legacy: return "SFSpeechRecognizer"
        }
    }

    @MainActor
    func make() -> SpeechEngine {
        if #available(macOS 26, *), self == .analyzer { return AnalyzerEngine() }
        return LegacyEngine()
    }
}

/// Microphone input through AVAudioEngine, converted to the format the recogniser wants.
final class AudioCapture {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?

    /// `onBuffer` and `onLevel` are called on the audio thread.
    func start(convertTo target: AVAudioFormat?, onBuffer: @escaping (AVAudioPCMBuffer) -> Void,
               onLevel: @escaping (Float) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationError.noMicrophone }
        if let target, target != format {
            converter = AVAudioConverter(from: format, to: target)
            converter?.primeMethod = .none
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            onLevel(Self.level(buffer))
            guard let self else { return }
            if let converter = self.converter, let target {
                if let converted = Self.convert(buffer, with: converter, to: target) { onBuffer(converted) }
            } else {
                onBuffer(buffer)
            }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if fed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, out.frameLength > 0 else { return nil }
        return out
    }

    /// RMS of the first channel mapped to 0…1 (about −50…0 dBFS).
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let rms = (sum / Float(n)).squareRoot()
        let db = 20 * log10(max(rms, 1e-6))
        return min(max((db + 50) / 50, 0), 1)
    }
}

/// macOS 26+: SpeechAnalyzer with a SpeechTranscriber module.
@available(macOS 26, *)
@MainActor
final class AnalyzerEngine: SpeechEngine {
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private let audio = AudioCapture()

    func start(locale: Locale, contextualStrings: [String],
               onResult: @escaping @MainActor (String, Bool) -> Void,
               onLevel: @escaping @MainActor (Float) -> Void,
               onError: @escaping @MainActor (Error) -> Void) async throws {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        if !contextualStrings.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = contextualStrings
            try? await analyzer.setContext(context)
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw DictationError.noAudioFormat
        }
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    onResult(String(result.text.characters), result.isFinal)
                }
            } catch is CancellationError {
            } catch {
                onError(error)
            }
        }
        try audio.start(convertTo: format, onBuffer: { buffer in
            continuation.yield(AnalyzerInput(buffer: buffer))
        }, onLevel: { level in
            Task { @MainActor in onLevel(level) }
        })
        try await analyzer.start(inputSequence: stream)
    }

    func finish() async {
        audio.stop()
        input?.finish()
        input = nil
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        analyzer = nil
    }

    func cancel() {
        audio.stop()
        input?.finish()
        input = nil
        resultsTask?.cancel()
        let analyzer = self.analyzer
        self.analyzer = nil
        Task { await analyzer?.cancelAndFinishNow() }
    }
}

/// macOS 14–15: SFSpeechRecognizer, on device only.
@MainActor
final class LegacyEngine: SpeechEngine {
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finished: CheckedContinuation<Void, Never>?
    private var done = false
    private let audio = AudioCapture()

    func start(locale: Locale, contextualStrings: [String],
               onResult: @escaping @MainActor (String, Bool) -> Void,
               onLevel: @escaping @MainActor (Float) -> Void,
               onError: @escaping @MainActor (Error) -> Void) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw DictationError.languageUnavailable(locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier)
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = contextualStrings
        self.request = request

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            Task { @MainActor in
                if let text { onResult(text, isFinal) }
                if isFinal || error != nil { self?.resumeFinished() }
                if let error, !isFinal, self?.request != nil { onError(error) }
            }
        }
        try audio.start(convertTo: nil, onBuffer: { buffer in
            request.append(buffer)
        }, onLevel: { level in
            Task { @MainActor in onLevel(level) }
        })
    }

    func finish() async {
        audio.stop()
        guard let request else { return }
        request.endAudio()
        if !done {
            await withCheckedContinuation { c in
                finished = c
                // A recogniser that never reports a final result must not hang Insert.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.resumeFinished() }
            }
        }
        self.request = nil
        task = nil
    }

    func cancel() {
        audio.stop()
        request = nil
        task?.cancel()
        task = nil
        resumeFinished()
    }

    private func resumeFinished() {
        done = true
        finished?.resume()
        finished = nil
    }
}

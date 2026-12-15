import AVFoundation
import FreefallCore
import Speech

/// Push-to-talk speech to text with Apple's recognizer, for people without a
/// cloud transcriber key, e.g. local models only. It runs on the Mac when the
/// language is installed for offline dictation; otherwise, unless `offlineOnly`,
/// Apple's speech service does it (no key needed). Apple's recognizer needs the
/// language up front: the voice language from Settings, else the Mac's language.
public final class LocalTranscriber {
    public enum Failure: Error, Equatable {
        case notAuthorized, unsupportedLanguage(String), nothingHeard
    }

    let recognizer: SFSpeechRecognizer?
    var request: SFSpeechAudioBufferRecognitionRequest?
    var task: SFSpeechRecognitionTask?
    var done: ((Result<String, Failure>) -> Void)?
    var latest = ""
    var early: Result<String, Failure>?  // finished before end() was called

    let offlineOnly: Bool
    /// True when this session runs on the Mac (false: Apple's speech service).
    public private(set) var onDevice = true
    /// Called on the main queue with interim transcription text as the user speaks.
    public var onPartial: ((String) -> Void)?

    public init(localeID: String?, offlineOnly: Bool = false) {
        self.offlineOnly = offlineOnly
        let id = (localeID?.isEmpty == false ? localeID : nil) ?? Locale.preferredLanguages.first ?? "en-US"
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: id)) ?? SFSpeechRecognizer()
    }

    /// Locales the recognizer supports (offline or through Apple's service), for the Settings picker.
    public static func supportedLocales() -> [Locale] {
        SFSpeechRecognizer.supportedLocales()
            .sorted { ($0.localizedString(forIdentifier: $0.identifier) ?? $0.identifier)
                < ($1.localizedString(forIdentifier: $1.identifier) ?? $1.identifier) }
    }

    public static func authorize(_ then: @escaping (Bool) -> Void) {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: then(true)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { s in DispatchQueue.main.async { then(s == .authorized) } }
        default: then(false)
        }
    }

    /// Whether the chosen language runs offline on this Mac.
    public var languageIsOffline: Bool { recognizer?.supportsOnDeviceRecognition == true }

    /// Begin a session. Fails at once if the language is not available
    /// (offline-only and not installed for dictation, or the service is unreachable).
    public func start() throws {
        guard let recognizer else { throw Failure.unsupportedLanguage("?") }
        onDevice = recognizer.supportsOnDeviceRecognition
        guard onDevice || (!offlineOnly && recognizer.isAvailable) else {
            throw Failure.unsupportedLanguage(recognizer.locale.identifier)
        }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = onDevice
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        request = r
        latest = ""
        early = nil
        task = recognizer.recognitionTask(with: r) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                self.latest = text
                if !text.isEmpty {
                    let cb = self.onPartial
                    DispatchQueue.main.async { cb?(text) }
                }
                if result.isFinal { self.finish(.success(text)) }
            } else if error != nil {
                self.finish(self.latest.isEmpty ? .failure(.nothingHeard) : .success(self.latest))
            }
        }
    }

    /// One chunk of little-endian PCM16 at 24 kHz mono (what MicStreamer emits).
    public func append(_ chunk: Data) {
        guard let request, let buf = Self.buffer(chunk) else { return }
        request.append(buf)
    }

    /// Stop listening; `then` gets the transcript once (on the main queue).
    public func end(_ then: @escaping (Result<String, Failure>) -> Void) {
        done = then
        if let early { self.early = nil; finish(early); return }
        request?.endAudio()
        // The recognizer normally answers within a second; don't wait forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
            guard self.done != nil else { return }
            self.task?.cancel()
            self.finish(self.latest.isEmpty ? .failure(.nothingHeard) : .success(self.latest))
        }
    }

    func finish(_ r: Result<String, Failure>) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard let done = self.done else { self.early = r; return }
            self.done = nil
            self.request = nil
            self.task = nil
            if case .success(let text) = r, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                done(.failure(.nothingHeard))
            } else {
                done(r)
            }
        }
    }

    static func buffer(_ chunk: Data) -> AVAudioPCMBuffer? {
        let fmt = PCMConverter.outputFormat
        let frames = AVAudioFrameCount(chunk.count / 2)
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames) else { return nil }
        buf.frameLength = frames
        chunk.withUnsafeBytes { raw in
            guard let dst = buf.int16ChannelData?[0] else { return }
            for i in 0..<Int(frames) { dst[i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) }
        }
        return buf
    }
}

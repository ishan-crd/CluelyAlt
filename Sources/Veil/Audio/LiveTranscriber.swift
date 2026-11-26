import AVFoundation
import Speech

enum Speaker: String, Codable { case me, them }

/// Streams PCM buffers from one audio source into Apple's on-device SpeechAnalyzer.
/// One instance per source so the transcript can be attributed to "me" (mic) or "them" (system audio).
final class LiveTranscriber: @unchecked Sendable {
    let speaker: Speaker
    var onText: (@Sendable (_ text: String, _ isFinal: Bool) -> Void)?
    /// Fired when the speaker has been silent long enough that the utterance is over.
    var onUtteranceEnd: (@Sendable () -> Void)?

    // Voice-activity endpointing: finalize the transcript as soon as the speaker pauses,
    // instead of waiting for the recognizer to decide on its own.
    private var lastVoice = Date.distantPast
    private var speechPending = false
    private let silenceToEnd: TimeInterval = 0.8
    var voiceThreshold: Float = 0.06

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private let lock = NSLock()

    init(speaker: Speaker) { self.speaker = speaker }

    /// Downloads the language model if needed and starts the analyzer.
    func start(localeID: String, vocabulary: [String]) async throws {
        let requested = Locale(identifier: localeID)
        var locale = Locale(identifier: "en-US")
        if let l = await SpeechTranscriber.supportedLocale(equivalentTo: requested) { locale = l }
        else if let l = await SpeechTranscriber.supportedLocale(equivalentTo: locale) { locale = l }

        let transcriber = SpeechTranscriber(locale: locale,
                                            transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults],
                                            attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)

        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = Array(vocabulary.prefix(300))
            try? await analyzer.setContext(context)
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(256))
        lock.withLock {
            self.targetFormat = format
            self.continuation = continuation
            self.converter = nil
        }
        self.transcriber = transcriber
        self.analyzer = analyzer

        resultsTask = Task { [weak self, speaker] in
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    self?.onText?(text, result.isFinal)
                }
            } catch {
                NSLog("Veil transcriber(\(speaker.rawValue)) ended: \(error.localizedDescription)")
            }
        }
        try await analyzer.start(inputSequence: stream)
    }

    func stop() async {
        lock.withLock {
            continuation?.finish()
            continuation = nil
        }
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        resultsTask?.cancel()
        resultsTask = nil
        analyzer = nil
        transcriber = nil
    }

    /// Called from audio threads. Converts to the analyzer's preferred format and enqueues.
    func feed(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let continuation, let target = targetFormat else { return }
        guard let converted = convert(buffer, to: target) else { return }
        continuation.yield(AnalyzerInput(buffer: converted))

        let now = Date()
        if AudioLevel.rms(buffer) > voiceThreshold {
            lastVoice = now
            speechPending = true
        } else if speechPending && now.timeIntervalSince(lastVoice) > silenceToEnd {
            speechPending = false
            flushAsync(notify: true)
        }
    }

    /// Forces the recognizer to turn everything heard so far into final results.
    func flush() async {
        try? await analyzer?.finalize(through: nil)
    }

    private func flushAsync(notify: Bool) {
        Task { [weak self] in
            await self?.flush()
            if notify { self?.onUtteranceEnd?() }
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer, to target: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == target { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return (error == nil && out.frameLength > 0) ? out : nil
    }
}

enum AudioLevel {
    /// Fast RMS of the first channel, mapped to 0...1 for the waveform indicator.
    static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        var i = 0
        while i < n { let s = data[i]; sum += s * s; i += 4 }
        let rms = sqrt(sum / Float(max(1, n / 4)))
        return min(1, rms * 8)
    }
}

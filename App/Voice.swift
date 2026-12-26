import AVFoundation
import Speech
import SwiftUI

/// Asking out loud. It listens until you stop, and what you said is your question.
@Observable final class Voice {
    private(set) var on = false
    private(set) var heard = ""
    private(set) var level: Float = 0
    private(set) var live = false      // the microphone is really on
    var problem: String?

    @ObservationIgnored var said: (String) -> Void = { _ in }
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var enough = false

    func start() {
        guard !on else { return }
        on = true; heard = ""; problem = nil; enough = false
        listening = Task {
            do {
                guard await AVAudioApplication.requestRecordPermission() else { throw BrainError("To talk, let Folio use the microphone in the iPhone’s Settings.") }
                let words = try await transcribe()
                guard !Task.isCancelled else { return }
                stop()
                if !words.isEmpty { said(words) }
            } catch { if !Task.isCancelled { stop(); if !(error is CancellationError) { problem = error.localizedDescription } } }
        }
    }
    /// That's all you wanted to say.
    func finish() { if heard.isEmpty { stop() } else { enough = true } }
    func stop() {
        guard on else { return }
        listening?.cancel(); listening = nil
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
        on = false; live = false; level = 0
        // Whatever else was playing has the speaker back.
        Task { try? await Task.sleep(for: .milliseconds(400)); if !on { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
    }

    private func transcribe() async throws -> String {
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothHFP, .duckOthers])
        try AVAudioSession.sharedInstance().setActive(true)
        let ear = try await Self.ear()
        try await AssetInventory.assetInstallationRequest(supporting: [ear])?.downloadAndInstall()
        let analyzer = SpeechAnalyzer(modules: [ear])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [ear]) else { throw BrainError("The microphone isn't ready. Try again.") }
        // You may have changed your mind while it was getting ready.
        try Task.checkCancellation()
        let (audio, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let engine = AVAudioEngine()
        self.engine = engine
        try Self.tap(engine.inputNode, to: format, feed: feed) { [weak self] level in Task { @MainActor in self?.level = level } }
        engine.prepare(); try engine.start()
        try await analyzer.start(inputSequence: audio)
        try Task.checkCancellation()
        live = true

        var settled = "", last = Date.now
        func hear(_ text: AttributedString, _ final: Bool) {
            let piece = String(text.characters)
            if final { settled += piece; heard = settled } else { heard = settled + piece }
            last = .now
        }
        let results = Task {
            if let ear = ear as? SpeechTranscriber { for try await r in ear.results { hear(r.text, r.isFinal) } }
            if let ear = ear as? DictationTranscriber { for try await r in ear.results { hear(r.text, r.isFinal) } }
        }
        defer { results.cancel(); feed.finish(); Task { await analyzer.cancelAndFinishNow() } }
        let began = Date.now
        // You're done when you've said something and then paused.
        while !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(100))
            if enough || !heard.trimmingCharacters(in: .whitespaces).isEmpty && Date.now.timeIntervalSince(last) > 1.5 { break }
            if heard.isEmpty, Date.now.timeIntervalSince(began) > 15 { break }
        }
        try Task.checkCancellation()
        return heard.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The newest on-device recogniser that speaks your language, in whichever region's version of it there is.
    private static func ear() async throws -> any SpeechModule {
        let mine = [Locale.current] + Locale.preferredLanguages.map(Locale.init(identifier:))
        func pick(_ all: [Locale]) -> Locale? {
            for l in mine { if let same = all.first(where: { $0.identifier(.bcp47) == l.identifier(.bcp47) }) { return same } }
            for l in mine { if let near = all.filter({ $0.language.languageCode == l.language.languageCode }).max(by: { a, _ in a.region != .unitedStates }) { return near } }
            return nil
        }
        if let l = pick(await SpeechTranscriber.supportedLocales) { return SpeechTranscriber(locale: l, preset: .progressiveTranscription) }
        if let l = pick(await DictationTranscriber.supportedLocales) { return DictationTranscriber(locale: l, preset: .progressiveLongDictation) }
        throw BrainError("Speech recognition isn't available on this iPhone.")
    }

    nonisolated private static func tap(_ node: AVAudioInputNode, to format: AVAudioFormat, feed: AsyncStream<AnalyzerInput>.Continuation, level: @escaping @Sendable (Float) -> Void) throws {
        let natural = node.outputFormat(forBus: 0)
        guard natural.sampleRate > 0, let converter = AVAudioConverter(from: natural, to: format) else { throw BrainError("No microphone was found.") }
        node.installTap(onBus: 0, bufferSize: 2048, format: natural) { buffer, _ in
            if let d = buffer.floatChannelData?[0] {
                var sum: Float = 0
                for i in 0..<Int(buffer.frameLength) { sum += d[i] * d[i] }
                level(min(1, (sum / Float(max(1, buffer.frameLength))).squareRoot() * 9))
            }
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / natural.sampleRate) + 32) else { return }
            nonisolated(unsafe) var given = false
            nonisolated(unsafe) let source = buffer
            converter.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true; status.pointee = .haveData; return source
            }
            if out.frameLength > 0 { feed.yield(AnalyzerInput(buffer: out)) }
        }
    }
}

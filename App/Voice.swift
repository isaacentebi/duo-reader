import AVFoundation
import MediaPlayer
import Speech
import SwiftUI

/// The voices this iPhone can read with, best first. Yours, once you've chosen one.
enum Speakers {
    /// Lets whatever else was playing have the speaker back, a moment after we've gone quiet.
    static func rest(_ still: @escaping () -> Bool) {
        Task { try? await Task.sleep(for: .milliseconds(400)); if still() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } }
    }
    static func good(for language: String) -> [AVSpeechSynthesisVoice] {
        let home = Locale.current.identifier(.bcp47), usual = AVSpeechSynthesisVoice(language: language.count > 2 ? language : home.hasPrefix(language) ? home : language)?.identifier
        // Leaves out the joke voices and the robots, and keeps only the best recording of each person.
        let all = AVSpeechSynthesisVoice.speechVoices().filter { v in
            v.language.hasPrefix(language.prefix(2)) && v.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice]) && !v.identifier.contains("eloquence") && !v.identifier.contains("speech.synthesis")
        }
        func rank(_ v: AVSpeechSynthesisVoice) -> (Int, Int, Int) { (v.quality.rawValue, v.identifier == usual ? 1 : 0, v.language == home ? 1 : 0) }
        let sorted = all.sorted { a, b in rank(a) == rank(b) ? a.name < b.name : rank(a) > rank(b) }
        var seen = Set<String>()
        let each = sorted.filter { seen.insert(person($0) + $0.language).inserted }
        // Once a really good voice is installed, the plain ones aren't worth offering.
        let fine = each.filter { $0.quality != .default }
        return fine.isEmpty ? each : fine
    }
    static func person(_ v: AVSpeechSynthesisVoice) -> String { v.name.replacing(/\s*\(.*\)/, with: "") }
    private static func key(_ language: String) -> String { "voice." + language.prefix(2) }
    static func pick(for language: String) -> AVSpeechSynthesisVoice? {
        UserDefaults.standard.string(forKey: key(language)).flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? good(for: language).first ?? AVSpeechSynthesisVoice(language: language)
    }
    static func choose(_ v: AVSpeechSynthesisVoice) { UserDefaults.standard.set(v.identifier, forKey: key(v.language)) }
}

/// Lets you hear a voice before you choose it, reading a first line worth hearing.
@Observable final class Audition: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var speaking = false
    private(set) var level: Float = 0
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    override init() { super.init(); speaker.delegate = self }
    func hear(_ v: AVSpeechSynthesisVoice) {
        hush()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        let u = AVSpeechUtterance(string: [
            "en": "Call me Ishmael. Some years ago, never mind how long precisely, I thought I would sail about a little and see the watery part of the world.",
            "es": "En un lugar de la Mancha, de cuyo nombre no quiero acordarme, no ha mucho tiempo que vivía un hidalgo.",
            "fr": "Longtemps, je me suis couché de bonne heure.", "de": "Jemand musste Josef K. verleumdet haben.", "it": "Nel mezzo del cammin di nostra vita mi ritrovai per una selva oscura.",
        ][String(v.language.prefix(2))] ?? Speakers.person(v))
        u.voice = v
        speaking = true
        speaker.speak(u)
    }
    func hush() { if speaker.isSpeaking { speaker.stopSpeaking(at: .immediate) }; speaking = false; level = 0 }
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) { Task { @MainActor in speaking = false; level = 0 } }
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, willSpeakRangeOfSpeechString _: NSRange, utterance _: AVSpeechUtterance) { Task { @MainActor in level = level > 0.6 ? 0.45 : 0.85 } }
}

/// Talking with the book: it listens until you stop, answers out loud, then listens again.
@Observable final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    enum Mode { case off, listening, thinking, speaking }
    private(set) var mode = Mode.off { didSet { if mode == .off, oldValue != .off { Speakers.rest { [weak self] in self?.mode == .off } } } }
    private(set) var heard = ""
    private(set) var level: Float = 0
    private(set) var live = false      // the microphone is really on
    var problem: String?

    @ObservationIgnored var said: (String) -> Void = { _ in }
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var pending = ""
    @ObservationIgnored private var open = false
    @ObservationIgnored private var queued = 0

    override init() { super.init(); speaker.delegate = self }

    func start() {
        guard mode == .off else { return }
        Task {
            problem = nil
            guard await AVAudioApplication.requestRecordPermission() else { problem = "To talk, let Folio use the microphone in the iPhone’s Settings."; return }
            listen()
        }
    }
    func stop() { hush(); listening?.cancel(); listening = nil; quiet(); mode = .off; heard = "" }
    /// Something went wrong with the answer. The page says what; the voice bows out.
    func fail() { if mode != .off { stop() } }

    /// Tapping while it talks interrupts it and gives you the floor.
    func interrupt() { hush(); if mode != .off { listen() } }

    private func quiet() { engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil; level = 0; live = false }

    private func listen() {
        listening?.cancel(); quiet()
        mode = .listening; heard = ""
        listening = Task {
            do {
                let words = try await transcribe()
                guard !Task.isCancelled else { return }
                quiet()
                if words.isEmpty { mode = .off } else { mode = .thinking; said(words) }
            } catch is CancellationError {} catch { if !Task.isCancelled { quiet(); mode = .off; problem = error.localizedDescription } }
        }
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
            if !heard.trimmingCharacters(in: .whitespaces).isEmpty, Date.now.timeIntervalSince(last) > 1.5 { break }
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

    // Speaking, sentence by sentence as the answer arrives.

    func begin() { pending = ""; open = true; queued = 0 }
    func feed(_ piece: String) {
        guard open else { return }          // you've interrupted; the rest is only written
        pending += piece
        while let end = pending.firstMatch(of: /[.!?…]["”’)]?\s+|\n+/)?.range.upperBound {
            speak(String(pending[..<end])); pending = String(pending[end...])
        }
    }
    func finish() { guard open else { return }; speak(pending); pending = ""; open = false; if queued == 0 { done() } }
    func hush() { open = false; pending = ""; queued = 0; level = 0; speaker.stopSpeaking(at: .immediate) }

    private func speak(_ s: String) {
        heard = ""
        let clean = s.replacing(/[*_`#>]+/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let u = AVSpeechUtterance(string: clean)
        u.voice = Speakers.pick(for: Locale.current.identifier(.bcp47))
        u.rate = 0.52
        queued += 1
        if mode != .off { mode = .speaking }
        speaker.speak(u)
    }
    private func done() { if mode != .off { listen() } }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) {
        Task { @MainActor in queued = max(0, queued - 1); if queued == 0 { level = 0; if !open { done() } } }
    }
    /// Each word gives the line of ink a push.
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, willSpeakRangeOfSpeechString _: NSRange, utterance _: AVSpeechUtterance) {
        Task { @MainActor in if mode == .speaking { level = level > 0.6 ? 0.45 : 0.85 } }
    }
}

/// Reads the book to you, following along on the page.
@Observable final class Narrator: NSObject, AVSpeechSynthesizerDelegate {
    private unowned let reader: Reader
    private(set) var on = false
    private(set) var paused = false
    var speed = UserDefaults.standard.object(forKey: "speed") as? Double ?? 1.0 { didSet { UserDefaults.standard.set(speed, forKey: "speed"); if on, !paused { restart() } } }
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    @ObservationIgnored private var line: [(Int, Sentence)] = []
    @ObservationIgnored private var at = 0

    init(_ reader: Reader) { self.reader = reader; super.init(); speaker.delegate = self }

    func toggle() { on ? (paused ? resume() : pause()) : start() }

    private func start() {
        on = true; paused = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        controls()
        Task { [reader] in
            await reader.known()
            let place = reader.item.place
            line = reader.sentences(place.section, from: place.offset).map { (place.section, $0) }
            at = 0
            speak()
        }
    }
    func stop() {
        guard on else { return }
        on = false; line = []; speaker.stopSpeaking(at: .immediate)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        for command in Self.buttons { command.removeTarget(nil) }
        Speakers.rest { [weak self] in self?.on != true }
        Task { [reader] in await reader.pages.say(reader.item.place.section, nil) }
    }
    private func pause() { paused = true; speaker.pauseSpeaking(at: .word) }
    private func resume() { paused = false; if !speaker.continueSpeaking() { restart() } }
    private func restart() { speaker.stopSpeaking(at: .immediate); speak() }

    private func speak() {
        guard on else { return }
        guard at < line.count else { return nextSection() }
        let (section, sentence) = line[at]
        Task { [reader] in await reader.pages.say(section, sentence) }
        let u = AVSpeechUtterance(string: sentence.text)
        u.voice = Speakers.pick(for: reader.item.language)
        u.rate = Float(0.5 * (0.6 + 0.4 * speed))
        u.postUtteranceDelay = 0.12
        speaker.speak(u)
    }
    /// The words come from the book's text, not the page, so it reads on with the phone locked.
    private func nextSection() {
        let done = line.last?.0 ?? reader.item.place.section
        guard let next = reader.text.indices.first(where: { $0 > done && !reader.sentences($0, from: 0).isEmpty }) else { return stop() }
        line = reader.sentences(next, from: 0).map { (next, $0) }
        at = 0
        speak()
    }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) {
        Task { @MainActor in guard on else { return }; at += 1; speak() }
    }

    private static var buttons: [MPRemoteCommand] { let c = MPRemoteCommandCenter.shared(); return [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand] }
    private func controls() {
        for command in Self.buttons {
            command.removeTarget(nil)
            command.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: reader.item.title, MPMediaItemPropertyArtist: reader.item.byline]
    }
}

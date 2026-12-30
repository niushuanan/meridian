import AVFoundation
import Foundation
import Speech

@MainActor final class VoiceController {
    private var prepared: VoiceRecording?
    private var active: VoiceRecording?
    private var opening: Task<Void, Error>?
    private var finishing: Task<VoiceDraft?, Error>?

    func warmUp() {
        guard prepared == nil, active == nil else { return }
        let next = VoiceRecording()
        prepared = next
        Task { await next.warmUp() }
    }

    func start(contextualStrings: Task<[String], Never>, onSpeech: @escaping @Sendable () async -> Void,
               onPartial: @escaping @MainActor (String) -> Void,
               onLevel: @escaping @MainActor (Double) -> Void) -> Task<Void, Error> {
        cancel()
        let take = prepared ?? VoiceRecording()
        prepared = nil
        active = take
        // Start the device concurrently with AppKit constructing the first HUD.
        let start = Task.detached(priority: .userInitiated) { [weak self] in
            try Task.checkCancellation()
            let granted = await VoiceAccess.microphone()
            try Task.checkCancellation()
            guard granted else { throw VoiceError.microphone }
            try await take.open(contextualStrings: contextualStrings, onSpeech: onSpeech) { [weak self, weak take] text in
                if let take, self?.active === take { onPartial(text) }
            } onLevel: { [weak self, weak take] level in
                if let take, self?.active === take { onLevel(level) }
            }
        }
        opening = start
        return start
    }

    func stop() async throws -> VoiceDraft? {
        if let finishing { return try await finishing.value }
        guard let active, let opening else { throw CancellationError() }
        let end = Task {
            try await opening.value
            try Task.checkCancellation()
            return try await active.finish()
        }
        finishing = end
        defer {
            if self.active === active {
                self.active = nil
                self.opening = nil
                finishing = nil
            }
        }
        return try await end.value
    }

    func cancel() {
        opening?.cancel()
        finishing?.cancel()
        if let active { Task { await active.cancel() } }
        active = nil
        opening = nil
        finishing = nil
    }
}

private enum VoiceAccess {
    static func microphone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else { return false }
            return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    static func speech() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else { return false }
            return await withCheckedContinuation { reply in
                SFSpeechRecognizer.requestAuthorization { reply.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}

// One take per actor. Device shutdown, sample conversion and recognition never block the UI.
private actor VoiceRecording {
    private let samples = VoiceSamples()
    private let preRoll = AudioCaptureRing()
    private var input: AudioCapture?
    private var resampler: VoiceResampler?
    private var polling: Task<Void, Never>?
    private var setup: Task<Void, Never>?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var transcript = VoiceTranscript()
    private var terms: [String]?
    private var partial: (@MainActor (String) -> Void)?
    private var speechBegan: Int?
    private var cancelled = false
    private var ended = false
    private var issue: Error?

    func warmUp() {
        if recognizer == nil, SFSpeechRecognizer.authorizationStatus() == .authorized {
            recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
        }
    }

    func open(contextualStrings: Task<[String], Never>, onSpeech: @escaping @Sendable () async -> Void,
              onPartial: @escaping @MainActor (String) -> Void,
              onLevel: @escaping @MainActor (Double) -> Void) throws {
        guard !cancelled else { throw CancellationError() }
        let device = try AudioCapture()
        resampler = try VoiceResampler(rate: device.rate)
        input = device
        partial = onPartial
        polling = Task { [weak self] in
            let clock = ContinuousClock()
            var primed = false
            while !Task.isCancelled {
                let next = clock.now + .nanoseconds(16_666_667)
                guard let level = await self?.poll() else { return }
                if !primed, level.heard {
                    primed = true
                    Task { await onSpeech() }
                }
                await onLevel(level.value)
                try? await clock.sleep(until: next)
            }
        }
        setup = Task { [weak self] in
            guard !Task.isCancelled, await VoiceAccess.speech() else { return }
            let words = await contextualStrings.value
            guard !Task.isCancelled else { return }
            await self?.prepare(words)
        }
    }

    private func prepare(_ words: [String]) {
        warmUp()
        terms = Array(words.prefix(40))
    }

    private func poll() -> (value: Double, heard: Bool)? {
        guard let input, let resampler else { return nil }
        do {
            try input.check()
            try resampler.drain(input.samples) { buffer in
                try samples.append(buffer)
                if speechBegan == nil, samples.meter.voiced > 0 { speechBegan = samples.meter.frames }
                if let request {
                    request.append(buffer)
                } else if !ended {
                    preRoll.remember(buffer.floatChannelData![0], count: Int(buffer.frameLength))
                }
            }
            if !ended, request == nil, let terms, samples.meter.heardSpeech {
                beginSpeech(terms, format: resampler.format)
            }
            return (samples.meter.level, samples.meter.heardSpeech)
        } catch {
            issue = error
            self.input = nil
            return nil
        }
    }

    private func beginSpeech(_ words: [String], format: AVAudioFormat) {
        terms = nil
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition,
              let lead = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000) else { return }
        let stream = SFSpeechAudioBufferRecognitionRequest()
        stream.requiresOnDeviceRecognition = true
        stream.addsPunctuation = true
        stream.shouldReportPartialResults = true
        stream.taskHint = .dictation
        stream.contextualStrings = words
        request = stream
        recognition = recognizer.recognitionTask(with: stream) { @Sendable [weak self] result, error in
            let best = result?.bestTranscription
            let text = best?.formattedString ?? ""
            let scores = best?.segments ?? []
            let confidence = scores.reduce(0.0) { $0 + Double($1.confidence) } / Double(max(scores.count, 1))
            let final = result?.isFinal == true
            let failed = error != nil
            Task { await self?.receive(text, confidence: confidence, final: final, failed: failed) }
        }
        if let speechBegan, samples.meter.frames - speechBegan >= 25 {
            // A slow vocabulary lookup outlasted the pre-roll. Keep the original first words in WAV.
            transcript.failed = true
        }
        lead.frameLength = UInt32(preRoll.read(into: lead.floatChannelData![0], limit: 8_000))
        stream.append(lead)
    }

    private func receive(_ text: String, confidence: Double, final: Bool, failed: Bool) async {
        guard !cancelled, !ended else { return }
        ended = final || failed
        if failed || (final && input != nil) { transcript.failed = true }
        if ended { request = nil }
        if transcript.accept(text, confidence: confidence, final: final) { await partial?(transcript.text) }
    }

    func finish() async throws -> VoiceDraft? {
        defer { cancel() }
        let release = ContinuousClock.now
        while !cancelled, issue == nil, release.duration(to: .now) < .milliseconds(350) {
            if samples.meter.quiet >= 8, release.duration(to: .now) >= .milliseconds(150) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        polling?.cancel()
        setup?.cancel()
        _ = poll()
        if let issue { throw issue }
        guard !cancelled else { throw CancellationError() }
        request?.endAudio()
        input = nil
        let deadline = ContinuousClock.now + .milliseconds(240)
        while !cancelled, !ended, request != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard !cancelled else { throw CancellationError() }
        return try samples.draft(transcript)
    }

    func cancel() {
        cancelled = true
        polling?.cancel()
        setup?.cancel()
        recognition?.cancel()
        request = nil
        recognition = nil
        recognizer = nil
        partial = nil
        input = nil
        resampler = nil
    }
}

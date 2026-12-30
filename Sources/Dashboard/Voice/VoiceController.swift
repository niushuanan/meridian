import AVFoundation
import Foundation
import Speech
import WorkbenchCore

@MainActor final class VoiceController {
    private var active: VoiceRecording?
    private var opening: Task<Void, Error>?
    private var finishing: Task<VoiceAudio?, Error>?

    func start(onSpeech: @escaping @Sendable () async -> Void,
               onLevel: @escaping @MainActor (Double, Double) -> Void) -> Task<Void, Error> {
        cancel()
        let take = VoiceRecording()
        active = take
        let start = Task.detached(priority: .userInitiated) { [weak self] in
            try Task.checkCancellation()
            let granted = await VoiceAccess.microphone()
            try Task.checkCancellation()
            guard granted else { throw VoiceError.microphone }
            try await take.open(onSpeech: onSpeech) { [weak self, weak take] level, duration in
                if let take, self?.active === take { onLevel(level, duration) }
            }
        }
        opening = start
        return start
    }

    func stop() async throws -> VoiceAudio? {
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

    // Request speech permission only if online dictation failed. Intermediate hypotheses stay private.
    static func offline(_ audio: VoiceAudio, words: [String]) async -> String {
        guard !Task.isCancelled, await VoiceAccess.speech(), !Task.isCancelled,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { return "" }
        do {
            let file = try VoiceFile(audio.format)
            defer { file.remove() }
            try audio.data.write(to: file.url)
            let request = SFSpeechURLRecognitionRequest(url: file.url)
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            request.addsPunctuation = true
            request.taskHint = .dictation
            request.contextualStrings = Array(words.prefix(100))
            let (stream, reply) = AsyncStream<String>.makeStream()
            let recognition = recognizer.recognitionTask(with: request) { @Sendable result, error in
                if let result, result.isFinal {
                    reply.yield(result.bestTranscription.formattedString)
                    reply.finish()
                } else if error != nil { reply.finish() }
            }
            let timeout = Task {
                try await Task.sleep(for: .seconds(20))
                reply.finish()
            }
            defer { timeout.cancel(); recognition.cancel() }
            for await text in stream { return TranscriptSanitizer.clean(text) }
        } catch { NSLog("无法读取本次录音进行离线转写。") }
        return ""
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

// Device shutdown, sample conversion and AAC encoding run off the UI thread.
private actor VoiceRecording {
    private let samples = VoiceSamples()
    private var input: AudioCapture?
    private var resampler: VoiceResampler?
    private var polling: Task<Void, Never>?
    private var cancelled = false
    private var issue: Error?

    func open(onSpeech: @escaping @Sendable () async -> Void,
              onLevel: @escaping @MainActor (Double, Double) -> Void) throws {
        guard !cancelled else { throw CancellationError() }
        let device = try AudioCapture()
        resampler = try VoiceResampler(rate: device.rate)
        input = device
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
                await onLevel(level.value, level.duration)
                try? await clock.sleep(until: next)
            }
        }
    }

    private func poll() -> (value: Double, duration: Double, heard: Bool)? {
        guard let input, let resampler else { return nil }
        do {
            try input.check()
            try resampler.drain(input.samples, receive: samples.append)
            return (samples.meter.level, samples.duration, samples.meter.heardSpeech)
        } catch {
            issue = error
            self.input = nil
            return nil
        }
    }

    func finish() async throws -> VoiceAudio? {
        defer { cancel() }
        try await Task.sleep(for: .milliseconds(120))
        polling?.cancel()
        _ = poll()
        if let issue { throw issue }
        guard !cancelled else { throw CancellationError() }
        input = nil
        return try samples.draft()
    }

    func cancel() {
        cancelled = true
        polling?.cancel()
        input = nil
        resampler = nil
    }
}

import Foundation
import Instrument
import WorkbenchCore

extension AgentState {
    func listen() {
        guard !locked, !fading else { return }
        if stage == .listening { stopListening(); return }
        guard !promptBusy, !routeBusy else { return }
        stopLocating()
        if stage != .idle { snapshot = nil }
        flight.clear()
        expanded = false
        presetMenuOpen = false
        reloadPresets()
        issue = ""
        retry = false
        needsMicrophone = false
        recordingSeconds = 0
        stage = .listening
        pose = .waking
        guard profile != nil else { return }
        let job = beginSnapshot()
        let opening = voice.start(onSpeech: { [router, presets] in
            let snapshot = await job.value
            if !job.isCancelled { await router?.prepare(snapshot: snapshot, presets: presets) }
        }) { [weak self] level, seconds in
            self?.rms = level
            self?.recordingSeconds = seconds
        }
        capture = Task {
            do { try await opening.value }
            catch { if !Task.isCancelled { voiceIssue(error) } }
        }
    }

    func stopListening() {
        guard stage == .listening else { return }
        held = false
        pose = .thinking
        stage = .composing
        routeBusy = !pinned
        promptBusy = true
        let started = capture
        capture = Task {
            await started?.value
            guard !Task.isCancelled else { return }
            do {
                let draft = try await voice.stop()
                guard !Task.isCancelled else { return }
                rms = 0
                if let draft { process(draft) }
                else if !prompt.isEmpty || !attachments.isEmpty { manual() }
                else { dismiss() }
            } catch {
                if !Task.isCancelled { voiceIssue(error) }
            }
        }
    }

    private func voiceIssue(_ error: Error) {
        manual()
        if case VoiceError.microphone = error { needsMicrophone = true }
        issue = error.localizedDescription
    }

    func interrupt() {
        held = false
        recordingSeconds = 0
        if !prompt.isEmpty || !attachments.isEmpty { manual(focus: false) }
        else { dismiss() }
    }

    func process(_ audio: VoiceAudio,
                 offline: @escaping @MainActor (VoiceAudio, [String]) async -> String = VoiceController.offline) {
        recordingSeconds = audio.duration
        let before = prompt, priorSpoken = spoken
        let prefix = appended("")
        clearSuggestion()
        if !pinned { locate(prompt, .request(audio)) }
        let source = beginSnapshot()
        polishing = Task {
            let snapshot = await source.value
            guard !Task.isCancelled else { return }
            var result = await router?.polish("", snapshot: snapshot, audio: audio) { [weak self] text in
                guard let self, polishing != nil, !Task.isCancelled else { return }
                if !streaming { pose = .bubblePop(.prompt) }
                streaming = true
                prompt = prefix + text
                spoken = prompt
            } ?? ""
            guard !Task.isCancelled else { return }
            if result.isEmpty {
                result = await offline(audio, snapshot.contextualStrings)
                guard !Task.isCancelled else { return }
            }
            if result.isEmpty {
                prompt = before
                spoken = priorSpoken
                issue = "没听清这段话，请再说一次或直接输入。"
                focusRequested = true
            } else {
                prompt = prefix + result
                spoken = prompt
            }
            if !streaming { pose = .bubblePop(.prompt) }
            streaming = false
            promptBusy = false
            polishing = nil
        }
    }

    func stopPolishing() {
        polishing?.cancel()
        polishing = nil
        streaming = false
        promptBusy = false
    }
}

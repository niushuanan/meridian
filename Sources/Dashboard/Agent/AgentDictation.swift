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
        issue = ""
        retry = false
        needsMicrophone = false
        recordingSeconds = 0
        stage = .listening
        pose = .waking
        guard profile != nil else { return }
        let job = beginSnapshot()
        let isFloating = floating
        let opening = voice.start(onSpeech: { [router, presets] in
            let snapshot = await job.value
            if isFloating, !job.isCancelled { await router?.prepare(snapshot: snapshot, presets: presets) }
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
        routeBusy = floating && !pinned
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
                else if !floating, let coordinator = workspace?.coordinator {
                    stage = .idle
                    promptBusy = false
                    coordinator.focusEditor()
                }
                else if !prompt.isEmpty || !attachments.isEmpty || savingFiles { manual() }
                else { dismiss() }
            } catch {
                if !Task.isCancelled { voiceIssue(error) }
            }
        }
    }

    private func voiceIssue(_ error: Error) {
        if !floating, let coordinator = workspace?.coordinator {
            capture?.cancel()
            voice.cancel()
            stopPolishing()
            rms = 0
            recordingSeconds = 0
            stage = .idle
            if case VoiceError.microphone = error { coordinator.needsMicrophone = true }
            coordinator.issue = error.localizedDescription
            coordinator.focusEditor()
            return
        }
        manual()
        if case VoiceError.microphone = error { needsMicrophone = true }
        issue = error.localizedDescription
    }

    func interrupt() {
        held = false
        recordingSeconds = 0
        if !floating, let coordinator = workspace?.coordinator {
            capture?.cancel()
            voice.cancel()
            stopPolishing()
            rms = 0
            stage = .idle
            coordinator.focusEditor()
            return
        }
        if !prompt.isEmpty || !attachments.isEmpty || savingFiles { manual(focus: false) }
        else { dismiss() }
    }

    func process(_ audio: VoiceAudio,
                 offline: @escaping @MainActor (VoiceAudio, [String]) async -> String = VoiceController.offline) {
        recordingSeconds = audio.duration
        if !floating, let coordinator = workspace?.coordinator {
            processForCoordinator(audio, coordinator: coordinator, offline: offline)
            return
        }
        let before = prompt, priorSpoken = spoken
        let prefix = appended("")
        clearSuggestion()
        let purposes: [RuntimePurpose] = pinned ? [.polish] : [.polish, .route]
        let needsText = purposes.contains { (runtime.provider(for: $0)?.driver ?? .acp) != .acp }
        if !pinned && !needsText { locate(prompt, .request(audio)) }
        let source = beginSnapshot()
        polishing = Task {
            let snapshot = await source.value
            guard !Task.isCancelled else { return }
            let transcript = needsText ? await offline(audio, snapshot.contextualStrings) : ""
            guard !Task.isCancelled else { return }
            if needsText && transcript.isEmpty {
                routeBusy = false
                stopPolishing()
                issue = "本机未能转写语音，请检查语音识别权限或直接输入。"
                focusRequested = true
                return
            }
            if needsText && !pinned { locate(prefix + transcript, .request(nil)) }
            var result = await router?.polish(transcript, snapshot: snapshot, audio: needsText ? nil : audio) { [weak self] text in
                guard let self, polishing != nil, !Task.isCancelled else { return }
                if !streaming { pose = .bubblePop(.prompt) }
                streaming = true
                prompt = prefix + text
                spoken = prompt
            } onFailure: { [weak self] reason in
                if needsText && !Task.isCancelled { self?.issue = "已保留转写原文。润色失败，\(reason)" }
            } ?? ""
            guard !Task.isCancelled else { return }
            if result.isEmpty && !needsText {
                let local = await offline(audio, snapshot.contextualStrings)
                result = SpeechGuard.clean(local, snapshot: snapshot)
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

    private func processForCoordinator(_ audio: VoiceAudio, coordinator: CoordinatorState,
                                       offline: @escaping @MainActor (VoiceAudio, [String]) async -> String) {
        let before = coordinator.draft
        let needsText = (runtime.provider(for: .polish)?.driver ?? .acp) != .acp
        let source = beginSnapshot()
        polishing = Task {
            let snapshot = await source.value
            guard !Task.isCancelled else { return }
            let transcript = needsText ? await offline(audio, snapshot.contextualStrings) : ""
            guard !Task.isCancelled else { return }
            if needsText && transcript.isEmpty {
                stopPolishing()
                stage = .idle
                coordinator.issue = "本机未能转写语音，请检查语音识别权限或直接输入。"
                coordinator.focusEditor()
                return
            }
            var result = await router?.polish(transcript, snapshot: snapshot, audio: needsText ? nil : audio) { [weak self] text in
                guard let self, polishing != nil, !Task.isCancelled else { return }
                streaming = true
                coordinator.appendDictated(text, prefix: before)
            } onFailure: { reason in
                if needsText && !Task.isCancelled { coordinator.issue = "已保留转写原文。润色失败，\(reason)" }
            } ?? ""
            guard !Task.isCancelled else { return }
            if result.isEmpty && !needsText {
                let local = await offline(audio, snapshot.contextualStrings)
                result = SpeechGuard.clean(local, snapshot: snapshot)
                guard !Task.isCancelled else { return }
            }
            if result.isEmpty {
                coordinator.draft = before
                coordinator.issue = "没听清这段话，请再说一次或直接输入。"
            } else {
                coordinator.appendDictated(result, prefix: before)
            }
            streaming = false
            promptBusy = false
            stage = .idle
            polishing = nil
            coordinator.focusEditor()
        }
    }
}

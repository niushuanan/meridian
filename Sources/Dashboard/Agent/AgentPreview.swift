import AppKit
import Instrument
import WorkbenchCore

extension AgentState {
    var previewCandidate: RouterCandidate? {
        guard expanded, let index = previewIndex, candidates.indices.contains(index), !candidates[index].isNew else {
            return nil
        }
        return candidates[index]
    }

    var activeTurnPreview: ConversationTurnPreview? {
        guard let candidate = previewCandidate else { return nil }
        return turnPreviews[candidate.key]
    }

    func hoverCandidate(_ index: Int, inside: Bool) {
        guard expanded, candidates.indices.contains(index) else {
            if !inside { clearPreview(releaseCache: false) }
            return
        }
        if inside {
            previewHideTask?.cancel()
            previewHideTask = nil
            previewShowTask?.cancel()
            previewShowTask = nil
            hoveredCandidate = index
            if candidates[index].isNew {
                dismissPreviewDisplay()
                return
            }
            if previewIndex != nil || Capture.instantMotion {
                activatePreview(for: index)
                return
            }
            previewShowTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                guard let self, self.expanded, self.hoveredCandidate == index else { return }
                self.activatePreview(for: index)
            }
        } else {
            guard hoveredCandidate == index else { return }
            hoveredCandidate = nil
            previewShowTask?.cancel()
            previewShowTask = nil
            if Capture.instantMotion {
                dismissPreviewDisplay()
                return
            }
            previewHideTask?.cancel()
            previewHideTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(70)) } catch { return }
                guard let self, self.hoveredCandidate == nil, self.previewIndex == index else { return }
                self.dismissPreviewDisplay()
            }
        }
    }

    func focusCandidate(_ index: Int) {
        guard expanded, candidates.indices.contains(index) else { return }
        highlighted = index
        hoveredCandidate = nil
        previewHideTask?.cancel()
        previewHideTask = nil
        previewShowTask?.cancel()
        previewShowTask = nil
        if candidates[index].isNew {
            dismissPreviewDisplay()
            return
        }
        activatePreview(for: index)
    }

    func repositionPreviewPanel() {
        guard let panel = previewPanel, let candidate = previewCandidate,
              activeTurnPreview != nil || previewLoading else { return }
        guard let anchor = candidateListView, let parent = anchor.window, parent.isVisible else {
            dismissPreviewDisplay()
            return
        }
        panel.present(candidate: candidate, turn: activeTurnPreview, loading: previewLoading,
                      anchoredTo: anchor, in: parent)
    }

    func clearPreview(releaseCache: Bool = true) {
        hoveredCandidate = nil
        dismissPreviewDisplay()
        if releaseCache { turnPreviews.removeAll() }
    }

    private func dismissPreviewDisplay() {
        previewGeneration &+= 1
        previewShowTask?.cancel()
        previewShowTask = nil
        previewHideTask?.cancel()
        previewHideTask = nil
        previewTask?.cancel()
        previewTask = nil
        previewLoadingTask?.cancel()
        previewLoadingTask = nil
        previewIndex = nil
        previewLoading = false
        previewPanel?.hide()
        previewPanel = nil
    }

    private func activatePreview(for index: Int) {
        guard expanded, candidates.indices.contains(index), !candidates[index].isNew else {
            dismissPreviewDisplay()
            return
        }
        let candidate = candidates[index]
        previewIndex = index
        previewGeneration &+= 1
        let generation = previewGeneration
        previewTask?.cancel()
        previewTask = nil
        previewLoadingTask?.cancel()
        previewLoadingTask = nil
        if turnPreviews[candidate.key] != nil {
            previewLoading = false
            syncPreviewPanel()
            return
        }
        previewLoading = false
        let profile = self.profile
        let key = candidate.key
        previewLoadingTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            guard let self, self.previewGeneration == generation,
                  self.previewCandidate?.key == key, self.turnPreviews[key] == nil else { return }
            self.previewLoading = true
            self.syncPreviewPanel()
        }
        previewTask = Task { [weak self] in
            let result: ConversationTurnPreview?
            if let profile {
                result = await Task.detached(priority: .userInitiated) {
                    ContextProbe(profile: profile).latestTurn(for: candidate)
                }.value
            } else {
                result = Self.fallbackPreview(for: candidate)
            }
            guard !Task.isCancelled, let self, self.expanded else { return }
            let resolved = result ?? Self.fallbackPreview(for: candidate)
            if let resolved {
                self.turnPreviews[key] = resolved
            }
            guard self.previewGeneration == generation, self.previewCandidate?.key == key else { return }
            self.previewLoadingTask?.cancel()
            self.previewLoadingTask = nil
            self.previewLoading = false
            if resolved != nil {
                self.syncPreviewPanel()
            } else {
                self.dismissPreviewDisplay()
            }
        }
    }

    func syncPreviewPanel() {
        guard let candidate = previewCandidate, activeTurnPreview != nil || previewLoading else {
            previewPanel?.hide()
            previewPanel = nil
            return
        }
        guard let anchor = candidateListView, let parent = anchor.window, parent.isVisible else { return }
        let panel = previewPanel ?? CandidatePreviewPanel()
        previewPanel = panel
        panel.present(candidate: candidate, turn: activeTurnPreview, loading: previewLoading,
                      anchoredTo: anchor, in: parent)
    }

    private static func fallbackPreview(for candidate: RouterCandidate) -> ConversationTurnPreview? {
        guard !candidate.isNew else { return nil }
        let raw = candidate.lastUserQuestion.isEmpty ? candidate.summaryText : candidate.lastUserQuestion
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return nil }
        return ConversationTurnPreview(question: question, replyKind: .pending, hasHistory: false)
    }
}

import AppKit
import ApplicationServices
import Foundation

// Native macOS Accessibility tree scanner for Codex Desktop (Codex.app / ChatGPT.app).
struct CodexAXTree {
    struct QueuedRow {
        let y: Double
        let preview: String
        let steerBtn: AXUIElement?
        let steerLabel: String
        let steerEnabled: Bool
        let deleteBtn: AXUIElement?
    }

    struct Snapshot {
        let appName: String
        let pid: pid_t
        let windowTitle, rawWindowTitle, webTitle, followUpMode: String
        let composerEl: AXUIElement?
        let queuedItems: [QueuedRow]
        let resumeQueue: (btn: AXUIElement, label: String, enabled: Bool)?
        let questionRadios: [AXUIElement]
        let questionInputEl: AXUIElement?
        let questionSubmitBtn: AXUIElement?
        let questionSubmitLabel: String
        let questionSubmitEnabled: Bool
    }

    static let steerLabels = ["引导", "Steer", "重试", "Retry", "立即发送", "Send now"]
    static let resumeQueueLabels = ["继续", "Resume"]
    static let pausedBannerHints = ["队列已暂停", "Queue paused"]
    static let composerSubmitLabels = ["排队", "Queue", "引导", "Steer", "发送", "Send", "停止", "Stop"]
    static let questionSubmitLabels = ["提交", "Submit", "继续", "Continue", "发送", "Send", "回复", "Reply"]
    static let toolbarHints = ["添加文件", "Add files", "听写", "Dictate", "更改权限", "Permission", "上下文用量", "Context"]
    static let deleteHints = ["删除", "Delete", "移除", "Remove"]
    static let moreHints = ["排队消息操作", "Queued message actions", "更多操作", "More actions"]

    static func attr(_ el: AXUIElement, _ key: String) -> Any? {
        var ref: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, key as CFString, &ref) == .success ? ref : nil
    }
    static func str(_ el: AXUIElement, _ key: String) -> String { (attr(el, key) as? String) ?? "" }
    static func flag(_ el: AXUIElement, _ key: String, fallback: Bool = false) -> Bool { (attr(el, key) as? Bool) ?? fallback }
    static func kids(_ el: AXUIElement) -> [AXUIElement] { (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
    static func parent(_ el: AXUIElement) -> AXUIElement? {
        guard let ref = attr(el, kAXParentAttribute), CFGetTypeID(ref as CFTypeRef) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }
    static func point(_ el: AXUIElement) -> CGPoint {
        guard let ref = attr(el, kAXPositionAttribute), CFGetTypeID(ref as CFTypeRef) == AXValueGetTypeID() else { return .zero }
        var pt = CGPoint.zero
        return AXValueGetValue(ref as! AXValue, .cgPoint, &pt) ? pt : .zero
    }
    static func labels(_ el: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute]
            .map { str(el, $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
    static func isDescendant(_ node: AXUIElement, of ancestor: AXUIElement) -> Bool {
        var cur: AXUIElement? = node
        for _ in 0..<10 {
            guard let c = cur else { return false }
            if CFEqual(c, ancestor) { return true }
            cur = parent(c)
        }
        return false
    }

    static func findRunningApp() -> NSRunningApplication? {
        for bid in ["com.openai.codex", "com.openai.chat"] {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first(where: { !$0.isTerminated }) {
                return app
            }
        }
        for name in ["Codex", "ChatGPT"] {
            if let app = NSWorkspace.shared.runningApplications.first(where: { !$0.isTerminated && $0.localizedName == name }) {
                return app
            }
        }
        return nil
    }

    static func scan() -> Snapshot? {
        guard let app = findRunningApp() else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 0.4)
        guard let win = pickWindow(axApp) else { return nil }
        AXUIElementSetMessagingTimeout(win, 0.4)
        let rawTitle = str(win, kAXTitleAttribute)
        var webTitle = ""
        var textAreas = [AXUIElement](), textFields = [AXUIElement]()
        var buttons = [AXUIElement](), radios = [AXUIElement]()
        var visited = 0
        func walk(_ el: AXUIElement, _ depth: Int) {
            if depth > 65 || visited > 14000 { return }
            visited += 1
            switch str(el, kAXRoleAttribute) {
            case "AXWebArea":
                if webTitle.isEmpty {
                    let t = str(el, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { webTitle = t }
                }
            case "AXTextArea": textAreas.append(el)
            case "AXTextField": textFields.append(el)
            case "AXButton": buttons.append(el)
            case "AXRadioButton": radios.append(el)
            default: break
            }
            for child in kids(el) { walk(child, depth + 1) }
        }
        walk(win, 0)

        let explicit = textAreas.filter(isComposerArea)
        let nonQ = textAreas.filter { !labels($0).contains(where: isQuestionInput) }
        let composer = (explicit.isEmpty ? (nonQ.isEmpty ? textAreas : nonQ) : explicit).max { point($0).y < point($1).y }
        let compY = composer.map { Double(point($0).y) } ?? 99999.0
        let (submitBtn, submitLabel) = findComposerSubmit(composer, compY: compY)
        let followMode = (submitLabel == "排队" || submitLabel == "Queue") ? "queue"
            : ((submitLabel == "引导" || submitLabel == "Steer") ? "steer" : "")

        let queued = scanQueuedRows(buttons: buttons, submitBtn: submitBtn, composer: composer, compY: compY)
        let resumeQueue = findPausedQueueResume(buttons: buttons, submitBtn: submitBtn, composer: composer, compY: compY)
        let qRadios = radios.filter { composer == nil || (Double(point($0).y) < compY - 4 && (compY - Double(point($0).y)) < 480) }
        let qInput = findQuestionInput(inputs: textAreas + textFields, composer: composer, compY: compY, hasRadios: !qRadios.isEmpty)
        let (qSubmit, qSubmitLabel, qSubmitEnabled) = findQuestionSubmit(
            anchor: qInput ?? qRadios.first, composer: composer, submitBtn: submitBtn, compY: compY)
        return Snapshot(
            appName: app.localizedName ?? "ChatGPT", pid: app.processIdentifier,
            windowTitle: webTitle.isEmpty ? rawTitle : webTitle, rawWindowTitle: rawTitle, webTitle: webTitle,
            followUpMode: followMode, composerEl: composer, queuedItems: queued, resumeQueue: resumeQueue,
            questionRadios: qRadios, questionInputEl: qInput,
            questionSubmitBtn: qSubmit, questionSubmitLabel: qSubmitLabel, questionSubmitEnabled: qSubmitEnabled)
    }

    static func titleMatches(_ actual: String, _ expected: String) -> Bool {
        let wt = normalizeTitle(actual), tt = normalizeTitle(expected)
        guard !wt.isEmpty, !tt.isEmpty else { return false }
        let low = wt.lowercased()
        if low == "codex" || low == "chatgpt" { return false }
        let probe = min(wt.count, tt.count, 16)
        if probe < 4 { return wt == tt }
        let wp = String(wt.prefix(probe)), tp = String(tt.prefix(probe))
        return wp == tp || wt.contains(tp) || tt.contains(wp)
    }

    static func normalizeTitle(_ text: String) -> String {
        let skip = CharacterSet(charactersIn: "*`_~#[]()（）「」…")
        let scalars = text.unicodeScalars.filter { !skip.contains($0) && !CharacterSet.whitespacesAndNewlines.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func pickWindow(_ axApp: AXUIElement) -> AXUIElement? {
        guard let wins = attr(axApp, kAXWindowsAttribute) as? [AXUIElement], !wins.isEmpty else { return nil }
        if let main = wins.first(where: { str($0, kAXSubroleAttribute) == "AXStandardWindow" && flag($0, kAXMainAttribute) }) { return main }
        if let titled = wins.first(where: { str($0, kAXSubroleAttribute) == "AXStandardWindow" && !str($0, kAXTitleAttribute).isEmpty }) { return titled }
        if let std = wins.first(where: { str($0, kAXSubroleAttribute) == "AXStandardWindow" }) { return std }
        return wins.max { kids($0).count < kids($1).count }
    }

    private static func steerLabel(_ btn: AXUIElement) -> String? {
        for l in labels(btn) {
            let clean = l.replacingOccurrences(of: "↳", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if steerLabels.contains(clean) { return clean }
        }
        return nil
    }

    private static func isDelete(_ btn: AXUIElement) -> Bool {
        labels(btn).contains { l in deleteHints.contains { l.contains($0) } }
    }
    private static func isMore(_ btn: AXUIElement) -> Bool {
        labels(btn).contains { l in moreHints.contains { l.contains($0) } }
    }
    private static func isQuestionInput(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("response") || low.contains("reply") || low.contains("type here")
            || low.contains("differently") || low.contains("自行撰写") || low.contains("撰写回复")
            || low.contains("回复") || low.contains("写下")
    }
    private static func isComposerArea(_ el: AXUIElement) -> Bool {
        let ls = labels(el)
        if ls.contains(where: isQuestionInput) { return false }
        return ls.contains { l in
            l.contains("Codex") || l.contains("ChatGPT") || l.contains("一起工作")
                || l.contains("Work with") || l.contains("Ask anything") || l.contains("询问任何")
        }
    }
    private static func collectButtons(_ el: AXUIElement, maxDepth: Int = 5) -> [AXUIElement] {
        var out = [AXUIElement](), seen = 0
        func dfs(_ n: AXUIElement, _ d: Int) {
            if d > maxDepth || seen > 80 { return }
            seen += 1
            let r = str(n, kAXRoleAttribute)
            if r == "AXButton" || r == "AXPopUpButton" { out.append(n); return }
            for c in kids(n) { dfs(c, d + 1) }
        }
        dfs(el, 0); return out
    }
    private static func collectTexts(_ el: AXUIElement) -> [String] {
        var out = [String](), seen = 0
        func dfs(_ n: AXUIElement, _ d: Int) {
            if d > 5 || seen > 50 { return }
            seen += 1
            let r = str(n, kAXRoleAttribute)
            if r == "AXButton" { return }
            if r == "AXStaticText" {
                let v = str(n, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { out.append(v) }
                return
            }
            for c in kids(n) { dfs(c, d + 1) }
        }
        dfs(el, 0); return out
    }

    private static func findComposerSubmit(_ comp: AXUIElement?, compY: Double) -> (AXUIElement?, String) {
        guard var cur = comp else { return (nil, "") }
        for _ in 0..<6 {
            guard let p = parent(cur) else { break }
            cur = p
            let btns = collectButtons(p, maxDepth: 4)
            let hasBar = btns.contains { b in
                let joined = labels(b).joined(separator: " ")
                return toolbarHints.contains { joined.contains($0) }
            }
            if hasBar {
                let cands = btns.filter { Double(point($0).y) >= compY - 8 && labels($0).contains(where: composerSubmitLabels.contains) }
                if let best = cands.max(by: { point($0).x < point($1).x }) {
                    let lbl = labels(best).first(where: composerSubmitLabels.contains) ?? ""
                    return (best, lbl)
                }
                break
            }
        }
        return (nil, "")
    }

    private static func scanQueuedRows(
        buttons: [AXUIElement], submitBtn: AXUIElement?, composer: AXUIElement?, compY: Double
    ) -> [QueuedRow] {
        var containers = [AXUIElement](), rows = [QueuedRow]()
        for b in buttons {
            if let sb = submitBtn, CFEqual(b, sb) { continue }
            if composer != nil && Double(point(b).y) >= compY - 4 { continue }
            guard steerLabel(b) != nil || isDelete(b), let p = parent(b) else { continue }
            if containers.contains(where: { CFEqual($0, p) }) { continue }
            containers.append(p)
            let children = kids(p).filter { el in
                if let sb = submitBtn, CFEqual(el, sb) { return false }
                return composer == nil || Double(point(el).y) < compY - 4
            }
            var clusters = [[AXUIElement]](), ys = [Double]()
            for el in children {
                let y = Double(point(el).y), isSt = steerLabel(el) != nil, isDel = isDelete(el)
                var placed = false
                for idx in clusters.indices where abs(y - ys[idx]) <= 16 {
                    if (isSt && clusters[idx].contains { steerLabel($0) != nil })
                        || (isDel && clusters[idx].contains(where: isDelete)) { continue }
                    clusters[idx].append(el); placed = true; break
                }
                if !placed { clusters.append([el]); ys.append(y) }
            }
            for (idx, group) in clusters.enumerated() {
                let sBtn = group.first { steerLabel($0) != nil }
                let dBtn = group.first(where: isDelete)
                let mBtn = group.first(where: isMore)
                let queuedDelete = dBtn.map { labels($0).joined(separator: " ").lowercased() }.map {
                    $0.contains("queued") || $0.contains("队列") || $0.contains("排队")
                } ?? false
                guard (sBtn != nil && (dBtn != nil || mBtn != nil)) || (dBtn != nil && (mBtn != nil || queuedDelete)) else { continue }
                let preview = rowPreview(group)
                rows.append(QueuedRow(
                    y: ys[idx], preview: preview, steerBtn: sBtn, steerLabel: sBtn.flatMap(steerLabel) ?? "",
                    steerEnabled: sBtn.map { flag($0, kAXEnabledAttribute, fallback: true) } ?? false, deleteBtn: dBtn
                ))
            }
        }
        return rows.sorted { $0.y < $1.y }
    }

    private static func findPausedQueueResume(
        buttons: [AXUIElement], submitBtn: AXUIElement?, composer: AXUIElement?, compY: Double
    ) -> (btn: AXUIElement, label: String, enabled: Bool)? {
        for b in buttons where submitBtn.map({ !CFEqual(b, $0) }) ?? true {
            if composer != nil && Double(point(b).y) >= compY - 4 { continue }
            guard let lbl = labels(b).first(where: resumeQueueLabels.contains) else { continue }
            var cur: AXUIElement? = b
            for _ in 0..<3 {
                guard let p = cur.flatMap(parent), composer.map({ !isDescendant($0, of: p) }) ?? true else { break }
                if collectTexts(p).contains(where: { t in pausedBannerHints.contains { t.contains($0) } }) {
                    return (b, lbl, flag(b, kAXEnabledAttribute, fallback: true))
                }
                cur = p
            }
        }
        return nil
    }
    private static func rowPreview(_ group: [AXUIElement]) -> String {
        for el in group {
            let role = str(el, kAXRoleAttribute)
            if role == "AXGroup" {
                let joined = collectTexts(el).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { return joined }
                let lbl = labels(el).first ?? ""
                if let r = lbl.range(of: "：") ?? lbl.range(of: ": ") {
                    return String(lbl[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if role == "AXStaticText" {
                let v = str(el, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { return v }
            }
        }
        return ""
    }
    private static func findQuestionInput(
        inputs: [AXUIElement], composer: AXUIElement?, compY: Double, hasRadios: Bool
    ) -> AXUIElement? {
        for inp in inputs {
            if let comp = composer, CFEqual(inp, comp) { continue }
            if composer != nil && Double(point(inp).y) >= compY - 4 { continue }
            let joined = labels(inp).joined(separator: " "), low = joined.lowercased()
            if low.contains("search") || low.contains("搜索") || low.contains("filter") || low.contains("筛选") { continue }
            if isQuestionInput(joined) || (hasRadios && abs(Double(point(inp).y) - compY) < 480) { return inp }
        }
        return nil
    }
    private static func findQuestionSubmit(
        anchor: AXUIElement?, composer: AXUIElement?, submitBtn: AXUIElement?, compY: Double
    ) -> (AXUIElement?, String, Bool) {
        guard var cur = anchor else { return (nil, "", false) }
        for _ in 0..<7 {
            guard let p = parent(cur) else { break }
            cur = p
            if let comp = composer, isDescendant(comp, of: p) { break }
            let btns = collectButtons(p, maxDepth: 6).filter { b in
                if let sb = submitBtn, CFEqual(b, sb) { return false }
                return (composer == nil || Double(point(b).y) < compY - 8)
                    && labels(b).contains(where: questionSubmitLabels.contains)
            }
            if let best = btns.max(by: { point($0).x < point($1).x }) {
                let lbl = labels(best).first(where: questionSubmitLabels.contains) ?? ""
                return (best, lbl, flag(best, kAXEnabledAttribute, fallback: true))
            }
        }
        return (nil, "", false)
    }
}

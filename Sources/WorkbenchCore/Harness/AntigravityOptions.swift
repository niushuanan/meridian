import Foundation
import Instrument

extension HarnessSession {
    init(_ id: String, _ options: [[String: Any]]) {
        self.id = id
        for item in options {
            let choices = Self.flatten(item)
            let key = item.text("id"), category = item.text("category"), current = item.text("currentValue")
            if key == "model" || category == "model" {
                modelID = key
                models = choices.map { value in
                    let slug = value.text("value"), name = value.text("name")
                    let provider = value["provider"] as? String ??
                        (slug.hasPrefix("claude") ? "Claude" : slug.hasPrefix("gemini") ? "Gemini" : "")
                    return HarnessModel(id: slug, provider: provider, model: name.isEmpty ? slug : name)
                }
                if let active = models.first(where: { $0.id == current }) { model = active }
                else if !current.isEmpty { model = HarnessModel(id: current, provider: "", model: current) }
            } else if key == "thought_level" || category == "thinking" || category == "thought_level" {
                effortID = key
                efforts = choices.map { $0.text("value") }
                effort = current
            } else if key == "mode" { mode = current }
        }
    }

    private static func flatten(_ option: [String: Any]) -> [[String: Any]] {
        let choices = option["options"] as? [[String: Any]] ?? []
        return choices.flatMap { $0["options"] == nil ? [$0] : flatten($0) }
    }
}

extension ACPDriver {
    func applyOptions(_ initial: HarnessSession, purpose: Purpose) async throws -> HarnessSession {
        let interactive = purpose == .interactive, summary = native && purpose == .summarize
        let standard = interactive ? selection : (purpose == .route ? "gemini-4-hydrogen" : "gemini-helium")
        let offered = initial.models.contains { $0.id == standard }
        let model = provider.model.isEmpty ? (native && offered ? standard : initial.model.id) : provider.model
        let defaultLevel = interactive ? reasoning : (purpose == .summarize ? "xhigh" : "low")
        let level = provider.effort.isEmpty ? (native ? defaultLevel : nil) : provider.effort
        var session = initial
        if initial.models.contains(where: { $0.id == model }) || (native && !provider.model.isEmpty) {
            session = try await select(initial, model: model, level: level)
        } else if let level, initial.efforts.contains(level) {
            session = try await setOption(initial, initial.effortID, level)
        }
        if !session.mode.isEmpty && session.mode != "default" {
            session = try await setOption(session, "mode", "default")
        }
        guard session.mode == "default" || (!native && session.mode.isEmpty) else {
            throw Problem("无法开启操作确认，请检查基座版本。")
        }
        if summary && !offered && provider.model.isEmpty ||
           (summary || !provider.model.isEmpty) && session.model.id != model ||
           (summary || !provider.effort.isEmpty) && session.effort != level {
            throw Problem("当前基座不支持指定的模型或思考强度，请核对基座设置。")
        }
        return session
    }

    func configure(_ id: String, _ option: String, _ value: String) async throws -> HarnessSession {
        guard let current = sessions[id] else { throw Problem("请先打开会话。") }
        let session: HarnessSession
        switch option {
        case "model": session = try await select(current, model: value, level: current.effort)
        case "thought_level": session = try await setOption(current, current.effortID, value)
        default: throw Problem("不支持这项设置。")
        }
        selection = session.model.id
        reasoning = session.effort
        return session
    }

    private func select(_ current: HarnessSession, model: String, level: String?) async throws -> HarnessSession {
        // agy may list the current model without actually binding it to this session.
        let updated = try await setOption(current, current.modelID, model, resendCurrentValue: native)
        guard let level, updated.efforts.contains(level) else { return updated }
        return try await setOption(updated, updated.effortID, level)
    }

    private func setOption(_ current: HarnessSession, _ key: String, _ value: String,
                           resendCurrentValue: Bool = false) async throws -> HarnessSession {
        let previous = key == current.modelID ? current.model.id : key == current.effortID ? current.effort : current.mode
        if !resendCurrentValue && previous == value { return current }
        let id = current.id
        let result = try await rpc("session/set_config_option", ["sessionId": id, "configId": key, "value": value])
        guard let latest = sessions[id] else { throw CancellationError() }
        // A pushed update during the request supersedes the response's older choices.
        guard latest.revision == current.revision else { return latest }
        guard let options = result["configOptions"] as? [[String: Any]] else {
            throw Problem("基座未返回更新后的模型设置。")
        }
        return updateOptions(id, options)
    }

    @discardableResult
    func updateOptions(_ id: String, _ options: [[String: Any]]) -> HarnessSession {
        var next = HarnessSession(id, options)
        next.revision = (sessions[id]?.revision ?? 0) + 1
        sessions[id] = next
        return next
    }
}

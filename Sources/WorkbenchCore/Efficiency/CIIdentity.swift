import Foundation
import Instrument

// One lookup per CLI and host in this refresh. A later refresh can pick up an account switch.
actor CILogins {
    private var logins = [String: String]()

    func login(host: String, command: EfficiencyProcess) throws -> String {
        let key = command.name + "@" + host
        if let cached = logins[key] { return cached }
        let lookup = EfficiencyProcess(command.name, profile: command.profile, seconds: min(5, command.remaining))
        let api = ["api", "--hostname", host, "user"]
        let name: String
        do {
            if command.name == "gh" {
                let data = try lookup.output(api + ["--jq", ".login"])
                name = String(decoding: data, as: UTF8.self)
            } else {
                name = object(try lookup.output(api))?.text("username") ?? ""
            }
        } catch is Problem {
            // A repository token can read runs but lack permission to read the user profile.
            name = ""
        }
        let login = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        logins[key] = login
        return login
    }
}

struct CIIdentity: Sendable {
    typealias Row = CIRemoteReader.Row
    let authors: [String]
    let login: String

    var unknown: Bool { authors.isEmpty && login.isEmpty }

    private func matches(_ value: String?) -> Bool {
        guard let value, !value.isEmpty else { return false }
        return authors.contains(value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    func owns(_ author: Row?) -> Bool {
        unknown || matches(author?.text("email")) || matches(author?.text("name")) || matches(author?.text("username"))
    }

    func action(_ row: Row) -> Bool {
        guard ["push", "pull_request", "pull_request_target", "merge_group"].contains(row.text("event")) else { return false }
        if unknown { return true }
        let commit = row["head_commit"] as? Row
        for key in ["author", "committer"] {
            if matches((commit?[key] as? Row)?.text("email")) { return true }
        }
        for key in ["actor", "triggering_actor"] {
            guard let name = (row[key] as? Row)?.text("login"), !name.isEmpty else { continue }
            if login.isEmpty ? matches(name) : login == name.lowercased() { return true }
        }
        return false
    }

    func pipeline(_ row: Row) throws -> Bool {
        guard ["push", "merge_request_event", "web", "parent_pipeline"].contains(row.text("source")) else { return false }
        // GitLab's list normally omits user. In that case rely on the API's username filter.
        if let user = row["user"] as? Row {
            return owns(user) || (!login.isEmpty && user.text("username").lowercased() == login)
        }
        guard unknown || !login.isEmpty else { throw Problem("无法核实流水线的发起人，请检查 glab 登录状态。") }
        return true
    }
}

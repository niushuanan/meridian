import Foundation
import Instrument

package struct RepositoryRemote: Codable, Equatable, Sendable {
    package let adapter: CIAdapter
    package let host, project, organization: String

    package init(_ origin: String, entry: WorkspaceEntry) {
        var remote = origin.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remote.contains("://"), let colon = remote.firstIndex(of: ":"), !remote[..<colon].contains("/") {
            remote = "ssh://" + remote[..<colon] + "/" + remote[remote.index(after: colon)...]
        }
        let url = URLComponents(string: remote)
        let domain = url?.host?.lowercased() ?? ""
        let apiHost = domain == "ssh.github.com" ? "github.com" : domain
        host = apiHost + (url?.scheme == "https" ? url?.port.map { ":\($0)" } ?? "" : "")
        var parts = (url?.path ?? "").split(separator: "/").map(String.init)
        if let last = parts.last, last.hasSuffix(".git") { parts[parts.count - 1] = String(last.dropLast(4)) }

        if entry.ciAdapter != .auto { adapter = entry.ciAdapter }
        else if apiHost == "github.com" || domain.hasPrefix("github.") { adapter = .github }
        else if Self.isCodeupHost(domain) { adapter = .codeup }
        else if domain.split(separator: ".").contains("gitlab") { adapter = .gitlab }
        else { adapter = .none }

        if adapter == .codeup {
            let org = parts.isEmpty ? "" : parts.removeFirst()
            organization = entry.organizationId.isEmpty ? org : entry.organizationId
            if !entry.repositoryPath.isEmpty {
                parts = entry.repositoryPath.split(separator: "/").map(String.init)
                if parts.first == organization { parts.removeFirst() }
            }
        } else { organization = "" }
        project = parts.joined(separator: "/")
    }

    static func isCodeupHost(_ domain: String) -> Bool {
        domain == "codeup.aliyun.com" || domain.hasSuffix(".codeup.aliyun.com")
    }

    var encodedPath: String {
        project.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
    }

    func validate() throws {
        guard adapter != .none else { throw Problem("未识别到受支持的远端，请选择 CI 适配器。") }
        guard !project.isEmpty, !project.split(separator: "/").contains("..") else {
            throw Problem("未找到仓库路径，请检查 origin。")
        }
        switch adapter {
        case .codeup:
            guard organization.matchesPattern(#"^[a-zA-Z0-9_-]+$"#) else { throw Problem("请填写云效组织 ID。") }
        case .github:
            guard !host.isEmpty, project.split(separator: "/").count == 2 else { throw Problem("请检查 GitHub 仓库地址。") }
        case .gitlab:
            guard !host.isEmpty else { throw Problem("请检查 GitLab 仓库地址。") }
        default: break
        }
    }
}

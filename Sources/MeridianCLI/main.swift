import Foundation
import Instrument
import WorkbenchCore

@MainActor struct Meridian {
    nonisolated static let version = "8.0"
    let args: Args
    let profile, root: URL
    let store: AccountStore
    let isolated: Bool

    init(_ args: Args) throws {
        self.args = args
        if let value = ProcessInfo.processInfo.environment["MERIDIAN_TEST_HOME"] {
            let directory = URL(fileURLWithPath: value).resolvingSymlinksInPath()
            let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            var privateRoot = directory.path.hasPrefix(temp.path + "/")
            #if DEBUG
            // The fast suite lives next to this checkout's own SwiftPM build, outside the OS temp folder.
            let work = directory.deletingLastPathComponent()
            let suite = work.deletingLastPathComponent()
            let scratch = suite.deletingLastPathComponent()
            if work.lastPathComponent == "work", suite.lastPathComponent.hasPrefix("meridian-checks."),
               scratch.lastPathComponent == ".build",
               Bundle.main.executableURL?.resolvingSymlinksInPath().path.hasPrefix(scratch.path + "/fast/") == true {
                privateRoot = true
            }
            #endif
            guard privateRoot, directory.exists,
                  directory.appending(path: ".codex").resolvingSymlinksInPath().path.hasPrefix(directory.path + "/")
            else { throw Failure(4, "invalid_sandbox", "测试目录必须独立。", "请使用系统临时目录。") }
            profile = directory; isolated = true
        } else { profile = home; isolated = false }
        root = profile.appending(path: "Library/Application Support/BigBrother")
        store = AccountStore(codexHome: profile.appending(path: ".codex"), vault: root.appending(path: "Accounts"))
    }

    func run() async throws -> Record {
        if args.group == "config" { return try configCommand() }
        if args.command == "board.collect" || args.command == "board.act" {
            // The dispatcher resolves a new action only after checking for a pending delivery.
            WorkbenchConfig.present(try ConfigFile(root: root).read() ?? configStore.load())
        } else if ["work", "board", "router", "digest", "skill", "ask", "run", "open", "mcp", "status", "agent"].contains(args.group) {
            let writing = ["work.update", "work.done", "board.add", "board.run-start", "skill.install"].contains(args.command)
            let config = try writing ? configStore.initialize() : configStore.load()
            WorkbenchConfig.present(config)
        }
        switch args.group {
        case "router":
            let limit = try args.positive("limit", fallback: .max)
            let bridge = HarnessBridge(home: profile)
            let result: RoomSummarizer.Progress
            do {
                result = try await RoomSummarizer(profile: profile, bridge: bridge)
                    .sync(backfill: args.has("backfill"), profilesOnly: args.has("profiles-only"), limit: limit)
            } catch { await bridge.shutdown(); throw error }
            await bridge.shutdown()
            var text = "项目画像更新 \(result.profilesUpdated) 个，已覆盖 \(result.profilesIndexed)/\(result.profilesTotal)。"
            text += "对话摘要更新 \(result.updated) 条，已覆盖 \(result.indexed)/\(result.total)。"
            if result.failures > 0 { text += "有 \(result.failures) 项未能更新，已保留原进度。" }
            return ["updated": result.updated, "profilesUpdated": result.profilesUpdated, "failures": result.failures,
                    "profilesIndexed": result.profilesIndexed, "profilesTotal": result.profilesTotal,
                    "indexed": result.indexed, "total": result.total, "text": text]
        case "status": return try await status()
        case "token": return try await token()
        case "efficiency": return try await efficiency()
        case "accounts": return try await accounts()
        case "ask", "run": return try await ask()
        case "work": return try work()
        case "board": return try await board()
        case "digest": return try digest()
        case "memory": return try await memory(top: args.positive("top", fallback: 15))
        case "open": return try await open(args.action)
        case "skill": return try skill()
        case "agent": return try await agent()
        default: throw Failure.usage
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
let json = arguments.contains("--json")
let words = arguments.filter { $0 != "--json" }
if arguments == ["--collaboration-worker"] {
    do {
        let app = try Meridian(Args(["mcp"]))
        guard let scope = readLine(), !scope.isEmpty else { throw Failure.usage }
        try await CollaborationRunner(profile: app.profile).serve(scope)
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((Evidence.redact(error.localizedDescription) + "\n").utf8))
        exit(1)
    }
}
if words.first == "mcp" {
    do {
        let router = arguments == ["mcp", "--router"]
        let coordinator = arguments == ["mcp", "--coordinator"]
        guard router || coordinator || arguments == ["mcp"] else { throw Failure.usage }
        let app = try Meridian(Args(["mcp"]))
        WorkbenchConfig.present(try app.configStore.load())
        try await MCPServer(app, router: router, coordinator: coordinator).run()
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("meridian mcp 无法启动或传输中断。请检查参数、工作区和输入管道。\n".utf8))
        exit(1)
    }
}
if words == ["--version"] {
    Output.send("version", json: json, data: ["version": Meridian.version, "text": "meridian " + Meridian.version])
}
if words.isEmpty || words.contains("--help") || words.contains("-h") {
    Output.send("help", json: json, data: ["text": Args.usage])
}
var selected = "meridian"
do {
    let args = try Args(arguments)
    selected = args.command
    let result = try await Meridian(args).run()
    Output.send(selected, json: json, data: result)
} catch let problem as Problem {
    Output.send(selected, json: json, error: Failure(1, "operation_failed", Evidence.redact(problem.localizedDescription),
                                                    selected.hasPrefix("work.") ? "请用 meridian work list 核对已开工的任务。" : "请核对本机设置和数据来源。"))
} catch let failure as Failure {
    Output.send(selected, json: json, error: failure)
} catch let failure as SwitchFailure {
    Output.send(selected, json: json, error: Failure(failure.exit, failure.code, failure.message, failure.hint))
} catch {
    Output.send(selected, json: json, error: Failure(1, "operation_failed", "操作未完成。",
                                                    "请在 Meridian 检查数据来源、文件权限和客户端状态。"))
}

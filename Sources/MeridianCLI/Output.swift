import Foundation
import Instrument

typealias Record = [String: Any]

struct Failure: Error {
    let exit: Int32, code, message, hint: String
    init(_ exit: Int32, _ code: String, _ message: String, _ hint: String) {
        self.exit = exit; self.code = code; self.message = message; self.hint = hint
    }
    static let usage = Failure(2, "invalid_arguments", "命令或参数有误。", "请运行 meridian --help 查看用法。")
    static let missing = Failure(3, "not_found", "没有找到唯一匹配的目标。", "请核对列表中的完整 ID。")
}

enum Output {
    // Errors and command names come from fixed strings, never raw argv, SQLite or child output.
    static func send(_ command: String, json: Bool, data: Record = [:], error: Failure? = nil) -> Never {
        var envelope: Record = ["ok": error == nil, "command": command]
        if let error {
            envelope["error"] = ["code": error.code, "message": error.message, "hint": error.hint]
        } else { envelope["data"] = data }
        let output: FileHandle = error == nil || json ? .standardOutput : .standardError
        var bytes: Data
        if !json, let error { bytes = Data((error.message + " " + error.hint).utf8) }
        else if !json, let text = data["text"] as? String { bytes = Data(text.utf8) }
        else {
            let format: JSONSerialization.WritingOptions = json ? [.sortedKeys, .withoutEscapingSlashes] :
                [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let body = json ? envelope : data
            guard JSONSerialization.isValidJSONObject(body),
                  let encoded = try? JSONSerialization.data(withJSONObject: body, options: format) else {
                send(command, json: json, error: Failure(1, "encoding_error", "无法生成结果。", "请检查本地数据。"))
            }
            bytes = encoded
        }
        bytes.append(10)
        output.write(bytes)
        exit(error?.exit ?? 0)
    }

    static func safe(_ value: String) -> String {
        if value.range(of: #"(?i)(?:access_token|refresh_token|id_token|openai_api_key|experimental_bearer_token|authorization|bearer\s)"#,
                       options: .regularExpression) != nil { return "已隐藏" }
        return Evidence.redact(value)
    }
}

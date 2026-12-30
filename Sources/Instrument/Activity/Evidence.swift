import Foundation

package enum Evidence {
    private static let sensitive = [
        #"(?i)(?<![a-z0-9_])[a-z][a-z0-9+.-]*://[^\s/:@?#"'<>]*:[^\s/?#"'<>]*@[^\s"'<>),;，。；！？）\]}]+"#,
        #"(?i)(?<![a-z0-9_])[a-z0-9_]+_pass(?:word|wd)?\b["']*[ \t]*[:=：][ \t]*(?:"[^"\r\n]*"|'[^'\r\n]*'|[^\s"',;，。；！？}]+)"#,
        #"(?i)(密码|口令|密钥|令牌|账号密码|[a-z_]*api_key|authorization|passwd|secret|[a-z_]+_token)[ "'：:=]+(?:bearer +)?[^\s"',}]+"#,
        #"(?i)\b(bearer|password|api[_-]?key|refresh_token|access_token)\b["' ]*[:= ]+\s*["']?[^\s"',}]+"#,
        #"(?i)\btoken\b["' ]*[:=：]\s*["']?[^\s"',}，。；]+"#,
        #"(?i)\btoken\s+(?=[\w.-]*[0-9_-])[a-z0-9_.-]{12,}"#,
        #"\b[\w.%+-]+@[\w.-]+\.[a-zA-Z]{2,}\b"#,
        #"(?i)(?:file://)?(?:/Users|/private/var|/var/folders)/(?:[^/\n，。；、：！？“”‘’"\x60)\]}>]*/)*[^\s，。；、：！？“”‘’"\x60)\]}>]*"#,
        #"(?<![\w-])(?:sk-|pt-|gh[pousr]_|xox[baprs]-|eyJ)[a-zA-Z0-9_.-]{12,}"#,
        #"(?<![a-zA-Z0-9_-])(?=[a-zA-Z0-9_-]*[a-z])(?=[a-zA-Z0-9_-]*[A-Z])(?=[a-zA-Z0-9_-]*[0-9])[a-zA-Z0-9_-]{32,}"#
    ].map { try! NSRegularExpression(pattern: $0) }

    package static func redact(_ raw: String) -> String {
        var value = raw
        for pattern in sensitive {
            let range = NSRange(location: 0, length: value.utf16.count)
            if pattern.firstMatch(in: value, range: range) != nil {
                value = pattern.stringByReplacingMatches(in: value, range: range, withTemplate: "〔已隐藏〕")
            }
        }
        return value
    }
}

import Foundation

package func object(_ data: Data) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

package extension Dictionary where Key == String, Value == Any {
    func text(_ key: String) -> String { self[key] as? String ?? "" }
    func number(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
}

extension String {
    func matchesPattern(_ pattern: String) -> Bool {
        (self as NSString).range(of: pattern, options: .regularExpression).location != NSNotFound
    }
}

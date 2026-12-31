import Foundation

final class DirectSession: NSObject, URLSessionTaskDelegate, Sendable {
    static func make(configuration: URLSessionConfiguration = .ephemeral) -> URLSession {
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: DirectSession(), delegateQueue: nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

package typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

package func directRequest(_ request: URLRequest, resourceTimeout: TimeInterval? = nil) async throws -> (Data, Int) {
    let configuration = URLSessionConfiguration.ephemeral
    if let resourceTimeout { configuration.timeoutIntervalForResource = resourceTimeout }
    let session = DirectSession.make(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    let (data, response) = try await session.data(for: request)
    return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
}

package struct QuotaResponse: Sendable {
    package static let limit = 1 << 20
    package let data: Data
    package let status: Int
    package let retryAfter: String?

    package init(_ data: Data, _ status: Int, retryAfter: String? = nil) {
        self.data = data
        self.status = status
        self.retryAfter = retryAfter
    }

    // Only success bodies are needed. Even a chunked or compressed reply is bounded after decoding.
    package static func request(_ request: URLRequest) async throws -> Self {
        try await read(request, session: DirectSession.make())
    }

    static func read(_ request: URLRequest, session: URLSession) async throws -> Self {
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        guard status == 200 else {
            bytes.task.cancel()
            return Self(Data(), status, retryAfter: http?.value(forHTTPHeaderField: "Retry-After"))
        }
        guard response.expectedContentLength <= limit else {
            bytes.task.cancel()
            throw Problem("额度响应超过 1 MiB，已停止读取。")
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {
                bytes.task.cancel()
                throw Problem("额度响应超过 1 MiB，已停止读取。")
            }
            data.append(byte)
        }
        return Self(data, status)
    }
}

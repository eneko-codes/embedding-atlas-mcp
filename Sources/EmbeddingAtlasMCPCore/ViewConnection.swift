import Foundation

public struct HTTPReply: Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

public enum ConnectionFailure: Error {
    case unreachable
    case timedOut
    case tooLong
}

public enum ViewPath: String, Sendable, CaseIterable {
    case metadata = "/data/metadata.json"
    case mcp = "/mcp"
}

func collect<Bytes: AsyncSequence>(_ bytes: Bytes, limit: Int) async throws -> Data
where Bytes.Element == UInt8 {
    var data = Data()
    for try await byte in bytes {
        guard data.count < limit else { throw ConnectionFailure.tooLong }
        data.append(byte)
    }
    return data
}

public protocol ViewConnection: Sendable {
    func send(port: Int, path: ViewPath, body: Data?, timeout: Duration) async throws -> HTTPReply
}

public final class LoopbackConnection: NSObject, ViewConnection, URLSessionTaskDelegate {
    public static let host = "127.0.0.1"

    private let session: URLSession

    public override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        super.init()
    }

    public static func url(port: Int, path: ViewPath) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = path.rawValue
        return components.url
    }

    public func send(
        port: Int, path: ViewPath, body: Data?, timeout: Duration
    ) async throws -> HTTPReply {
        guard let url = Self.url(port: port, path: path) else {
            throw ConnectionFailure.unreachable
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = Double(timeout.components.seconds)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: self)
            defer { bytes.task.cancel() }
            let limit = ToolCatalog.longestViewReply
            if response.expectedContentLength > Int64(limit) { throw ConnectionFailure.tooLong }
            let body = try await collect(bytes, limit: limit)
            return HTTPReply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: body)
        } catch ConnectionFailure.tooLong {
            throw ConnectionFailure.tooLong
        } catch let error as URLError where error.code == .timedOut {
            throw ConnectionFailure.timedOut
        } catch {
            throw ConnectionFailure.unreachable
        }
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

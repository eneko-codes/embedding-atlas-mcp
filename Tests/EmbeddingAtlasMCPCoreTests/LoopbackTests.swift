import Foundation
import Synchronization
import Testing

@testable import EmbeddingAtlasMCPCore

final class LoopbackServer: Sendable {
    private let descriptor: Int32
    private let answer: @Sendable (String) -> Data
    private let held = Mutex<(requests: [String], stopped: Bool)>(([], false))

    let port: Int

    init(answer: @escaping @Sendable (String) -> Data) throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(descriptor, 8) == 0 else {
            close(descriptor)
            throw POSIXError(.EADDRNOTAVAIL)
        }
        var named = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &named) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        self.descriptor = descriptor
        self.port = Int(UInt16(bigEndian: named.sin_port))
        self.answer = answer
        let server = self
        Thread.detachNewThread { server.serve() }
    }

    var requests: [String] { held.withLock { $0.requests } }

    func stop() {
        held.withLock { $0.stopped = true }
        let wake = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(wake, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        close(wake)
    }

    private func serve() {
        while true {
            let client = accept(descriptor, nil, nil)
            if held.withLock({ $0.stopped }) {
                if client >= 0 { close(client) }
                close(descriptor)
                return
            }
            guard client >= 0 else { continue }
            let request = Self.read(client)
            held.withLock { $0.requests.append(request) }
            let reply = answer(request)
            reply.withUnsafeBytes { buffer in
                var sent = 0
                while sent < buffer.count {
                    let count = write(client, buffer.baseAddress! + sent, buffer.count - sent)
                    if count <= 0 { break }
                    sent += count
                }
            }
            close(client)
        }
    }

    private static func read(_ client: Int32) -> String {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = recv(client, &buffer, buffer.count, 0)
            if count <= 0 { break }
            data.append(contentsOf: buffer[0..<count])
            guard let text = String(data: data, encoding: .utf8), let end = text.range(of: "\r\n\r\n") else { continue }
            let head = text[..<end.lowerBound].lowercased()
            let length = head.components(separatedBy: "\r\n").compactMap { line -> Int? in
                line.hasPrefix("content-length:") ? Int(line.dropFirst(15).trimmingCharacters(in: .whitespaces)) : nil
            }.first ?? 0
            if data.count >= text.utf8.distance(from: text.startIndex, to: end.upperBound) + length { break }
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func response(_ status: String, headers: [String] = [], body: String = "") -> Data {
        let lines = ["HTTP/1.1 \(status)", "Content-Length: \(body.utf8.count)", "Connection: close"] + headers
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8)
    }
}

@Suite("The server reaches 127.0.0.1 and nothing else")
struct LoopbackTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test("Every address the connection can build is http on 127.0.0.1 at the given port, with a fixed path")
    func addressesAreLoopback() throws {
        for port in [ToolCatalog.portRange.lowerBound, ToolCatalog.defaultPort, ToolCatalog.portRange.upperBound] {
            for path in ViewPath.allCases {
                let url = try #require(LoopbackConnection.url(port: port, path: path))
                #expect(url.absoluteString == "http://127.0.0.1:\(port)\(path.rawValue)")
                #expect(url.scheme == "http")
                #expect(url.host == "127.0.0.1")
                #expect(url.port == port)
                #expect(url.user == nil && url.query == nil && url.fragment == nil)
            }
        }
    }

    @Test("A path is one of two fixed values that cannot change the host")
    func pathsAreFixed() {
        #expect(Set(ViewPath.allCases.map(\.rawValue)) == ["/data/metadata.json", "/mcp"])
        for path in ViewPath.allCases {
            #expect(path.rawValue.hasPrefix("/") && !path.rawValue.hasPrefix("//"))
            #expect(!path.rawValue.contains { "?#@:\\ ".contains($0) })
        }
    }

    @Test("No tool takes a host, an address or a URL")
    func noToolTakesAHost() {
        for tool in ToolCatalog.all() {
            let names = ToolCatalog.argumentNames(of: tool)
            for forbidden in ["host", "hostname", "url", "address", "scheme", "path", "endpoint"] {
                #expect(!names.contains(forbidden), "\(tool.name) takes \(forbidden)")
            }
        }
    }

    @Test("Only ViewConnection.swift touches the network, and it names no host but 127.0.0.1")
    func onlyOneFileTouchesTheNetwork() throws {
        let folder = Self.root.appending(path: "Sources")
        let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        let networkAPIs = ["URLSession", "URLRequest", "NWConnection", "NWEndpoint", "CFStream", "CFSocket", "socket(", "connect("]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            if file.lastPathComponent == "ViewConnection.swift" {
                #expect(text.contains("\"127.0.0.1\""))
                #expect(!text.lowercased().contains("localhost"))
                #expect(!text.contains("://"))
                continue
            }
            for api in networkAPIs {
                #expect(!text.contains(api), "\(file.lastPathComponent) uses \(api)")
            }
            let schemes = text.components(separatedBy: "http").dropFirst().map { String($0.prefix(30)) }
                .filter { $0.hasPrefix("://") || $0.hasPrefix("s://") }
            for scheme in schemes {
                #expect(
                    scheme.hasPrefix("://127.0.0.1") || scheme.hasPrefix("://\\(address(") || scheme.hasPrefix("://\\(LoopbackConnection.host)"),
                    "\(file.lastPathComponent): \(scheme)")
            }
        }
    }

    @Test("The sandbox grants outgoing connections only, and nothing listens")
    func entitlementsAreClientOnly() throws {
        let data = try Data(contentsOf: Self.root.appending(path: "Resources/entitlements.plist"))
        let granted = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(granted["com.apple.security.network.client"] as? Bool == true)
        #expect(granted["com.apple.security.network.server"] == nil)
        #expect(granted.keys.filter { $0.contains("files") }.sorted() == ["com.apple.security.temporary-exception.files.home-relative-path.read-write"])
    }

    @Test("A request reaches the server on the loopback address, GET without a body and POST with it")
    func requestsArrive() async throws {
        let server = try LoopbackServer { _ in LoopbackServer.response("200 OK", body: "{\"ok\":true}") }
        defer { server.stop() }
        let connection = LoopbackConnection()
        let got = try await connection.send(port: server.port, path: .metadata, body: nil, timeout: .seconds(5))
        #expect(got.status == 200)
        #expect(String(decoding: got.body, as: UTF8.self) == "{\"ok\":true}")
        let posted = try await connection.send(
            port: server.port, path: .mcp, body: Data("{\"a\":1}".utf8), timeout: .seconds(5))
        #expect(posted.status == 200)
        #expect(server.requests.count == 2)
        #expect(server.requests[0].hasPrefix("GET /data/metadata.json HTTP/1.1"))
        #expect(server.requests[1].hasPrefix("POST /mcp HTTP/1.1"))
        #expect(server.requests[1].hasSuffix("{\"a\":1}"))
        #expect(server.requests[0].lowercased().contains("host: 127.0.0.1:\(server.port)"))
    }

    @Test("A redirect is not followed: its status comes back and the place it names is never contacted")
    func redirectIsNotFollowed() async throws {
        let elsewhere = try LoopbackServer { _ in LoopbackServer.response("200 OK", body: "{}") }
        defer { elsewhere.stop() }
        let target = "http://127.0.0.1:\(elsewhere.port)/mcp"
        let redirecting = try LoopbackServer { _ in
            LoopbackServer.response("302 Found", headers: ["Location: \(target)"])
        }
        defer { redirecting.stop() }
        let reply = try await LoopbackConnection().send(
            port: redirecting.port, path: .mcp, body: Data("{}".utf8), timeout: .seconds(5))
        #expect(reply.status == 302)
        #expect(elsewhere.requests.isEmpty)
        let tools = AtlasTools(connection: LoopbackConnection())
        let output = await tools.handle(ToolCall(name: "atlas_status", arguments: ["port": .int(redirecting.port)]))
        #expect(output.text.contains("view: none"))
        #expect(elsewhere.requests.isEmpty)
    }
}

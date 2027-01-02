import Foundation
import Testing

@testable import EmbeddingAtlasMCPCore

@Suite("Protocol")
struct ProtocolTests {

    private func handler(view: FakeView = .healthy(), log: LogLines = LogLines()) -> MCPHandler {
        EmbeddingAtlasMCPServer.handler(tools: AtlasTools(connection: view), log: log.append)
    }

    private func decode(_ line: String?) throws -> [String: Value] {
        let text = try #require(line)
        let value = try JSONDecoder().decode(Value.self, from: Data(text.utf8))
        return try #require(value.objectValue)
    }

    private func result(_ line: String?) throws -> [String: Value] {
        try #require(try decode(line)["result"]?.objectValue)
    }

    @Test("server/discover names the server, its version, its tools capability")
    func discoverDescribesServer() async throws {
        let reply = await handler().respond(
            to: #"{"jsonrpc":"2.0","id":0,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)
        let body = try result(reply)
        let serverInfo = body["_meta"]?.objectValue?["io.modelcontextprotocol/serverInfo"]?.objectValue
        #expect(serverInfo?["name"]?.stringValue == EmbeddingAtlasMCPServer.name)
        #expect(serverInfo?["version"]?.stringValue == EmbeddingAtlasMCPServer.version)
        #expect(body["supportedVersions"] == .array(MCPHandler.supportedVersions.map { .string($0) }))
        #expect(body["instructions"] == nil)
        #expect(body["capabilities"]?.objectValue?["tools"]?.objectValue?["listChanged"]?.boolValue == false)
    }

    @Test("tools/call returns text content and the error flag")
    func toolsCall() async throws {
        let reply = await handler().respond(
            to: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"atlas_status"}}"#)
        let body = try result(reply)
        #expect(body["isError"]?.boolValue == false)
        let block = try #require(body["content"]?.arrayValue?.first?.objectValue)
        #expect(block["type"]?.stringValue == "text")
        #expect(block["text"]?.stringValue?.contains("view: up") == true)
    }
}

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

    private func errorCode(_ line: String?) throws -> Int? {
        try decode(line)["error"]?.objectValue?["code"]?.intValue
    }

    @Test("server/discover names the server, its version, its tools capability and its instructions")
    func discoverDescribesServer() async throws {
        let reply = await handler().respond(
            to: #"{"jsonrpc":"2.0","id":0,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)
        let body = try result(reply)
        let serverInfo = body["_meta"]?.objectValue?["io.modelcontextprotocol/serverInfo"]?.objectValue
        #expect(serverInfo?["name"]?.stringValue == EmbeddingAtlasMCPServer.name)
        #expect(serverInfo?["version"]?.stringValue == EmbeddingAtlasMCPServer.version)
        #expect(body["supportedVersions"] == .array(MCPHandler.supportedVersions.map { .string($0) }))
        #expect(body["instructions"]?.stringValue == EmbeddingAtlasMCPServer.instructions)
        #expect(body["capabilities"]?.objectValue?["tools"]?.objectValue?["listChanged"]?.boolValue == false)
    }

    @Test("A request keeps its id, whether a number or a string")
    func idsAreEchoed() async throws {
        let number = await handler().respond(to: #"{"jsonrpc":"2.0","id":7,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)
        #expect(try decode(number)["id"] == .int(7))
        let text = await handler().respond(to: #"{"jsonrpc":"2.0","id":"a-1","method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)
        #expect(try decode(text)["id"] == .string("a-1"))
    }

    @Test("tools/list offers exactly the catalogue")
    func toolsList() async throws {
        let reply = await handler().respond(to: #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)
        let names = try result(reply)["tools"]?.arrayValue?.compactMap { $0.objectValue?["name"]?.stringValue }
        #expect(names == ["atlas_status", "atlas_list_tools", "atlas_call", "atlas_update", "atlas_delete"])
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

    @Test("A screenshot is returned as an image content block")
    func imageContent() async throws {
        let png = Pictures.png(width: 16, height: 16)
        let view = FakeView.healthy(
            callResult: #"{"content":[{"type":"image","data":"\#(png)","mimeType":"image/png"}]}"#)
        let reply = await handler(view: view).respond(
            to: #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"atlas_call","arguments":{"tool":"app_screenshot_get"}}}"#)
        let blocks = try #require(try result(reply)["content"]?.arrayValue)
        #expect(blocks.count == 1)
        #expect(blocks[0].objectValue?["type"]?.stringValue == "image")
        #expect(blocks[0].objectValue?["data"]?.stringValue == png)
        #expect(blocks[0].objectValue?["mimeType"]?.stringValue == "image/png")
    }

    @Test("A notification is never answered, known or not")
    func notificationsAreSilent() async {
        #expect(await handler().respond(to: #"{"jsonrpc":"2.0","method":"notifications/cancelled"}"#) == nil)
        #expect(await handler().respond(to: #"{"jsonrpc":"2.0","method":"notifications/unknown"}"#) == nil)
    }

    @Test("Bad input gets the JSON-RPC error that names it")
    func errors() async throws {
        #expect(try errorCode(await handler().respond(to: "not json")) == -32700)
        #expect(try errorCode(await handler().respond(to: "[1,2]")) == -32600)
        #expect(try errorCode(await handler().respond(to: #"{"jsonrpc":"2.0","id":1,"method":"resources/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)) == -32601)
        #expect(try errorCode(await handler().respond(to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)) == -32602)
    }

    @Test("Every reply is exactly one line")
    func repliesAreOneLine() async throws {
        let reply = await handler().respond(to: #"{"jsonrpc":"2.0","id":1,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#)
        #expect(try #require(reply).contains("\n") == false)
    }
}

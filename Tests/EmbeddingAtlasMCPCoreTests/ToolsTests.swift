import Foundation
import Testing

@testable import EmbeddingAtlasMCPCore

@Suite("Tools")
struct ToolsTests {

    @Test("Status reports the address, the column roles, the endpoint and the tab")
    func statusOfAHealthyView() async {
        let output = await call("atlas_status", on: .healthy())
        #expect(!output.isError)
        #expect(output.text.hasPrefix("address: http://127.0.0.1:\(ToolCatalog.defaultPort)\n"))
        #expect(output.text.contains("view: up"))
        #expect(output.text.contains("projection x=projection_x, y=projection_y"))
        #expect(output.text.contains("neighbours=__neighbors; row id=__row_index__; text=text; image=none"))
        #expect(output.text.contains("kind: live view"))
        #expect(output.text.contains("a browser tab is connected"))
    }

    @Test("Status tells no tab from a tab that does not answer")
    func statusOfTheTab() async {
        #expect(await call("atlas_status", on: .mcpAnswering(503)).text.contains("no browser tab has the view open"))
        #expect(await call("atlas_status", on: .mcpAnswering(408)).text.contains("connected but not answering"))
    }

    @Test("No view at all is an answer to status, not a failure of it")
    func statusWithNoView() async {
        let view = FakeView { _ in throw ConnectionFailure.unreachable }
        let output = await call("atlas_status", on: view)
        #expect(!output.isError)
        #expect(output.text.contains("view: none"))
        #expect(output.text.contains("No Embedding Atlas view answers on this Mac at port \(ToolCatalog.defaultPort)"))
    }

    @Test("Status keeps a fixed size: a long column name is clipped, and the clip is announced first")
    func statusClipsColumnNames() async {
        let width = ToolCatalog.columnNameWidth
        let long = String(repeating: "c", count: 20_000)
        let exact = String(repeating: "e", count: width)
        let view = FakeView { request in
            if request.path == "/data/metadata.json" {
                return FakeView.reply(
                    200, #"{"props":{"data":{"id":"\#(exact)","text":"\#(long)","projection":{"x":"\#(long)","y":"y"}}}}"#)
            }
            return FakeView.reply(404, "{}")
        }
        let output = await call("atlas_status", on: view)
        #expect(!output.isError)
        #expect(output.text.hasPrefix("A column name is clipped to \(width) characters in each row. Read one in full with a query on the column catalogue through atlas_call.\n\n"))
        #expect(!output.text.contains(String(long.prefix(width))))
        #expect(output.text.contains("text=\(long.prefix(width - 1))…;"))
        #expect(output.text.contains("row id=\(exact);"))
        #expect(output.text.utf16.count < 8 * width + 1_000)
        let fits = await call("atlas_status", on: .healthy())
        #expect(!fits.text.contains("clipped"))
    }

    @Test("Any other failure of the endpoint is a line of the status, not a failure of it")
    func statusOfAFailingEndpoint() async {
        let output = await call("atlas_status", on: .mcpAnswering(500))
        #expect(!output.isError)
        #expect(output.text.contains("kind: live view\nmcp endpoint: enabled, but listing its tools failed\n\n"))
        #expect(output.text.hasSuffix(ToolError.viewFailed("HTTP 500").message))
    }

    @Test("Status recognises an exported site and a view started without MCP")
    func statusOfOtherKinds() async {
        let site = FakeView { _ in
            FakeView.reply(200, #"{"isStatic":true,"props":{"data":{}},"database":{"type":"wasm"}}"#)
        }
        #expect(await call("atlas_status", on: site).text.contains("kind: exported site"))
        let plain = FakeView { _ in FakeView.reply(200, #"{"props":{"data":{}},"database":{"type":"rest"}}"#) }
        #expect(await call("atlas_status", on: plain).text.contains("mcp endpoint: not enabled"))
    }

    @Test("Something that is not a view is named as such")
    func statusOfAnotherServer() async {
        let other = FakeView { _ in FakeView.reply(404, "not found") }
        #expect(await call("atlas_status", on: other).text.contains("not an Embedding Atlas view"))
    }

    @Test("The port argument chooses the port, and only a port")
    func portArgument() async {
        let view = FakeView.healthy()
        _ = await call("atlas_status", ["port": .int(6001)], on: view)
        #expect(view.requests.allSatisfy { $0.port == 6001 })
        let refused = await call("atlas_status", ["port": .int(80)], on: view)
        #expect(refused.isError)
        let text = await call("atlas_status", ["port": .string("6001")], on: view)
        #expect(text.isError)
    }

    @Test("The list names each tool, its arguments, and whether it changes the view")
    func listsTools() async {
        let output = await call("atlas_list_tools", on: .healthy())
        #expect(!output.isError)
        #expect(output.text.contains("app_screenshot_get(): Get a full screenshot"))
        #expect(output.text.contains("data_query(query): Run a readonly SQL query"))
        #expect(output.text.contains("chart_create(layoutId, spec) [changes the view]: Create a new chart"))
    }

    @Test("With a name, the list returns that tool's input schema")
    func oneToolsSchema() async {
        let output = await call("atlas_list_tools", ["name": .string("data_query")], on: .healthy())
        #expect(output.text.contains("data_query (only reads)"))
        #expect(output.text.contains(#"input schema: {"properties":{"query":{"type":"string"}},"type":"object"}"#))
        let missing = await call("atlas_list_tools", ["name": .string("absent")], on: .healthy())
        #expect(missing.isError)
    }

    @Test("No tab, a stalled tab, no endpoint and an exported site each get their own words")
    func relayFailures() async {
        #expect(await call("atlas_list_tools", on: .mcpAnswering(503)).text.contains("No browser tab has this view open"))
        #expect(await call("atlas_list_tools", on: .mcpAnswering(408)).text == ToolError.tabNotAnswering.message)
        #expect(await call("atlas_list_tools", on: .mcpAnswering(405)).text.contains("started without its MCP option"))
        let site = FakeView.mcpAnswering(404, metadata: #"{"isStatic":true,"props":{}}"#)
        let output = await call("atlas_list_tools", on: site)
        #expect(output.isError)
        #expect(output.text.contains("exported Embedding Atlas site"))
    }

    @Test("A connection that times out on the relay is reported as a stalled tab")
    func relayTimeout() async {
        let view = FakeView { request in
            if request.path == "/mcp" { throw ConnectionFailure.timedOut }
            return FakeView.reply(200, FakeView.metadata)
        }
        #expect(await call("atlas_list_tools", on: view).text.contains("A tab has this view open but did not answer"))
    }

    @Test("A reading tool is relayed with its arguments and its text comes back")
    func callsAReadingTool() async {
        let view = FakeView.healthy()
        let output = await call(
            "atlas_call",
            ["tool": .string("data_query"), "arguments": .object(["query": .string("SELECT count(*) AS n FROM dataset")])],
            on: view)
        #expect(!output.isError)
        #expect(output.text == #"[{"n":400}]"#)
        let sent = view.requests.last?.body?.objectValue
        #expect(sent?["method"]?.stringValue == "tools/call")
        #expect(sent?["params"]?.objectValue?["name"]?.stringValue == "data_query")
        #expect(
            sent?["params"]?.objectValue?["arguments"]?.objectValue?["query"]?.stringValue
                == "SELECT count(*) AS n FROM dataset")
    }

    @Test("A screenshot within the limits comes back as an image, unchanged")
    func screenshotsPassThrough() async {
        let png = Pictures.png(width: 64, height: 48)
        let view = FakeView.healthy(
            callResult: #"{"content":[{"type":"image","data":"\#(png)","mimeType":"image/png"}]}"#)
        let output = await call("atlas_call", ["tool": .string("app_screenshot_get")], on: view)
        #expect(output.content == [.image(data: png, mimeType: "image/png")])
        #expect(output.text.isEmpty)
        #expect(!output.isError)
    }

    @Test("atlas_call refuses a tool that changes the view, before anything is sent")
    func callRefusesChanges() async {
        let view = FakeView.healthy()
        let output = await call("atlas_call", ["tool": .string("chart_create")], on: view)
        #expect(output.isError)
        #expect(output.text.contains("Use atlas_update"))
        #expect(view.requests.isEmpty)
    }

    @Test("An error object from the view marks the result as an error")
    func viewErrors() async {
        let view = FakeView.healthy(
            callResult: #"{"content":[{"type":"text","text":"{\"error\":\"Only readonly queries are allowed\"}"}]}"#)
        let output = await call("atlas_call", ["tool": .string("data_query")], on: view)
        #expect(output.isError)
        #expect(output.text.contains("Only readonly queries"))
    }

    @Test("Arguments must be an object and the tool must be named, before anything is sent")
    func callArguments() async {
        let view = FakeView.healthy()
        let unnamed = await call("atlas_call", on: view)
        #expect(unnamed.isError)
        #expect(unnamed.text == "Missing required argument 'tool'.")
        let notObject = await call(
            "atlas_call", ["tool": .string("data_query"), "arguments": .string("x")], on: view)
        #expect(notObject.isError)
        #expect(notObject.text == "Argument 'arguments' is not valid: an object was expected")
        #expect(view.requests.isEmpty)
    }

    @Test("atlas_call and atlas_update need a tab: no tab and a stalled tab are refused with their own words")
    func callNeedsATab() async {
        let none = await call("atlas_call", ["tool": .string("data_query")], on: .mcpAnswering(503))
        #expect(none.isError)
        #expect(none.text == ToolError.noTab.message)
        let stalled = await call("atlas_call", ["tool": .string("data_query")], on: .mcpAnswering(408))
        #expect(stalled.isError)
        #expect(stalled.text == ToolError.tabNotAnswering.message)
        let update = await call("atlas_update", ["tool": .string("chart_create")], on: .mcpAnswering(503))
        #expect(update.isError)
        #expect(update.text == ToolError.noTab.message)
    }

    @Test("A reply longer than this server reads is refused with the advice to narrow, and an update says it ran")
    func replyTooLong() async {
        let view = FakeView { request in
            if request.path == "/mcp" { throw ConnectionFailure.tooLong }
            return FakeView.reply(200, FakeView.metadata)
        }
        let reading = await call("atlas_call", ["tool": .string("data_query")], on: view)
        #expect(reading.isError)
        #expect(reading.text == ToolError.replyTooLong(limit: ToolCatalog.longestViewReply, ran: false).message)
        #expect(reading.text.contains("Narrow the view's own arguments"))
        let changing = await call("atlas_update", ["tool": .string("chart_create")], on: view)
        #expect(changing.isError)
        #expect(changing.text == ToolError.replyTooLong(limit: ToolCatalog.longestViewReply, ran: true).message)
    }

    private final class Endless: AsyncSequence, AsyncIteratorProtocol, @unchecked Sendable {
        var read = 0
        func makeAsyncIterator() -> Endless { self }
        func next() async -> UInt8? {
            read += 1
            return 7
        }
    }

    @Test("A reply is read up to the cap and no further; one within it is read whole")
    func readingStopsAtTheCap() async throws {
        let endless = Endless()
        await #expect(throws: ConnectionFailure.self) { try await collect(endless, limit: 1_000) }
        #expect(endless.read == 1_001)
        let short = AsyncStream<UInt8> { continuation in
            for byte in Array("abc".utf8) { continuation.yield(byte) }
            continuation.finish()
        }
        #expect(try await collect(short, limit: 3) == Data("abc".utf8))
    }

    @Test("The cap holds the largest screenshot the view makes, base64, and the longest JSON returned whole")
    func capIsSized() {
        let side = ToolCatalog.longestImageSide
        #expect(ToolCatalog.longestViewReply > side * side * 4 * 4 / 3 + ToolCatalog.longestStructuredResult * 6)
    }

    @Test("An answer from the view with neither a result nor an error is a failure, not an empty result")
    func answerWithoutResult() async {
        let view = FakeView { request in
            request.path == "/mcp"
                ? FakeView.reply(200, #"{"jsonrpc":"2.0","id":1}"#) : FakeView.reply(200, FakeView.metadata)
        }
        let output = await call("atlas_list_tools", on: view)
        #expect(output.isError)
        #expect(output.text.contains("neither a result nor an error"))
    }

    @Test("atlas_update relays a changing tool and refuses a reading one")
    func updates() async {
        let view = FakeView.healthy(callResult: #"{"content":[{"type":"text","text":"created 7"}]}"#)
        let output = await call(
            "atlas_update", ["tool": .string("chart_create"), "arguments": .object(["layoutId": .string("a")])], on: view)
        #expect(!output.isError)
        #expect(output.text == receiptLine("chart_create") + "\n\ncreated 7")
        let sent = view.requests.last?.body?.objectValue?["params"]?.objectValue
        #expect(sent?["name"]?.stringValue == "chart_create")
        #expect(sent?["arguments"]?.objectValue?["layoutId"]?.stringValue == "a")
        let refused = await call("atlas_update", ["tool": .string("data_query")], on: view)
        #expect(refused.isError)
        #expect(refused.text.contains("Use atlas_call for it"))
        #expect(!view.requests.contains { $0.path == "/mcp" && $0.body?.objectValue?["method"]?.stringValue == "tools/call" && $0.body?.objectValue?["params"]?.objectValue?["name"]?.stringValue == "data_query" })
    }

    @Test("The view's tools are sorted into readers and changers, and an unknown one is a changer")
    func classification() {
        let reading = [
            "data_schema", "data_query", "app_state_get", "column_style_list", "column_style_get",
            "column_style_schema", "chart_spec_schema", "chart_state_schema", "chart_list", "chart_get_spec",
            "chart_get_state", "layout_spec_schema", "layout_list", "layout_get_current", "layout_get",
            "chart_screenshot_get", "app_screenshot_get", "best_practices",
        ]
        let changing = [
            "column_style_set", "chart_set_spec", "chart_set_state", "chart_clear_state", "chart_create",
            "chart_remove", "layout_set_current", "layout_set", "layout_set_order", "layout_create",
            "layout_remove", "something_new",
        ]
        for name in reading { #expect(!ViewToolPolicy.changesView(name), "\(name)") }
        for name in changing { #expect(ViewToolPolicy.changesView(name), "\(name)") }
    }

    @Test("An unknown tool of this server is an error, and nothing is sent")
    func unknownTool() async {
        let view = FakeView.healthy()
        #expect(await call("atlas_nope", on: view).isError)
        #expect(view.requests.isEmpty)
    }
}

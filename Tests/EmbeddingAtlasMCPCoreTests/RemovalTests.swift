import Foundation
import Synchronization
import Testing

@testable import EmbeddingAtlasMCPCore

final class ChartStore: Sendable {
    private let held: Mutex<[(id: String, title: String)]>

    init(_ charts: [(id: String, title: String)]) { held = Mutex(charts) }

    var all: [(id: String, title: String)] { held.withLock { $0 } }

    func remove(_ id: String?) { held.withLock { $0.removeAll { $0.id == id } } }
}

final class ChartView: Sendable {
    private let store: ChartStore
    let view: FakeView

    init(charts: [(id: String, title: String)], removesForReal: Bool = true, offering: Set<String> = ["chart_list", "chart_remove", "chart_clear_state"], answer: String? = nil) {
        let store = ChartStore(charts)
        self.store = store
        let listing = """
            {"name":"chart_list","description":"List charts","inputSchema":{"type":"object","properties":{"layoutId":{"type":"string"}},"required":["layoutId"]}}
            """
        let removal = """
            {"name":"chart_remove","description":"Remove a chart","inputSchema":{"type":"object","properties":{"chartId":{"type":"string"},"layoutId":{"type":"string"}}}}
            """
        let clearing = """
            {"name":"chart_clear_state","description":"Clear a chart's state","inputSchema":{"type":"object","properties":{"chartId":{"type":"string"}}}}
            """
        let offered = [("chart_list", listing), ("chart_remove", removal), ("chart_clear_state", clearing)]
            .filter { offering.contains($0.0) }.map(\.1).joined(separator: ",")
        let removes = removesForReal
        self.view = FakeView { request in
            switch request.path {
            case "/data/metadata.json":
                return FakeView.reply(200, FakeView.metadata)
            case "/mcp":
                let message = request.body?.objectValue
                let method = message?["method"]?.stringValue
                if method == "tools/list" {
                    return FakeView.reply(200, #"{"jsonrpc":"2.0","id":1,"result":{"tools":[\#(offered)]}}"#)
                }
                let params = message?["params"]?.objectValue
                let name = params?["name"]?.stringValue
                let arguments = params?["arguments"]?.objectValue ?? [:]
                switch name {
                case "chart_list":
                    let rows = store.all.map { #"{"id":"\#($0.id)","title":"\#($0.title)","layoutId":"main"}"# }
                    let text = "[" + rows.joined(separator: ",") + "]"
                    let escaped = String(decoding: try JSONEncoder().encode(Value.string(text)), as: UTF8.self)
                    return FakeView.reply(200, #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":\#(escaped)}]}}"#)
                case "chart_remove":
                    if removes {
                        store.remove(arguments["chartId"]?.stringValue)
                    }
                    let text = answer.map { String(decoding: (try? JSONEncoder().encode(Value.string($0))) ?? Data(), as: UTF8.self) } ?? "\"removed\""
                    return FakeView.reply(200, #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":\#(text)}]}}"#)
                default:
                    return FakeView.reply(200, #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"done"}]}}"#)
                }
            default:
                return FakeView.reply(404, "{}")
            }
        }
    }

    var remaining: [String] { store.all.map(\.id) }

    func calls(of name: String) -> [FakeView.Request] {
        view.requests.filter {
            $0.body?.objectValue?["method"]?.stringValue == "tools/call"
                && $0.body?.objectValue?["params"]?.objectValue?["name"]?.stringValue == name
        }
    }
}

@Suite("Removing from the view")
struct RemovalTests {

    private static let charts = [(id: "c1", title: "Clusters by topic"), (id: "c2", title: "Rows per year")]

    private func remove(
        _ arguments: [String: Value], on chart: ChartView
    ) async -> ToolOutput {
        await call("atlas_delete", arguments, on: chart.view)
    }

    private static func removal(
        name: String = "Clusters by topic", id: String = "c1", confirm: Bool = true, tool: String = "chart_remove"
    ) -> [String: Value] {
        [
            "tool": .string(tool), "arguments": .object(["chartId": .string(id), "layoutId": .string("main")]),
            "expected_name": .string(name), "confirm": .bool(confirm),
        ]
    }

    @Test("Without confirm=true nothing is sent to the view, not even a read")
    func needsConfirmation() async {
        let chart = ChartView(charts: Self.charts)
        for refusal in [Self.removal(confirm: false), Self.removal().filter { $0.key != "confirm" }] {
            let output = await remove(refusal, on: chart)
            #expect(output.isError)
            #expect(output.text.contains("confirm=true"))
            #expect(output.text.contains("Nothing was changed"))
        }
        #expect(chart.view.requests.isEmpty)
        #expect(chart.remaining == ["c1", "c2"])
    }

    @Test("A refused removal is logged under the name the caller gave, not under the name of a tool")
    func refusedUnderTheExpectedName() async throws {
        let chart = ChartView(charts: Self.charts)
        let log = LogLines()
        let handler = EmbeddingAtlasMCPServer.handler(tools: AtlasTools(connection: chart.view), log: log.append)
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"atlas_delete","arguments":{"tool":"chart_remove","arguments":{"chartId":"c1"},"expected_name":"Clusters by topic"}}}"#)
        let ending = try #require(try JSONDecoder().decode(Value.self, from: Data(log.lines[1].utf8)).objectValue)
        #expect(ending["outcome"]?.stringValue == "failed")
        #expect(ending["objects"]?.arrayValue?.first?.objectValue?["name"]?.stringValue == "Clusters by topic")
    }

    @Test("Without expected_name nothing is sent to the view")
    func needsAName() async {
        let chart = ChartView(charts: Self.charts)
        let output = await remove(Self.removal().filter { $0.key != "expected_name" }, on: chart)
        #expect(output.isError)
        #expect(output.text.contains("expected_name"))
        #expect(chart.view.requests.isEmpty)
    }

    @Test("A name that is not the object's present name changes nothing and gives both names")
    func mismatch() async {
        let chart = ChartView(charts: Self.charts)
        let output = await remove(Self.removal(name: "Rows per year"), on: chart)
        #expect(output.isError)
        #expect(output.failure == "ToolError.nameMismatch")
        #expect(output.text.contains("The chart is named 'Clusters by topic', not 'Rows per year'. Nothing was changed."))
        #expect(output.objects == [TouchedObject(name: "Clusters by topic", identifier: "c1")])
        #expect(chart.calls(of: "chart_remove").isEmpty)
        #expect(chart.remaining == ["c1", "c2"])
    }

    @Test("The present name is matched ignoring letter case and surrounding spaces, and the removal is read back")
    func removes() async {
        let chart = ChartView(charts: Self.charts)
        let output = await remove(Self.removal(name: "  CLUSTERS BY topic "), on: chart)
        #expect(!output.isError)
        #expect(chart.remaining == ["c2"])
        #expect(output.objects == [TouchedObject(name: "Clusters by topic", identifier: "c1")])
        #expect(output.text.hasPrefix(receiptLine("chart_remove")))
        #expect(output.text.contains("It acted on the chart 'Clusters by topic' (c1). This server cannot undo it."))
        #expect(output.text.contains("Read back: chart_list no longer shows it."))
        #expect(output.text.hasSuffix("removed"))
        let sent = chart.calls(of: "chart_remove").first?.body?.objectValue?["params"]?.objectValue?["arguments"]?.objectValue
        #expect(sent?["chartId"]?.stringValue == "c1")
    }

    @Test("Only the list's own arguments are passed to the list tool")
    func listArguments() async {
        let chart = ChartView(charts: Self.charts)
        _ = await remove(Self.removal(), on: chart)
        let listing = chart.calls(of: "chart_list").first?.body?.objectValue?["params"]?.objectValue?["arguments"]?.objectValue
        #expect(listing == ["layoutId": .string("main")])
    }

    @Test("A removal the view accepted but the list still shows is reported as not done")
    func notRemoved() async {
        let chart = ChartView(charts: Self.charts, removesForReal: false)
        let output = await remove(Self.removal(), on: chart)
        #expect(output.isError)
        #expect(output.failure == "RemovalNotSeen")
        #expect(output.text.contains("chart_list still shows it, so it was not removed."))
    }

    @Test("A clear is not claimed to be read back")
    func clear() async {
        let chart = ChartView(charts: Self.charts)
        let output = await remove(Self.removal(tool: "chart_clear_state"), on: chart)
        #expect(!output.isError)
        #expect(output.text.contains("was not read back"))
        #expect(!output.text.contains("no longer shows it"))
        #expect(chart.calls(of: "chart_clear_state").count == 1)
    }

    @Test("A clear whose arguments lack what the list tool requires says so, and list_arguments supplies it")
    func listArgumentsForAClear() async {
        let chart = ChartView(charts: Self.charts)
        let bare: [String: Value] = [
            "tool": .string("chart_clear_state"), "arguments": .object(["chartId": .string("c1")]),
            "expected_name": .string("Clusters by topic"), "confirm": .bool(true),
        ]
        let refused = await remove(bare, on: chart)
        #expect(refused.failure == "ToolError.presentNameUnreadable")
        #expect(refused.text.contains("chart_list needs layoutId, which neither arguments nor list_arguments holds"))
        #expect(chart.calls(of: "chart_clear_state").isEmpty)
        var supplied = bare
        supplied["list_arguments"] = .object(["layoutId": .string("main")])
        let output = await remove(supplied, on: chart)
        #expect(!output.isError)
        #expect(output.objects == [TouchedObject(name: "Clusters by topic", identifier: "c1")])
        let listing = chart.calls(of: "chart_list").first?.body?.objectValue?["params"]?.objectValue?["arguments"]?.objectValue
        #expect(listing == ["layoutId": .string("main")])
        #expect(chart.calls(of: "chart_clear_state").count == 1)
    }

    @Test("An identifier the list does not show, or a view without a list tool, changes nothing")
    func unreadableName() async {
        let chart = ChartView(charts: Self.charts)
        let unknown = await remove(Self.removal(id: "zz"), on: chart)
        #expect(unknown.isError)
        #expect(unknown.failure == "ToolError.presentNameUnreadable")
        #expect(unknown.text.contains("Nothing was changed"))
        #expect(chart.calls(of: "chart_remove").isEmpty)
        let bare = ChartView(charts: Self.charts, offering: ["chart_remove"])
        let without = await remove(Self.removal(), on: bare)
        #expect(without.failure == "ToolError.presentNameUnreadable")
        #expect(without.text.contains("offers no chart_list"))
        #expect(bare.calls(of: "chart_remove").isEmpty)
    }

    @Test("An answer too long to return does not lose the receipt of what was removed")
    func receiptSurvivesALongAnswer() async {
        let chart = ChartView(charts: Self.charts, answer: "{\"detail\":\"" + String(repeating: "x", count: ToolCatalog.longestStructuredResult) + "\"}")
        let output = await remove(Self.removal(), on: chart)
        #expect(output.isError)
        #expect(chart.remaining == ["c2"])
        #expect(output.text.contains("It acted on the chart 'Clusters by topic' (c1)."))
        #expect(output.text.contains("Read back: chart_list no longer shows it."))
        #expect(output.text.contains("The view ran the tool, so do not repeat the call"))
        #expect(output.objects == [TouchedObject(name: "Clusters by topic", identifier: "c1")])
    }

    @Test("Each door runs only the kind of view tool it is for, and names the right one")
    func doors() async {
        let chart = ChartView(charts: Self.charts)
        let update = await call("atlas_update", ["tool": .string("chart_remove")], on: chart.view)
        #expect(update.isError)
        #expect(update.text.contains("removes or clears something in the view"))
        #expect(update.text.contains("Use atlas_delete for it"))
        let reading = await call("atlas_call", ["tool": .string("chart_clear_state")], on: chart.view)
        #expect(reading.text.contains("Use atlas_delete for it"))
        let wrong = await remove(Self.removal(tool: "chart_create"), on: chart)
        #expect(wrong.text.contains("Use atlas_update for it"))
        let reads = await remove(Self.removal(tool: "data_query"), on: chart)
        #expect(reads.text.contains("Use atlas_call for it"))
        #expect(chart.calls(of: "chart_remove").isEmpty)
        #expect(chart.calls(of: "chart_clear_state").isEmpty)
        #expect(chart.calls(of: "chart_create").isEmpty)
        #expect(chart.calls(of: "data_query").isEmpty)
    }

    @Test("A port that does not answer as a view is never sent a tool call")
    func notAView() async {
        let imposter = FakeView { request in
            FakeView.reply(200, #"{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}"#)
        }
        for name in ["atlas_call", "atlas_update", "atlas_list_tools"] {
            let arguments: [String: Value] = name == "atlas_list_tools" ? [:] : ["tool": .string(name == "atlas_update" ? "chart_create" : "data_query")]
            let output = await call(name, arguments, on: imposter)
            #expect(output.isError, Comment(rawValue: name))
            #expect(output.text.contains("not an Embedding Atlas view"), Comment(rawValue: name))
        }
        let deleting = await call("atlas_delete", ["tool": .string("chart_remove"), "expected_name": .string("x"), "confirm": .bool(true)], on: imposter)
        #expect(deleting.text.contains("not an Embedding Atlas view"))
        #expect(imposter.requests.allSatisfy { $0.path == "/data/metadata.json" })
    }

    @Test("An exported site or a view without its MCP option is refused before any tool call")
    func noEndpoint() async {
        let exported = FakeView { _ in FakeView.reply(200, #"{"props":{"data":{}},"isStatic":true}"#) }
        let output = await call("atlas_call", ["tool": .string("data_query")], on: exported)
        #expect(output.text.contains("exported Embedding Atlas site"))
        let bare = FakeView { _ in FakeView.reply(200, #"{"props":{"data":{}}}"#) }
        let other = await call("atlas_update", ["tool": .string("chart_create")], on: bare)
        #expect(other.text.contains("started without its MCP option"))
        #expect(bare.requests.allSatisfy { $0.path == "/data/metadata.json" })
    }

    @Test("The log says what was removed before it acts and after, under the names the person knows")
    func logged() async throws {
        let chart = ChartView(charts: Self.charts)
        let log = LogLines()
        let handler = EmbeddingAtlasMCPServer.handler(tools: AtlasTools(connection: chart.view), log: log.append)
        let arguments = #"{"tool":"chart_remove","arguments":{"chartId":"c1","layoutId":"main"},"expected_name":"Clusters by topic","confirm":true}"#
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"atlas_delete","arguments":\#(arguments)}}"#)
        #expect(log.lines.count == 2)
        let beginning = try #require(try JSONDecoder().decode(Value.self, from: Data(log.lines[0].utf8)).objectValue)
        let ending = try #require(try JSONDecoder().decode(Value.self, from: Data(log.lines[1].utf8)).objectValue)
        #expect(beginning["phase"]?.stringValue == "begin")
        #expect(beginning["effect"]?.stringValue == "delete")
        #expect(beginning["objects"]?.arrayValue?.first?.objectValue?["name"]?.stringValue == "Clusters by topic")
        #expect(ending["outcome"]?.stringValue == "done")
        #expect(ending["objects"]?.arrayValue?.first?.objectValue?["identifier"]?.stringValue == "c1")
        #expect(!log.lines.joined().contains("removed"))
    }

    @Test("Names are the view tool's and its address, so a read or a change can be followed in the log")
    func namedObjects() async {
        let view = FakeView.healthy()
        let reading = await call("atlas_call", ["tool": .string("data_query"), "port": .int(5100)], on: view)
        #expect(reading.objects == [TouchedObject(name: "data_query", identifier: "127.0.0.1:5100")])
        let listing = await call("atlas_list_tools", [:], on: view)
        #expect(listing.objects.map(\.name) == ["app_screenshot_get", "chart_create", "data_query"])
        #expect(listing.objects.allSatisfy { $0.identifier == "127.0.0.1:5055" })
        let status = await call("atlas_status", [:], on: view)
        #expect(status.objects.isEmpty)
        let refused = await call("atlas_call", ["tool": .string("chart_create")], on: view)
        #expect(refused.objects == [TouchedObject(name: "chart_create", identifier: "127.0.0.1:5055")])
    }
}

@Suite("Which of the view's tools read, change or remove")
struct PolicyTests {

    @Test("A name with a removing word removes, even beside a reading or a changing word")
    func removing() {
        for name in ["chart_remove", "layout_remove", "chart_clear_state", "chart_get_or_remove", "layout_set_and_delete", "table_drop"] {
            #expect(ViewToolPolicy.kind(of: name) == .removes, "\(name)")
        }
    }

    @Test("A name with a reading word and a writing verb changes, whichever verbs the view invents")
    func mixed() {
        for name in [
            "layout_get_and_reset", "data_query_save", "chart_get_apply", "chart_get_rename", "state_list_import",
            "layout_get_reorder", "chart_get_replace", "data_query_write",
        ] {
            #expect(ViewToolPolicy.kind(of: name) == .changes, "\(name)")
        }
    }

    @Test("A name with no known word is a change, and a plain reading name reads")
    func fallbacks() {
        #expect(ViewToolPolicy.kind(of: "chart") == .changes)
        #expect(ViewToolPolicy.kind(of: "ChartGet") == .changes)
        #expect(ViewToolPolicy.kind(of: "best_practices") == .reads)
        #expect(ViewToolPolicy.kind(of: "chart_get_spec") == .reads)
        #expect(ViewToolPolicy.kind(of: "app_screenshot_get") == .reads)
        #expect(ViewToolPolicy.kind(of: "data_query") == .reads)
    }
}

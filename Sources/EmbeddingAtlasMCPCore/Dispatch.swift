import Foundation
import Synchronization

public struct ToolReply: Sendable {
    public var content: [ToolOutput.Block]
    public var objects: [TouchedObject]
    public var count: Int?
    public var failure: String?

    public init(
        content: [ToolOutput.Block], objects: [TouchedObject], count: Int? = nil, failure: String? = nil
    ) {
        self.content = content
        self.objects = objects
        self.count = count
        self.failure = failure
    }

    public init(_ text: String, objects: [TouchedObject], count: Int? = nil) {
        self.init(content: [.text(text)], objects: objects, count: count)
    }
}

final class Subject: Sendable {
    private let held = Mutex<[TouchedObject]>([])
    var objects: [TouchedObject] { held.withLock { $0 } }
    func set(_ objects: [TouchedObject]) { held.withLock { $0 = objects } }
}

public struct AtlasTools: ToolHandler {
    @TaskLocal static var subject: Subject?

    private let connection: any ViewConnection

    public static let relayTimeout = Duration.seconds(45)
    public static let metadataTimeout = Duration.seconds(10)
    public static let callDeadline = Duration.seconds(90)

    private let deadline: Duration

    public init(connection: any ViewConnection, deadline: Duration = AtlasTools.callDeadline) {
        self.connection = connection
        self.deadline = deadline
    }

    public func handle(_ call: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let subject = Subject()
        let outcome = await Self.$subject.withValue(subject) {
            await Deadline.run(within: deadline) {
                do {
                    return Result<ToolReply, any Error>.success(try await self.run(call))
                } catch {
                    return .failure(error)
                }
            }
        }
        switch outcome {
        case .success(let reply)?:
            var output = ToolOutput(content: reply.content, objects: reply.objects, count: reply.count)
            output.failure = reply.failure
            return output
        case .failure(let error)?:
            return failure(error, tool: call.name, since: started, objects: subject.objects)
        case nil:
            let reads = ToolCatalog.all().first { $0.name == call.name }?.annotations.readOnlyHint == true
            let error = ToolError.timedOut(seconds: Int(deadline.components.seconds), changing: !reads)
            return failure(error, tool: call.name, since: started, objects: subject.objects)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let known = error as? ToolError ?? .viewFailed("the call failed inside this server")
        return ToolOutput(failure: Diagnostics.kind(of: known), text: known.message, objects: objects)
    }

    private func concerning(_ objects: TouchedObject...) {
        Self.subject?.set(objects)
    }

    private func address(_ port: Int) -> String { "\(LoopbackConnection.host):\(port)" }

    private func run(_ call: ToolCall) async throws -> ToolReply {
        guard let tool = ToolCatalog.all().first(where: { $0.name == call.name }) else {
            throw ToolError.unknownTool(call.name)
        }
        let arguments = Arguments(call.arguments)
        try arguments.requireOnly(ToolCatalog.argumentNames(of: tool))
        let port = try arguments.identifier(
            "port", default: ToolCatalog.defaultPort, in: ToolCatalog.portRange)
        switch call.name {
        case ToolCatalog.statusName: return try await status(port: port)
        case ToolCatalog.toolsName: return try await tools(arguments, port: port)
        case ToolCatalog.callName: return try await forward(arguments, port: port, kind: .reads)
        case ToolCatalog.updateName: return try await forward(arguments, port: port, kind: .changes)
        default: return try await remove(arguments, port: port)
        }
    }

    private func send(port: Int, path: ViewPath, body: Value?, timeout: Duration) async throws -> HTTPReply {
        let encoded = try body.map { try JSONEncoder().encode($0) }
        do {
            return try await connection.send(port: port, path: path, body: encoded, timeout: timeout)
        } catch ConnectionFailure.timedOut {
            throw ToolError.viewTimedOut(port: port)
        } catch ConnectionFailure.tooLong {
            throw ToolError.replyTooLong(limit: ToolCatalog.longestViewReply, ran: false)
        } catch {
            throw ToolError.viewUnreachable(port: port)
        }
    }

    func metadata(port: Int) async throws -> [String: Value] {
        let reply = try await send(
            port: port, path: .metadata, body: nil, timeout: Self.metadataTimeout)
        guard reply.status == 200,
            let fields = (try? JSONDecoder().decode(Value.self, from: reply.body))?.objectValue,
            fields["props"]?.objectValue != nil
        else {
            throw ToolError.notAView(port: port, status: reply.status)
        }
        return fields
    }

    private func requireLiveView(port: Int) async throws {
        let fields = try await metadata(port: port)
        if fields["isStatic"]?.boolValue == true { throw ToolError.exportedSite }
        if fields["mcp"] == nil { throw ToolError.noMCPEndpoint }
    }

    func relay(port: Int, method: String, parameters: Value? = nil) async throws -> [String: Value] {
        var message: [String: Value] = [
            "jsonrpc": .string("2.0"), "id": .int(1), "method": .string(method),
        ]
        if let parameters { message["params"] = parameters }
        let reply: HTTPReply
        do {
            reply = try await send(
                port: port, path: .mcp, body: .object(message), timeout: Self.relayTimeout)
        } catch ToolError.viewTimedOut {
            throw ToolError.tabNotAnswering
        }
        switch reply.status {
        case 200:
            guard let fields = (try? JSONDecoder().decode(Value.self, from: reply.body))?.objectValue
            else { throw ToolError.viewFailed("its answer was not JSON") }
            if let failure = fields["error"]?.objectValue {
                throw ToolError.viewFailed(failure["message"]?.stringValue ?? "no message")
            }
            guard let result = fields["result"]?.objectValue else {
                throw ToolError.viewFailed("its answer held neither a result nor an error")
            }
            return result
        case 503: throw ToolError.noTab
        case 408: throw ToolError.tabNotAnswering
        case 404, 405:
            if (try? await metadata(port: port))?["isStatic"]?.boolValue == true {
                throw ToolError.exportedSite
            }
            throw ToolError.noMCPEndpoint
        default: throw ToolError.viewFailed("HTTP \(reply.status)")
        }
    }

    func status(port: Int) async throws -> ToolReply {
        var lines = ["address: http://\(address(port))"]
        let metadata: [String: Value]
        do {
            metadata = try await self.metadata(port: port)
        } catch let error as ToolError {
            lines.append("view: none\n\n\(error.message)")
            return ToolReply(lines.joined(separator: "\n"), objects: [])
        }
        lines.append("view: up")
        let data = metadata["props"]?.objectValue?["data"]?.objectValue
        let projection = data?["projection"]?.objectValue
        var clipped = false
        func column(_ fields: [String: Value]?, _ key: String) -> String {
            guard let name = fields?[key]?.stringValue else { return "none" }
            let width = ToolCatalog.columnNameWidth
            guard name.count > width else { return name }
            clipped = true
            return String(name.prefix(width - 1)) + "…"
        }
        lines.append(
            "columns: projection x=\(column(projection, "x")), y=\(column(projection, "y")); "
                + "neighbours=\(column(data, "neighbors")); row id=\(column(data, "id")); "
                + "text=\(column(data, "text")); image=\(column(data, "image"))")
        let notices = clipped
            ? [
                Notice.clipped(
                    field: "A column name", width: ToolCatalog.columnNameWidth,
                    tool: "a query on the column catalogue through atlas_call")
            ]
            : []
        func answer() -> ToolReply {
            ToolReply(ToolStandard.withNotices(notices, lines.joined(separator: "\n")), objects: [])
        }
        if metadata["isStatic"]?.boolValue == true {
            lines.append("kind: exported site, with no MCP endpoint")
            return answer()
        }
        lines.append("kind: live view")
        guard metadata["mcp"] != nil else {
            lines.append("mcp endpoint: not enabled; the view was started without its MCP option")
            return answer()
        }
        do {
            _ = try await relay(port: port, method: "tools/list")
            lines.append("mcp endpoint: enabled, a browser tab is connected")
        } catch ToolError.noTab {
            lines.append("mcp endpoint: enabled, no browser tab has the view open")
        } catch ToolError.tabNotAnswering {
            lines.append(
                "mcp endpoint: enabled, a tab is connected but not answering (hidden or in the background?)")
        } catch let error as ToolError {
            lines.append("mcp endpoint: enabled, but listing its tools failed\n\n\(error.message)")
        }
        return answer()
    }

    private struct ToolRow {
        var name: String
        var line: String
        var clipped: Bool
    }

    private static func label(of kind: ViewToolKind) -> String {
        switch kind {
        case .reads: return ""
        case .changes: return " [changes the view]"
        case .removes: return " [removes from the view]"
        }
    }

    func tools(_ arguments: Arguments, port: Int) async throws -> ToolReply {
        try await requireLiveView(port: port)
        let listed = try await relay(port: port, method: "tools/list")["tools"]?.arrayValue ?? []
        if let wanted = try arguments.optionalString("name") {
            try arguments.refuse(["limit", "offset"], because: "it pages the list, which a call with name does not return")
            let window = try arguments.window()
            guard let tool = listed.first(where: { $0.objectValue?["name"]?.stringValue == wanted })?
                .objectValue
            else {
                throw ToolError.badArgument(
                    name: "name",
                    reason: "the view has no tool named \(ToolStandard.echo(wanted)); call atlas_list_tools without name to list them")
            }
            let schema = try tool["inputSchema"].map(Self.compact) ?? "{}"
            let text =
                "\(wanted) (\(ViewToolPolicy.kind(of: wanted).label)): \(tool["description"]?.stringValue ?? "")\ninput schema: \(schema)"
            let notices = arguments.notices
            return ToolReply(
                ToolStandard.fitting(window.maxCharacters) { size in
                    let part = ToolStandard.window(
                        of: text, characterOffset: window.characterOffset, maxCharacters: size)
                    return ToolStandard.withNotices(notices + [part.notice].compactMap { $0 }, part.text)
                }, objects: [TouchedObject(name: wanted, identifier: address(port))])
        }

        try arguments.refuse(
            ["character_offset", "max_characters"],
            because: "it windows the text of one tool, which only a call with name returns")
        let (limit, offset) = try arguments.page(
            defaultLimit: ToolCatalog.defaultToolLimit, limits: ToolCatalog.toolLimitRange)
        let rows = listed.enumerated().compactMap { index, entry -> (Int, ToolRow)? in
            guard let tool = entry.objectValue, let name = tool["name"]?.stringValue else { return nil }
            let names = (tool["inputSchema"]?.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
            let description = (tool["description"]?.stringValue ?? "")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let width = ToolCatalog.descriptionWidth
            let clipped = description.count > width
            let shown = clipped ? String(description.prefix(width - 1)) + "…" : description
            let mark = Self.label(of: ViewToolPolicy.kind(of: name))
            return (
                index,
                ToolRow(
                    name: name, line: "\(name)(\(names.joined(separator: ", ")))\(mark): \(shown)",
                    clipped: clipped)
            )
        }.sorted { ($0.1.name, $0.0) < ($1.1.name, $1.0) }.map(\.1)

        guard !rows.isEmpty else {
            return ToolReply(
                ToolStandard.withNotices(arguments.notices, "The view offers no tools."), objects: [])
        }
        let notices = arguments.notices
        var shownRows: [ToolRow] = []
        let text = ToolStandard.fitting(limit) { size in
            let page = Array(rows.dropFirst(offset).prefix(size))
            shownRows = page
            var all = notices
            if let position = Notice.page(
                offset: offset, count: page.count, total: rows.count, things: "tools")
            {
                all.append(position)
            }
            if page.contains(where: \.clipped) {
                all.append(
                    Notice.clipped(
                        field: "Description", width: ToolCatalog.descriptionWidth,
                        tool: "atlas_list_tools with name"))
            }
            return ToolStandard.withNotices(all, page.map(\.line).joined(separator: "\n"))
        }
        return ToolReply(
            text, objects: shownRows.map { TouchedObject(name: $0.name, identifier: address(port)) })
    }

    private struct ViewResult {
        var failed = false
        var blocks: [String] = []
        var images: [(data: String, mimeType: String)] = []
    }

    private func invoke(
        port: Int, tool: String, arguments: [String: Value], changing: Bool
    ) async throws -> ViewResult {
        let result: [String: Value]
        do {
            result = try await relay(
                port: port, method: "tools/call",
                parameters: .object(["name": .string(tool), "arguments": .object(arguments)]))
        } catch ToolError.tabNotAnswering where changing {
            throw ToolError.tabNotAnsweringDuringChange
        } catch ToolError.replyTooLong(let limit, _) where changing {
            throw ToolError.replyTooLong(limit: limit, ran: true)
        }

        var viewResult = ViewResult(failed: result["isError"]?.boolValue ?? false)
        for item in result["content"]?.arrayValue ?? [] {
            guard let block = item.objectValue else { continue }
            switch block["type"]?.stringValue {
            case "text":
                let text = block["text"]?.stringValue ?? ""
                if text.trimmingCharacters(in: .whitespaces).hasPrefix("{\"error\"") {
                    viewResult.failed = true
                }
                viewResult.blocks.append(text)
            case "image":
                if let data = block["data"]?.stringValue, let mimeType = block["mimeType"]?.stringValue {
                    viewResult.images.append((data, mimeType))
                }
            default:
                viewResult.blocks.append("[content of a kind this server does not relay]")
            }
        }
        return viewResult
    }

    private static func receipt(_ tool: String, port: Int) -> String {
        "Called \(ToolStandard.echo(tool)) on the view at http://\(LoopbackConnection.host):\(port), in the browser tab the view relays to, which may be the person's own screen."
    }

    func forward(_ arguments: Arguments, port: Int, kind: ViewToolKind) async throws -> ToolReply {
        let tool = try arguments.requiredString("tool")
        var forwarded = try arguments.object("arguments")
        let changing = kind == .changes
        let object = TouchedObject(name: tool, identifier: address(port))
        concerning(object)
        let actual = ViewToolPolicy.kind(of: tool)
        if actual != kind {
            throw ToolError.wrongTool(tool: tool, does: actual.does, use: actual.door)
        }
        if changing, forwarded["character_offset"] != nil {
            throw ToolError.badArgument(
                name: "arguments.character_offset",
                reason: "atlas_update has no character_offset, because asking again would repeat the change")
        }
        var nested: [String: Value] = [:]
        for name in ["character_offset", "max_characters"] {
            if let value = forwarded.removeValue(forKey: name) { nested[name] = value }
        }
        let reading = arguments.filling(in: nested)
        let window = try reading.window(offsetAllowed: !changing)

        try await requireLiveView(port: port)
        let result = try await invoke(port: port, tool: tool, arguments: forwarded, changing: changing)
        let notices = (changing ? [Self.receipt(tool, port: port)] : []) + reading.notices
        let shaped = try Self.shaped(result, window: window, notices: notices, changing: changing)
        return ToolReply(
            content: shaped.content, objects: [object], failure: result.failed ? "ViewToolFailed" : nil)
    }

    private struct Located {
        var name: String
        var identifier: String
    }

    private func readList(
        port: Int, tool: String, arguments: [String: Value], listArguments: [String: Value]
    ) async throws -> (family: String, values: [Value]) {
        let family = String(tool.split(separator: "_").first ?? "")
        let listName = "\(family)_list"
        let offered = try await relay(port: port, method: "tools/list")["tools"]?.arrayValue ?? []
        guard let entry = offered.first(where: { $0.objectValue?["name"]?.stringValue == listName })?.objectValue
        else {
            throw ToolError.presentNameUnreadable(tool: tool, reason: "the view offers no \(listName).")
        }
        let accepted = Set(entry["inputSchema"]?.objectValue?["properties"]?.objectValue?.keys.map { $0 } ?? [])
        let passed = arguments.filter { accepted.contains($0.key) }.merging(listArguments) { _, explicit in explicit }
        let required = entry["inputSchema"]?.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        if let missing = required.first(where: { passed[$0] == nil }) {
            throw ToolError.presentNameUnreadable(
                tool: tool,
                reason: "\(listName) needs \(missing), which neither arguments nor list_arguments holds. Pass it in list_arguments, for example {\"\(missing)\": \"…\"}.")
        }
        let result = try await invoke(port: port, tool: listName, arguments: passed, changing: false)
        let values = result.blocks.compactMap { try? JSONDecoder().decode(Value.self, from: Data($0.utf8)) }
        guard !result.failed, !values.isEmpty else {
            throw ToolError.presentNameUnreadable(tool: tool, reason: "\(listName) did not return a list.")
        }
        return (family, values)
    }

    private static func objects(in value: Value) -> [[String: Value]] {
        switch value {
        case .object(let fields): return [fields] + fields.values.flatMap { objects(in: $0) }
        case .array(let items): return items.flatMap { objects(in: $0) }
        default: return []
        }
    }

    private static func text(of value: Value) -> String? {
        switch value {
        case .string(let text): return text
        case .int(let number): return String(number)
        default: return nil
        }
    }

    private static func locate(in values: [Value], arguments: [String: Value], tool: String) throws -> Located? {
        var wanted: [String: Set<String>] = [:]
        for (key, value) in arguments {
            if let text = text(of: value) { wanted[text, default: []].insert(key) }
        }
        let named = values.flatMap { objects(in: $0) }.compactMap { fields -> (name: String, fields: [String: Value])? in
            guard let name = (fields["name"] ?? fields["title"])?.stringValue, !name.isEmpty else { return nil }
            return (name, fields)
        }
        var unique: [(located: Located, sameKey: Bool)] = []
        for (value, keys) in wanted {
            let holding = named.filter { entry in entry.fields.values.contains { text(of: $0) == value } }
            guard holding.count == 1, let only = holding.first else { continue }
            let key = only.fields.first { text(of: $0.value) == value }?.key ?? ""
            unique.append((Located(name: only.name, identifier: value), keys.contains(key)))
        }
        let preferred = unique.filter(\.sameKey)
        let chosen = preferred.isEmpty ? unique : preferred
        let distinct = Set(chosen.map { "\($0.located.identifier)\u{0}\($0.located.name)" })
        if distinct.count > 1 {
            throw ToolError.presentNameUnreadable(
                tool: tool, reason: "more than one object of the list matches the identifier.")
        }
        return chosen.first?.located
    }

    private static func shows(_ located: Located, in values: [Value]) -> Bool {
        values.flatMap { objects(in: $0) }.contains { fields in
            (fields["name"] ?? fields["title"])?.stringValue == located.name
                && fields.values.contains { text(of: $0) == located.identifier }
        }
    }

    func remove(_ arguments: Arguments, port: Int) async throws -> ToolReply {
        let tool = try arguments.requiredString("tool")
        let forwarded = try arguments.object("arguments")
        let expected = try arguments.expectedName()
        let listArguments = try arguments.object("list_arguments")
        let actual = ViewToolPolicy.kind(of: tool)
        guard actual == .removes else {
            throw ToolError.wrongTool(tool: tool, does: actual.does, use: actual.door)
        }
        guard try arguments.confirmation() else {
            throw ToolError.confirmationRequired(
                action: "Removing from the view",
                consequence: "It changes the browser tab, which may be the person's own screen, and this server cannot undo it.")
        }
        try await requireLiveView(port: port)

        let before = try await readList(port: port, tool: tool, arguments: forwarded, listArguments: listArguments)
        guard let located = try Self.locate(in: before.values, arguments: forwarded, tool: tool) else {
            throw ToolError.presentNameUnreadable(
                tool: tool,
                reason: "no \(before.family) in \(before.family)_list has the identifier given in arguments.")
        }
        let object = TouchedObject(name: located.name, identifier: located.identifier)
        concerning(object)
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed(expected).caseInsensitiveCompare(trimmed(located.name)) == .orderedSame else {
            throw ToolError.nameMismatch(kind: before.family, expected: expected, present: located.name)
        }

        let result = try await invoke(port: port, tool: tool, arguments: forwarded, changing: true)
        let words = Set(tool.split(separator: "_"))
        let removesObject = !words.isDisjoint(with: ["remove", "delete", "drop"])
        let subject = "the \(before.family) '\(ToolStandard.echo(located.name))' (\(ToolStandard.echo(located.identifier)))"
        var statement = "\(Self.receipt(tool, port: port)) It acted on \(subject). This server cannot undo it."
        var failure = result.failed ? "ViewToolFailed" : nil
        if removesObject, !result.failed {
            if let afterwards = try? await readList(port: port, tool: tool, arguments: forwarded, listArguments: listArguments) {
                let still = Self.shows(located, in: afterwards.values)
                statement += still
                    ? " Read back: \(before.family)_list still shows it, so it was not removed."
                    : " Read back: \(before.family)_list no longer shows it."
                if still { failure = "RemovalNotSeen" }
            } else {
                statement += " The list could not be read afterwards, so the removal was not read back."
            }
        } else if !result.failed {
            statement += " What a clear leaves behind was not read back: the view's answer follows."
        }
        do {
            let shaped = try Self.shaped(
                result, window: (0, ToolCatalog.defaultMaxCharacters), notices: [statement], changing: true)
            return ToolReply(content: shaped.content, objects: [object], failure: failure)
        } catch let error as ToolError {
            return ToolReply(
                content: [.text(statement + "\n\n" + error.message)], objects: [object],
                failure: Diagnostics.kind(of: error))
        }
    }

    private static func shaped(
        _ result: ViewResult, window: (characterOffset: Int, maxCharacters: Int),
        notices: [String], changing: Bool
    ) throws -> (content: [ToolOutput.Block], failed: Bool) {
        var notices = notices
        var images: [ToolOutput.Block] = []
        for (index, image) in result.images.enumerated() {
            if index >= ToolCatalog.maximumImages { continue }
            guard let fitted = ImageBounds.fit(base64: image.data) else {
                notices.append(
                    "The image the view returned could not be read or brought within \(ToolCatalog.longestImageSide) pixels and \(ToolCatalog.largestImageBytes) bytes, and was left out.")
                continue
            }
            if let notice = fitted.notice { notices.append(notice) }
            images.append(.image(data: fitted.data, mimeType: fitted.mimeType))
        }
        if result.images.count > ToolCatalog.maximumImages {
            notices.append(
                "Showing \(ToolCatalog.maximumImages) of \(result.images.count) images; the rest are not returned.")
        }

        let whole = result.blocks.joined(separator: "\n")
        var text: String
        if whole.isEmpty {
            text = images.isEmpty
                ? ToolStandard.withNotices(notices, "(the view returned no content)")
                : notices.joined(separator: "\n")
        } else if isStructured(result.blocks) {
            let size = whole.utf16.count
            guard size <= ToolCatalog.longestStructuredResult else {
                throw ToolError.structuredTooLong(
                    characters: size, limit: ToolCatalog.longestStructuredResult,
                    ran: changing && !result.failed)
            }
            text = ToolStandard.withNotices(notices, whole)
        } else {
            let total = whole.count
            let fixed = notices
            text = ToolStandard.fitting(window.maxCharacters) { size in
                if changing {
                    let shown = String(whole.prefix(size))
                    let cut = total > size ? [Notice.cutForGood(limit: size, total: total)] : []
                    return ToolStandard.withNotices(fixed + cut, shown)
                }
                let part = ToolStandard.window(
                    of: whole, characterOffset: window.characterOffset, maxCharacters: size)
                return ToolStandard.withNotices(fixed + [part.notice].compactMap { $0 }, part.text)
            }
        }
        return ((text.isEmpty ? [] : [.text(text)]) + images, result.failed)
    }

    static func isStructured(_ blocks: [String]) -> Bool {
        let filled = blocks.filter { !$0.allSatisfy(\.isWhitespace) }
        guard !filled.isEmpty else { return false }
        return filled.allSatisfy { block in
            guard let first = block.first(where: { !$0.isWhitespace }), first == "{" || first == "[" else {
                return false
            }
            return (try? JSONSerialization.jsonObject(with: Data(block.utf8))) != nil
        }
    }

    static func compact(_ value: Value) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

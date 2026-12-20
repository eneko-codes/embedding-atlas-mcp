import Foundation

public enum ToolCatalog {

    public static let statusName = "atlas_status"
    public static let toolsName = "atlas_list_tools"
    public static let callName = "atlas_call"
    public static let updateName = "atlas_update"
    public static let deleteName = "atlas_delete"

    public static let defaultPort = 5055
    public static let portRange = 1024...65535

    public static let offsetRange = 0...10_000_000

    public static let toolLimitRange = 1...50
    public static let defaultToolLimit = 25
    public static let descriptionWidth = 160

    public static let columnNameWidth = 80

    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage

    public static let longestStructuredResult = ToolStandard.longestResult - 1_000

    public static let maximumImages = 1
    public static let longestImageSide = 1568
    public static let largestImageBytes = 1_500_000
    static let smallestImageSide = 256

    public static let longestViewReply =
        longestImageSide * longestImageSide * 4 * 4 / 3 + longestStructuredResult * 6 + 100_000

    public static func all() -> [Tool] {
        [status, tools, call, update, delete]
    }

    static func argumentNames(of tool: Tool) -> [String] {
        guard case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [] }
        return properties.keys.sorted()
    }

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default fallback: Int)
        -> Value
    {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
            "default": .int(fallback),
        ])
    }

    private static let port = integer(
        "Port the view is served on at 127.0.0.1.", range: portRange, default: defaultPort)

    private static let toolLimit = integer(
        "Most tools to list.", range: toolLimitRange, default: defaultToolLimit)

    private static let offset = integer(
        "Tools to skip.", range: offsetRange, default: 0)

    private static let characterOffset = integer(
        "Characters of the text to skip.", range: offsetRange, default: 0)

    private static let maxCharacters = integer(
        "Most characters of text to return.", range: maxCharactersRange, default: defaultMaxCharacters)

    private static func argumentsArgument(_ description: String) -> Value {
        .object(["type": .string("object"), "description": .string(description)])
    }

    private static let reading = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let changing = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)

    private static let removing = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "View status",
        description: "Checks whether an Embedding Atlas view answers on this Mac and what state it is in.",
        inputSchema: object(properties: ["port": port]),
        annotations: reading, effect: .read, on: "view")

    static let tools = Tool(
        name: toolsName,
        title: "List the view's tools",
        description: "Lists the tools the running Embedding Atlas view offers, or reads one of them in full.",
        inputSchema: object(properties: [
            "name": string(
                "Name of one of the view's tools to read in full."),
            "limit": toolLimit,
            "offset": offset,
            "character_offset": characterOffset,
            "max_characters": maxCharacters,
            "port": port,
        ]),
        annotations: reading, effect: .read, on: "view tool")

    static let call = Tool(
        name: callName,
        title: "Call a reading tool of the view",
        description: "Calls one of the view's own tools that only reads, in the browser tab the view relays to.",
        inputSchema: object(
            properties: [
                "tool": string(
                    "Name of one of the view's tools that only reads."),
                "arguments": argumentsArgument("Arguments of the view's tool, as its input schema gives them."),
                "character_offset": characterOffset,
                "max_characters": maxCharacters,
                "port": port,
            ], required: ["tool"]),
        annotations: reading, effect: .read, on: "view tool")

    static let update = Tool(
        name: updateName,
        title: "Change what the view shows",
        description: "Calls one of the view's own tools that creates or changes a chart, layout or column style in the view's browser tab.",
        inputSchema: object(
            properties: [
                "tool": string(
                    "Name of one of the view's tools that creates or changes what it shows."),
                "arguments": argumentsArgument("Arguments of the view's tool, as its input schema gives them."),
                "max_characters": maxCharacters,
                "port": port,
            ], required: ["tool"]),
        annotations: changing, effect: .update, on: "chart, layout or column style",
        unconfirmedBecause:
            "An ordinary edit of a view the person can see: the earlier spec, state or style can be read with atlas_call before the call and set again, and removal has its own tool.")

    static let delete = Tool(
        name: deleteName,
        title: "Remove from the view",
        description: "Calls one of the view's own tools that removes or clears a chart, layout or chart state in the view's browser tab.",
        inputSchema: object(
            properties: [
                "tool": string(
                    "Name of one of the view's tools that removes or clears something."),
                "arguments": argumentsArgument(
                    "Arguments of the view's tool, including the identifier of the object to remove."),
                "expected_name": string("Present name of the object to remove, as the view's list tool shows it."),
                "list_arguments": .object([
                    "type": .string("object"),
                    "description": .string("Arguments for the view's list tool that reads the object's present name."),
                ]),
                "confirm": .object([
                    "type": .string("boolean"),
                    "description": .string("Acknowledges the removal."),
                ]),
                "port": port,
            ], required: ["tool", "expected_name", "confirm"]),
        annotations: removing, effect: .delete, on: "chart or layout")
}

public enum ViewToolKind: Sendable {
    case reads
    case changes
    case removes

    public var door: String {
        switch self {
        case .reads: return ToolCatalog.callName
        case .changes: return ToolCatalog.updateName
        case .removes: return ToolCatalog.deleteName
        }
    }

    public var does: String {
        switch self {
        case .reads: return "only reads"
        case .changes: return "changes what the view shows"
        case .removes: return "removes or clears something in the view"
        }
    }

    public var label: String {
        switch self {
        case .reads: return "only reads"
        case .changes: return "changes the view"
        case .removes: return "removes from the view"
        }
    }
}

public enum ViewToolPolicy {
    static let removing: Set<Substring> = ["remove", "clear", "delete", "drop"]
    static let changing: Set<Substring> = [
        "set", "create", "update", "add", "reset", "apply", "save", "load", "import", "insert",
        "write", "move", "rename", "reorder", "select", "open", "close", "replace", "upload", "run",
        "execute", "put", "post", "send", "restore", "revert", "duplicate", "copy", "paste",
    ]
    static let reading: Set<Substring> = ["get", "list", "schema", "query"]

    public static func kind(of toolName: String) -> ViewToolKind {
        let words = Set(toolName.split(separator: "_"))
        if !words.isDisjoint(with: removing) { return .removes }
        if !words.isDisjoint(with: changing) { return .changes }
        if toolName == "best_practices" { return .reads }
        return words.isDisjoint(with: reading) ? .changes : .reads
    }

    public static func changesView(_ toolName: String) -> Bool {
        kind(of: toolName) != .reads
    }
}

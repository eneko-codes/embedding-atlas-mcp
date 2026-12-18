import Foundation

public enum ToolError: Error {
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case viewUnreachable(port: Int)
    case notAView(port: Int, status: Int)
    case viewTimedOut(port: Int)
    case exportedSite
    case noMCPEndpoint
    case noTab
    case tabNotAnswering
    case wrongTool(tool: String, does: String, use: String)
    case confirmationRequired(action: String, consequence: String)
    case nameMismatch(kind: String, expected: String, present: String)
    case presentNameUnreadable(tool: String, reason: String)
    case viewFailed(String)
    case unknownTool(String)
    case unknownArgument(name: String, others: Int, allowed: [String])
    case tabNotAnsweringDuringChange
    case timedOut(seconds: Int, changing: Bool)
    case structuredTooLong(characters: Int, limit: Int, ran: Bool)
    case replyTooLong(limit: Int, ran: Bool)
    public static let viewMessageWidth = 500

    public var message: String {
        switch self {
        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .viewUnreachable(let port):
            return """
                No Embedding Atlas view answers on this Mac at port \(port).

                This server only talks to 127.0.0.1. Either no view is being served, or it is \
                served on another port: pass that port. Starting a view is not something this \
                server can do.
                """

        case .notAView(let port, let status):
            return """
                Something answers at port \(port) on this Mac, but it is not an Embedding Atlas \
                view (HTTP \(status) for its metadata). Check the port.
                """

        case .viewTimedOut(let port):
            return "The view at port \(port) did not answer in time. Nothing was changed."

        case .exportedSite:
            return """
                This is an exported Embedding Atlas site, not a live view: it has no MCP \
                endpoint, so it has no tools to list or call. To read it with these tools, its \
                dataset file has to be served again as a live view with the MCP option.
                """

        case .noMCPEndpoint:
            return """
                This view was started without its MCP option, so it has no tools to list or \
                call. It has to be started again with that option.
                """

        case .noTab:
            return """
                No browser tab has this view open, so its MCP endpoint has nothing to relay to.

                Embedding Atlas runs its tools inside the browser page. Open the view in a \
                browser, keep that tab open and in front, and call again.
                """

        case .tabNotAnswering:
            return """
                A tab has this view open but did not answer in time.

                A tab that is hidden or in the background answers light calls and stalls on \
                queries and screenshots: have that tab brought to the front and call again. Do \
                not open a second tab: the view relays to the last one opened, and the charts \
                are in the first.
                """

        case .wrongTool(let tool, let does, let use):
            return "\(ToolStandard.echo(tool)) \(does), so this tool will not run it. Nothing was sent. Use \(use) for it."

        case .confirmationRequired(let action, let consequence):
            return """
                \(action) needs confirm=true. \(consequence) Nothing was changed.
                """

        case .nameMismatch(let kind, let expected, let present):
            return """
                The \(kind) is named '\(ToolStandard.echo(present))', not '\(ToolStandard.echo(expected))'. Nothing was changed.

                expected_name is compared ignoring letter case and surrounding spaces. If the identifier is the one meant, pass the name shown here; if not, read the view's list again.
                """

        case .presentNameUnreadable(let tool, let reason):
            return """
                The name of what \(ToolStandard.echo(tool)) would remove could not be read from the view: \(reason) Nothing was changed.

                Read the object with atlas_call, find the identifier and its name, and pass both: the identifier in the view tool's own arguments, the name as expected_name.
                """

        case .viewFailed(let reason):
            let clipped = reason.count > Self.viewMessageWidth
                ? String(reason.prefix(Self.viewMessageWidth)) + "…" : reason
            return "The view answered with an error: \(clipped)"

        case .unknownTool(let name):
            return """
                '\(ToolStandard.echo(name))' is not a tool of this server. It has atlas_status, \
                atlas_list_tools, atlas_call, atlas_update and atlas_delete.
                """

        case .unknownArgument(let name, let others, let allowed):
            let more = others > 0 ? " (and \(others) more)" : ""
            return """
                '\(ToolStandard.echo(name))'\(more) is not an argument of this tool. Allowed: \
                \(allowed.joined(separator: ", ")).
                """

        case .tabNotAnsweringDuringChange:
            return ToolError.tabNotAnswering.message + """


                The change may still have been made: read the view's state with atlas_call before \
                repeating it.
                """

        case .timedOut(let seconds, let changing):
            let effect = changing
                ? "The change may still have been made: read the view's state with atlas_call before repeating it."
                : "Nothing was changed."
            return """
                The call did not finish within \(seconds) seconds and was abandoned. \(effect)

                A tab that is hidden or in the background stalls on queries and screenshots: have \
                it brought to the front, and ask for less.
                """

        case .structuredTooLong(let characters, let limit, let ran):
            let effect = ran
                ? "The view ran the tool, so do not repeat the call; only its result is too long to return."
                : "Nothing was changed."
            return """
                The result is structured text (JSON) of \(characters) characters, longer than the \
                \(limit) a result may hold, and it cannot be cut without breaking it. \(effect)

                Narrow the view's own arguments so that it returns less: fewer columns or a LIMIT \
                in a query, one chart or layout instead of all. character_offset and \
                max_characters do not apply to it.
                """

        case .replyTooLong(let limit, let ran):
            let effect = ran
                ? "The view answered, so it ran the tool: do not repeat the call; only its answer is too long to read."
                : "Nothing was changed."
            return """
                The view's answer is longer than the \(limit) bytes this server reads of one \
                answer, so it was not read. \(effect)

                Narrow the view's own arguments so that it returns less: fewer columns or a LIMIT \
                in a query, one chart or layout instead of all. character_offset and \
                max_characters do not apply to it.
                """
        }
    }
}

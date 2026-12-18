# Sources

- `EmbeddingAtlasMCPCore/`: all the logic, so that the tests can import it. `MCPServer.swift` and `Value.swift` are the protocol, `Server.swift` the name, version and instructions, `ToolCatalog.swift` the four tools, `Dispatch.swift` what each does and the deadline of a call, `ImageBounds.swift` the limits on a screenshot, `ToolStandard.swift` the standard's limits, its notices and `Deadline`, which abandons a call at its time limit, `Arguments.swift` and `ToolError.swift` the checks on a call's arguments and the words of each refusal, `Diagnostics.swift` the log on stderr, `ViewConnection.swift` the only door to a view.
- `embedding-atlas-mcp/`: the launcher. An executable target cannot be imported by a test target, so it holds one line.

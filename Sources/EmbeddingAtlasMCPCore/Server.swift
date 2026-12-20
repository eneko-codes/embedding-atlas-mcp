import Foundation

public enum EmbeddingAtlasMCPServer {

    public static let name = "embedding-atlas-mcp"
    public static let version = "1.0.0"

    public static func run() async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(
                tools: AtlasTools(connection: LoopbackConnection()), log: CallLog(server: name).append))
    }

    public static func handler(
        tools: AtlasTools, log: @escaping @Sendable (String) -> Void
    ) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}

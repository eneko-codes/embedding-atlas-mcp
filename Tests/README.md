# Tests

Every test runs against invented data: `FakeView` and `ChartView`, views held in memory, `Pictures`, invented images, and `LoopbackServer`, a socket on 127.0.0.1 inside the test process that serves invented bytes. Nothing reaches a real view.

- `ProtocolTests`: the identity this server gives itself and a tool call, JSON text in and out.
- `ToolsTests`: each tool end to end.
- `RemovalTests`: `atlas_delete`, the doors, the object names in results and in the log, and which view tools read, change or remove.
- `LoopbackTests`: the server reaches 127.0.0.1 and nothing else, and a redirect is not followed.
- `CatalogueTests`: the advertised tools, their schemas and their hints.
- `VersionTests`: the manifest, the server constant and `Info.plist` agree.
- `BoundsTests`: the edges of the tool standard: pages, windows, structured text, images, deadline, and the texts the model reads.
- `DiagnosticsTests`: what may reach the stderr log.
- `MCPProtocolTests`, `ToolStandardTests`, `CallLogTests`, `UserHomeTests` and `RepositoryTests`: the shared files and the rules every repository keeps to (copies, the same in every server).

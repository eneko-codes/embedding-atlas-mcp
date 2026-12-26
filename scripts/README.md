# scripts

`pack.sh` builds the release binary for arm64, embeds and checks its `Info.plist`, signs it, and zips `extension/` into `dist/embedding-atlas-mcp.mcpb`. It needs nothing beyond what macOS and Xcode ship.

`check-sandbox.sh`, `check-tools.sh` and `prepare-icon.sh` are shared with the owner's other servers and run by `pack.sh`: the first checks the App Sandbox, the second the declarations of every tool, the third makes the extension's icon from the drawing.

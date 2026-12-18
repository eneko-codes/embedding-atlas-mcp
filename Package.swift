// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "embedding-atlas-mcp",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "EmbeddingAtlasMCPCore"),
        .executableTarget(
            name: "embedding-atlas-mcp",
            dependencies: ["EmbeddingAtlasMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "EmbeddingAtlasMCPCoreTests", dependencies: ["EmbeddingAtlasMCPCore"]),
    ]
)

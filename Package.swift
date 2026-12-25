// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Pulldown",
    platforms: [.macOS(.v15)],
    targets: [
        // Plans, checks, ffmpeg, queue and the Claude Code connection. No interface code.
        .target(name: "PulldownCore", path: "Sources/PulldownCore"),
        // The small MCP server Claude Code starts. It only passes plans to the core.
        .executableTarget(name: "pulldown-edit", dependencies: ["PulldownCore"], path: "Sources/PulldownEdit"),
        .executableTarget(
            name: "Pulldown",
            dependencies: ["PulldownCore"],
            path: "Sources/Pulldown",
            resources: [.copy("Resources/theme.json"), .copy("Resources/models.json")]
        ),
        .testTarget(name: "PulldownTests", dependencies: ["PulldownCore", "Pulldown"], path: "Tests/PulldownTests"),
    ],
    swiftLanguageModes: [.v5]
)

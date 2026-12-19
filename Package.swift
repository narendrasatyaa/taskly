
 // swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Taskly",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .systemLibrary(
            name: "CSQLite",
            path: "Sources/CSQLite"
        ),
        .executableTarget(
            name: "Taskly",
            dependencies: ["CSQLite"]
        )
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CursorUsageBar",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "CursorUsageBar", targets: ["CursorUsageBar"])
    ],
    targets: [
        .executableTarget(
            name: "CursorUsageBar",
            path: "Sources/CursorUsageBar"
        )
    ]
)

// swift-tools-version:5.7
// Easy Scan for macOS. Build with ./build.sh (needs Xcode or the Command Line Tools: xcode-select --install).
import PackageDescription

let package = Package(
    name: "EasyScan",
    platforms: [.macOS(.v12)],
    targets: [
        // Scanning, PDF writing, settings and file naming, shared by the app and the command line.
        .target(
            name: "EasyScanCore",
            linkerSettings: [.linkedFramework("ImageCaptureCore")]
        ),
        // The window. build.sh wraps it in "Easy Scan.app".
        .executableTarget(name: "EasyScanApp", dependencies: ["EasyScanCore"]),
        // The command line and MCP server: easyscan status | scan | mcp
        .executableTarget(name: "easyscan", dependencies: ["EasyScanCore"]),
    ]
)

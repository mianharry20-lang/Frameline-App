// swift-tools-version:5.10
// SBH - Shot by Haris – native macOS photo editor.
// Built by .github/workflows/mac-app.yml (or on a Mac: `cd mac && ./build.sh`).
import PackageDescription

let package = Package(
    name: "SBH",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "SBH", path: "Sources/SBH")
    ]
)

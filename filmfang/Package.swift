// swift-tools-version:5.10
// Filmfang – native macOS video editor (edit, colour grade, AI culling) by Shot by Haris.
// Built by .github/workflows/filmfang-mac.yml (or on a Mac: `cd filmfang && ./build.sh`).
import PackageDescription

let package = Package(
    name: "Filmfang",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Filmfang", path: "Sources/Filmfang")
    ]
)

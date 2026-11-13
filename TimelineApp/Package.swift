// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TimelineApp",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        // For the iPad app's Xcode project, which links the package by product
        .library(name: "TimelineCore", targets: ["TimelineCore"]),
        .library(name: "TimelineUI", targets: ["TimelineUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.0.0")
    ],
    targets: [
        // Model, YAML, renderer and parser: no AppKit, so the Mac app, both
        // Quick Look extensions and the iPad app share one copy.
        .target(
            name: "TimelineCore",
            dependencies: ["Yams"],
            path: "Sources/TimelineCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // SwiftUI shared by the Mac and iPad apps: the document type, event
        // editor, timeline settings and their controls.
        .target(
            name: "TimelineUI",
            dependencies: ["TimelineCore"],
            path: "Sources/TimelineUI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "TimelineApp",
            dependencies: ["TimelineCore", "TimelineUI", "llama"],
            path: "Sources/TimelineApp",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                // make app copies llama.framework into Contents/Frameworks
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        // llama.cpp (runs Gemma 4 for image import). Prebuilt upstream
        // release, so the SwiftPM-only build needs no Xcode or Metal compile.
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b12110/llama-b12110-xcframework.zip",
            checksum: "fca702506b04cba11c7f1226056371d16ddfa80e1248da979166a1eec36c415f"
        ),
        // Quick Look preview appex. The entry point is the extension
        // loader, not main.swift.
        .executableTarget(
            name: "TimelineQuickLook",
            dependencies: ["TimelineCore"],
            path: "Sources/TimelineQuickLook",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("QuickLookUI"),
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]),
            ]
        ),
        .executableTarget(
            name: "TimelineThumbnail",
            dependencies: ["TimelineCore"],
            path: "Sources/TimelineThumbnail",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("QuickLookThumbnailing"),
                .unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]),
            ]
        ),
    ]
)

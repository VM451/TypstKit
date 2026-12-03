// swift-tools-version: 6.4

import Foundation
import PackageDescription

// During development the XCFramework is built locally by
// scripts/build-xcframework.sh. Release publishing rewrites this manifest to
// point at a versioned URL + checksum instead (see scripts/release.sh).
let localXCFramework = "build/xcframework/TypstKitFFICore.xcframework"
let useLocal = FileManager.default.fileExists(
    atPath: URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent(localXCFramework)
        .path
)

let ffiCoreTarget: Target = useLocal
    ? .binaryTarget(name: "TypstKitFFICore", path: localXCFramework)
    : .binaryTarget(
        name: "TypstKitFFICore",
        url: "https://github.com/VM451/TypstKit/releases/download/0.1.0/TypstKitFFICore.xcframework.zip",
        checksum: "484cf9253399ebd95fb091927bd94b8b3f73dd86fd95e14d0d2a89e678935e14"
    )

let package = Package(
    name: "TypstKit",
    // visionOS is intentionally not declared yet: the XCFramework ships
    // no visionos slice (tier-3, requires nightly build-std), so declaring
    // it would mislead consumers into unbuildable configurations.
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "TypstKit", targets: ["TypstKit"])
    ],
    targets: [
        ffiCoreTarget,
        // Clang shim carrying the generated FFI header; the actual symbols
        // come from the TypstKitFFICore binary target.
        .target(
            name: "TypstKitFFIC",
            dependencies: ["TypstKitFFICore"],
            sources: ["src/dummy.c"],
            publicHeadersPath: "include"
        ),
        // UniFFI-generated Swift bindings. Kept in Swift 5 mode: the
        // generated code predates strict concurrency auditing.
        .target(
            name: "TypstKitFFI",
            dependencies: ["TypstKitFFIC"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Hand-written public API.
        .target(
            name: "TypstKit",
            dependencies: ["TypstKitFFI"],
            resources: [.copy("Resources/PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "TypstKitTests",
            dependencies: ["TypstKit"]
        )
    ]
)

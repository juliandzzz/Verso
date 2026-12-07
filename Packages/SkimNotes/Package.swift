// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SkimNotes",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .library(
            name: "SkimNotes",
            targets: ["SkimNotes"]
        ),
        .executable(
            name: "skimnotes",
            targets: ["skimnotes"]
        ),
        .executable(
            name: "skimpdf",
            targets: ["skimpdf"]
        )
    ],
    targets: [
        .target(
            name: "SkimNotes",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "skimnotes",
            dependencies: ["SkimNotes"],
            path: "Sources/skimnotes-cli",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "skimpdf",
            dependencies: [
                "SkimNotes"
            ],
            path: "Sources/skimpdf",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("PDFKit"),
                .linkedFramework("AppKit")
            ]
        )
    ]
)

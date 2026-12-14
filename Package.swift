// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Verso",
    defaultLocalization: "en",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(name: "Verso", targets: ["VersoApp"]),
        .library(name: "VersoEngine", targets: ["VersoEngine"]),
        .library(name: "VersoCanvas", targets: ["VersoCanvas"]),
    ],
    dependencies: [
        .package(path: "Packages/SkimNotes")
    ],
    targets: [
        .target(
            name: "CVersoCore",
            path: "Sources/CVersoCore",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include")
            ]
        ),
        .target(
            name: "VersoEngine",
            dependencies: [
                "CVersoCore",
                .product(name: "SkimNotes", package: "SkimNotes")
            ],
            path: "Sources/VersoEngine",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "VersoCanvas",
            dependencies: [
                "VersoEngine",
                .product(name: "SkimNotes", package: "SkimNotes")
            ],
            path: "Sources/VersoCanvas",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "VersoApp",
            dependencies: [
                "VersoEngine",
                "VersoCanvas",
                .product(name: "SkimNotes", package: "SkimNotes")
            ],
            path: "Sources/VersoApp",
            exclude: [
                "Resources/AppIcon.icon",
                "Resources/Info.plist",
                "Resources/Verso.entitlements"
            ],
            resources: [
                .copy("Resources/Icons")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Lcrates/verso-core/target/release",
                    "-lverso_core"
                ]),
                .linkedFramework("Cocoa"),
                .linkedFramework("PDFKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreImage"),
                .linkedFramework("Metal"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "VersoAppTests",
            dependencies: ["VersoApp", "VersoCanvas", "VersoEngine", .product(name: "SkimNotes", package: "SkimNotes")],
            linkerSettings: [.unsafeFlags(["-Lcrates/verso-core/target/release", "-lverso_core"])]
        ),
        .testTarget(
            name: "VersoEngineTests",
            dependencies: [
                "VersoEngine",
                .product(name: "SkimNotes", package: "SkimNotes")
            ],
            path: "Tests/VersoEngineTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Lcrates/verso-core/target/release",
                    "-lverso_core"
                ])
            ]
        ),
        .testTarget(
            name: "VersoCanvasTests",
            dependencies: [
                "VersoCanvas",
                "VersoEngine",
                .product(name: "SkimNotes", package: "SkimNotes")
            ],
            path: "Tests/VersoCanvasTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Lcrates/verso-core/target/release",
                    "-lverso_core"
                ])
            ]
        )
    ]
)

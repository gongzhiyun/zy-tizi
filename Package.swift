// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tizi",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Tizi", targets: ["Tizi"]),
        .executable(name: "TiziProxyHelper", targets: ["TiziProxyHelper"])
    ],
    targets: [
        .target(
            name: "TiziCore",
            path: "Sources/TiziCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "Tizi",
            dependencies: ["TiziCore"],
            path: "Sources/Tizi",
            exclude: ["AppIcon.icon/icon.json"],
            resources: [.copy("AppIcon.icon/Assets/Tizi.svg")]
        ),
        .executableTarget(
            name: "TiziProxyHelper",
            dependencies: ["TiziCore"]
        ),
        .testTarget(
            name: "TiziCoreTests",
            dependencies: ["TiziCore"],
            path: "Tests/TiziCoreTests"
        )
    ]
)

// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "DynamicWidgetKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DynamicWidgetKit", targets: ["DynamicWidgetKit"]),
        .library(name: "DynamicWidgetKitIntents", targets: ["DynamicWidgetKitIntents"]),
        .library(name: "OpenUIExecute", targets: ["OpenUIExecute"])
    ],
    dependencies: [
        .package(url: "https://github.com/thesysdev/openui.git", exact: "1.3.0")
    ],
    targets: [
        .target(name: "OpenUIExecute", dependencies: [
            .product(name: "OpenUILang", package: "openui")
        ], path: "Sources/OpenUIExecute"),
        .target(name: "DynamicWidgetKit", dependencies: [
            .product(name: "OpenUILang", package: "openui"),
            "OpenUIExecute"
        ], path: "Sources/DynamicWidgetKit", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "DynamicWidgetKitIntents", dependencies: [
            "DynamicWidgetKit"
        ], path: "Sources/DynamicWidgetKitIntents"),
        .testTarget(name: "DynamicWidgetKitTests", dependencies: [
            "DynamicWidgetKit",
            "OpenUIExecute",
            .product(name: "OpenUILang", package: "openui")
        ], path: "Tests/DynamicWidgetKitTests")
    ],
    swiftLanguageModes: [.v5]
)

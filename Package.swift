// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "DynamicWidgetKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DynamicWidgetKit", targets: ["DynamicWidgetKit"]),
        .library(name: "DynamicWidgetPreview", targets: ["DynamicWidgetPreview"])
    ],
    dependencies: [
        .package(url: "https://github.com/thesysdev/openui.git", exact: "1.3.0")
    ],
    targets: [
        .target(name: "DynamicWidgetKit", dependencies: [
            .product(name: "OpenUILang", package: "openui")
        ], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "DynamicWidgetPreview", dependencies: [
            "DynamicWidgetKit", .product(name: "OpenUI", package: "openui")
        ]),
        .testTarget(name: "DynamicWidgetKitTests", dependencies: ["DynamicWidgetKit"]),
        .testTarget(name: "DynamicWidgetPreviewTests", dependencies: ["DynamicWidgetPreview"])
    ],
    swiftLanguageModes: [.v5]
)

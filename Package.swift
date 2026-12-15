// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "DynamicWidgetKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "OpenUIExecute", targets: ["OpenUIExecute"])
    ],
    dependencies: [
        .package(url: "https://github.com/thesysdev/openui.git", exact: "1.3.0")
    ],
    targets: [
        .target(name: "OpenUIExecute", dependencies: [
            .product(name: "OpenUILang", package: "openui")
        ], path: "Sources/OpenUIExecute"),
        .testTarget(name: "DynamicWidgetKitTests", dependencies: [
            "OpenUIExecute",
            .product(name: "OpenUILang", package: "openui")
        ], path: "Tests/DynamicWidgetKitTests")
    ],
    swiftLanguageModes: [.v5]
)

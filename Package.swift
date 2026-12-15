// swift-tools-version: 6.4
import PackageDescription

// Core is platform-neutral and builds in the Swift 6 language mode. The targets that need Apple
// frameworks report strict-concurrency diagnostics as warnings until they are verified in Xcode.
let appleOnly: [SwiftSetting] = [.swiftLanguageMode(.v5), .enableUpcomingFeature("StrictConcurrency")]

let package = Package(
    name: "DynamicWidgetKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DynamicWidgetKit", targets: ["DynamicWidgetKit"]),
        .library(name: "DynamicWidgetKitIntents", targets: ["DynamicWidgetKitIntents"])
    ],
    dependencies: [
        .package(url: "https://github.com/thesysdev/openui.git", exact: "1.3.0")
    ],
    targets: [
        // Programs, the layout runtime, the typed node tree and SQLite persistence.
        .target(name: "DynamicWidgetCore", dependencies: [
            .product(name: "OpenUILang", package: "openui")
        ], linkerSettings: [.linkedLibrary("sqlite3")]),
        // The JavaScriptCore bridge that runs a program's actions.js.
        .target(name: "DynamicWidgetScript", dependencies: ["DynamicWidgetCore"], swiftSettings: appleOnly),
        // The SwiftUI renderer, the host that ties runtime, script and store together, and the catalog client.
        .target(name: "DynamicWidgetKit", dependencies: ["DynamicWidgetCore", "DynamicWidgetScript"],
                swiftSettings: appleOnly),
        // The App Intent that runs widget buttons. Link it to the widget extension only.
        .target(name: "DynamicWidgetKitIntents", dependencies: ["DynamicWidgetKit"], swiftSettings: appleOnly),
        .testTarget(name: "DynamicWidgetCoreTests", dependencies: ["DynamicWidgetCore"]),
        .testTarget(name: "DynamicWidgetKitTests", dependencies: ["DynamicWidgetKit"], swiftSettings: appleOnly)
    ],
    swiftLanguageModes: [.v6]
)

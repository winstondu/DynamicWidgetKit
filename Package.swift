// swift-tools-version:6.4
import Foundation
import CompilerPluginSupport
import PackageDescription

let lang = "OpenUI/packages/swift-lang"
let intelligentUI = "OpenUI/packages/libraries/intelligent-ui-swift"

let strict: [SwiftSetting] = ProcessInfo.processInfo.environment["OIU_STRICT"] == nil ? [] : [.treatAllWarnings(as: .error)]
let openUIAppFiles = [
    "API/OpenUIView.swift", "API/OpenUISetup.swift", "API/Typed/TypedActionHandlers.swift",
    "API/Typed/TypedToolHandlers.swift", "API/OpenUIAppExports.swift",
]
let intelligentUIAppFiles = [
    "Inputs/Form.swift", "Inputs/Input.swift", "Inputs/TextArea.swift", "Inputs/Select.swift",
    "Inputs/DatePicker.swift", "Inputs/Slider.swift", "Inputs/Timer.swift", "Play/Flashcard.swift",
    "Play/Celebration.swift", "IntelligentUILibrary.swift", "OpenUIIntelligentUIAppExports.swift",
]

// Core is platform-neutral and builds in the Swift 6 language mode. The targets that need Apple
// frameworks report strict-concurrency diagnostics as warnings until they are verified in Xcode.
let appleOnly: [SwiftSetting] = [.swiftLanguageMode(.v5), .enableUpcomingFeature("StrictConcurrency")]

let package = Package(
    name: "DynamicWidgetKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DynamicWidgetKit", targets: ["DynamicWidgetKit"]),
        .library(name: "DynamicWidgetKitIntents", targets: ["DynamicWidgetKitIntents"]),
        .library(name: "OpenUIApp", targets: ["OpenUIApp"]),
        .library(name: "OpenUIIntelligentUIApp", targets: ["OpenUIIntelligentUIApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax.git", "604.0.0"..<"700.0.0"),
    ],
    targets: [
        // packages/swift-lang
        .target(name: "OpenUILang", path: "\(lang)/Sources/OpenUILang", swiftSettings: [.swiftLanguageMode(.v5)]),
        .macro(name: "OpenUIMacros", dependencies: [
            .product(name: "SwiftSyntax", package: "swift-syntax"),
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
            .product(name: "SwiftDiagnostics", package: "swift-syntax"),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
        ], path: "\(lang)/Sources/OpenUIMacros"),
        .target(name: "OpenUI", dependencies: ["OpenUILang", "OpenUIMacros"], path: "\(lang)/Sources/OpenUI", exclude: openUIAppFiles),
        // packages/libraries/intelligent-ui-swift
        .target(name: "OpenUIIntelligentUI", dependencies: ["OpenUI", "OpenUILang"],
                path: "\(intelligentUI)/Sources/OpenUIIntelligentUI",
                exclude: intelligentUIAppFiles, resources: [.copy("Lucide")], swiftSettings: strict),

        .target(name: "OpenUIApp", dependencies: ["OpenUI"],
                path: "\(lang)/Sources/OpenUI", sources: openUIAppFiles),
        .target(name: "OpenUIIntelligentUIApp", dependencies: ["OpenUIApp", "OpenUI", "OpenUIIntelligentUI"],
                path: "\(intelligentUI)/Sources/OpenUIIntelligentUI", sources: intelligentUIAppFiles, swiftSettings: strict),

        .target(name: "DynamicWidgetCore", dependencies: ["OpenUILang"], linkerSettings: [.linkedLibrary("sqlite3")]),
        // The JavaScriptCore bridge that runs a program's actions.js.
        .target(name: "DynamicWidgetScript", dependencies: ["DynamicWidgetCore"], swiftSettings: appleOnly),
        // The SwiftUI renderer, the host that ties runtime, script and store together, and the catalog client.
        .target(name: "DynamicWidgetKit", dependencies: ["DynamicWidgetCore", "DynamicWidgetScript", "OpenUI", "OpenUIIntelligentUI"],
                swiftSettings: appleOnly),
        // The App Intent that runs widget buttons. Link it to the widget extension only.
        .target(name: "DynamicWidgetKitIntents", dependencies: ["DynamicWidgetKit"], swiftSettings: appleOnly),
        .testTarget(name: "DynamicWidgetCoreTests", dependencies: ["DynamicWidgetCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "DynamicWidgetKitTests", dependencies: ["DynamicWidgetKit", "DynamicWidgetCore", "DynamicWidgetScript", "OpenUI", "OpenUILang"], swiftSettings: appleOnly)
    ],
    swiftLanguageModes: [.v6]
)

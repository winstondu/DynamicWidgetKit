import AppIntents
import DynamicWidgetKit
import SwiftUI
import WidgetKit

struct WidgetIntentPackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [DynamicWidgetIntents.self] }
}

@main
struct DemoWidgets: WidgetBundle {
    init() { WidgetHost.register(Demo.host) }

    var body: some Widget {
        ConsoleWidget()
        DisplayWidget()
    }
}

import DynamicWidgetKit
import SwiftUI
import WidgetKit

@main
struct DemoWidgets: WidgetBundle {
    init() { WidgetHost.register { try Demo.host() } }

    var body: some Widget {
        ConsoleWidget()
        display
    }

    private var display: some Widget {
        // Demo.perWidgetState picks the intent with a Widget Instance picker; App Intents reads parameters at
        // build time, so a parameter cannot hide itself at runtime.
        let configuration = if #available(iOS 27, *) {
            Demo.perWidgetState
                ? WidgetBundleBuilder.buildLimitedAvailability(DisplayWidget<SelectWidgetInstanceIntent>())
                : WidgetBundleBuilder.buildLimitedAvailability(DisplayWidget<SelectWidgetIntent>())
        } else {
            WidgetBundleBuilder.buildLimitedAvailability(DisplayWidget<SelectDocumentIntent>())
        }
        return WidgetBundleBuilder.buildOptional(configuration)
    }
}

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
        let configuration = if #available(iOS 27, *) {
            WidgetBundleBuilder.buildLimitedAvailability(DisplayWidget<SelectWidgetIntent>())
        } else {
            WidgetBundleBuilder.buildLimitedAvailability(DisplayWidget<SelectDocumentIntent>())
        }
        return WidgetBundleBuilder.buildOptional(configuration)
    }
}

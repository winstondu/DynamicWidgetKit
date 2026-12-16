import DynamicWidgetCore
import OpenUI
import OpenUIIntelligentUI

/// The complete language available both at install time and on the widget's first frame.
enum KitLibrary {
    static let impure: Set<String> = ["Now", "Today", "Random", "Pick", "Shuffle"]
    static let openUI: Set<String> = [
        "Col", "Row", "Box", "Card", "Spacer", "Divider", "Text", "Title", "Caption", "Label", "Badge",
        "Icon", "Chart", "Button", "IconButton", "Pressable", "Checkbox", "RadioGroup", "SegmentedControl"
    ]

    static let library: OpenUILibrary = {
        let components: [any OpenUIComponentType.Type] = [
            KitWidget.self, KitTime.self, KitProgress.self, KitLayers.self
        ]
        let groups = [
            OpenUIGroup("Widget", components),
            OpenUIGroup("Layout", IntelligentUI.sharedLayout.filter { openUI.contains($0.openUIComponentName) }),
            OpenUIGroup("Text", IntelligentUI.sharedText.filter { openUI.contains($0.openUIComponentName) }),
            OpenUIGroup("Inputs", IntelligentUI.sharedInputs.filter { openUI.contains($0.openUIComponentName) }),
            OpenUIGroup("Media and data", IntelligentUI.sharedMedia.filter { openUI.contains($0.openUIComponentName) })
        ]
        return OpenUILibrary(
            root: KitWidget.self,
            components: groups.flatMap(\.components),
            componentGroups: groups,
            functions: IntelligentUI.functions.filter { !impure.contains($0.openUIFunction.name) },
            actions: [Execute.self]
        )
    }()

    // Compile the spec only once, including when several timeline entries arrive together.
    static let language = Result {
        try WidgetLanguage(specJSON: library.specJSON, functions: library.functionImplementations)
    }
}

extension WidgetLanguage {
    /// The widget library's component spec and deterministic functions, for headless evaluation.
    public static func kit() throws -> WidgetLanguage {
        try KitLibrary.language.get()
    }
}

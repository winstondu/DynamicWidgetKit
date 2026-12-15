import OpenUI
@_spi(OpenUIIntelligentUIParts) import OpenUIIntelligentUI
import SwiftUI

/// Overlays children in order, with the last child on top.
@OpenUIName("Layers")
@OpenUIComponent
struct KitLayers: View {
    var children: [OIUNode]
    var align: OIUAlign?

    var body: some View {
        let alignment = align ?? .start
        ZStack(alignment: Alignment(horizontal: alignment.horizontal, vertical: .center)) {
            ForEach(LayoutChild.items(children)) { item in
                item.draw().frame(maxWidth: alignment == .stretch ? .infinity : nil, alignment: .leading)
            }
        }
    }
}

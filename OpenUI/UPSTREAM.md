# OpenUI for Swift

The shared sources come from [thesysdev/openui at 59610d0](https://github.com/thesysdev/openui/tree/59610d094a9075381c594b40d3d3753655df537e), under the MIT licence in LICENSE. DynamicWidgetKit vendors packages/swift-lang and packages/libraries/intelligent-ui-swift at their upstream paths.

The shared package contains the renderer, snapshot API and components that can draw without a live session. The package in packages/ adds live controls, streaming and setup modifiers. It uses a relative dependency for local development. Apps using DynamicWidgetKit take OpenUIApp and OpenUIIntelligentUIApp from the kit itself to keep one copy of each module. The original subpackage check scripts refer to the former manifests. Run swift build and swift test from here and from packages/ instead.

## Compiler probe

Xcode 27 (Swift 6.4) built a scratch copy of the engine with the observable OpenUISession and an @OpenUIComponent exposed as SPI. A second target imported the SPI and constructed the session and referenced the generated component name inside another @OpenUIComponent. Both compiled. The split uses per-file SPI imports.

## Updating the pin

1. Start with clean checkouts of the old and new upstream revisions. Run Tools/drift.sh against the old one to reproduce the proposal patch.
2. Apply Tools/UPSTREAM.patch at the new upstream root and resolve any conflicts. Copy the two Swift trees, LICENSE and the two new manifests back into the kit. Exclude build directories and SwiftPM state.
3. Update the pin here and in the drift check. Give each changed path a reason in Tools/intended. Run the drift check against the new pristine checkout, inspect the patch, check manifests and run all three test suites.

## Integration notes

- Xcode 27 RC and Swift 6.4 built both packages, the generic iOS shared library and the DynamicWidgetKit graph. SwiftPM reports unhandled files for the explicit source lists that share directories. Tools/manifest-check.sh checks ownership in both graphs.
- The app suite passed all 391 tests. The shared tests passed with OPENUI_LANG_CORE pointing to packages/lang-core and OPENUI_REACT_LANG_PACKAGE_JSON pointing to the built packages/react-lang/package.json in the fork. Build its dependencies with pnpm --filter @openuidev/react-lang... build after installing the workspace.
- The parser exposes declared state names for install validation. An address step records whether an array position came from a dynamic list. Fixed layout children stay addressable on consecutive taps. The renderer and Core agreed on every example press in all three families. The tests exercise stale list refusal, repeat presses, field writes, and delivery for styled and inert buttons.
- The macOS 26 harness reads selectable text from NSTextField and focuses text inputs directly. On 1x displays it captures small glyphs at 2x and accounts for integral field bounds. Tooltip coordinates still use native resolution. Darwin Foundation truncated long scientific notation before its exponent, so precision12 requests 500 fractional digits for the 13 it examines.
- WidgetDemo passed on iOS 26.5. The simulator had no iOS 18 runtime. Its light and dark first frames showed the counter, checklist, and subway arrivals with white text on black. The progress bar uses SwiftUI shapes because ImageRenderer could not flatten the platform control. The snapshots exercise full-color, accented and vibrant environment values. ImageRenderer omits the Home Screen tint compositor.
- The extension measures text with Core Text and avoids a second UIHostingController. The 472,393-byte Lucide catalog decodes once on demand and caches parsed artwork. Physical-device memory pressure and Home Screen taps still need a device check.
- A scratch SwiftUI app resolved DynamicWidgetKit by local Git URL and linked both DynamicWidgetKit and OpenUIIntelligentUIApp. Xcode's standalone package listing resolved the parent package and exposed both app schemes.

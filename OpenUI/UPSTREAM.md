# OpenUI for Swift

The shared sources come from [thesysdev/openui at 59610d0](https://github.com/thesysdev/openui/tree/59610d094a9075381c594b40d3d3753655df537e), under the MIT licence in LICENSE. DynamicWidgetKit vendors packages/swift-lang and packages/libraries/intelligent-ui-swift at their upstream paths.

The shared package contains the renderer, snapshot API and components that can draw without a live session. The package in packages/ adds live controls, streaming and setup modifiers. It uses a relative dependency for local development. Apps using DynamicWidgetKit take OpenUIApp and OpenUIIntelligentUIApp from the kit itself to keep one copy of each module. The original subpackage check scripts refer to the former manifests. Run swift build and swift test from here and from packages/ instead.

## Compiler probe

Xcode 27 (Swift 6.4) built a scratch copy of the engine with the observable OpenUISession and an @OpenUIComponent exposed as SPI. A second target imported the SPI and constructed the session and referenced the generated component name inside another @OpenUIComponent. Both compiled. The split uses per-file SPI imports.

## Updating the pin

1. Start with clean checkouts of the old and new upstream revisions. Run Tools/drift.sh against the old one to reproduce the proposal patch.
2. Apply Tools/UPSTREAM.patch at the new upstream root and resolve any conflicts. Copy the two Swift trees, LICENSE and the two new manifests back into the kit. Exclude build directories and SwiftPM state.
3. Update the pin here and in the drift check. Give each changed path a reason in Tools/intended. Run the drift check against the new pristine checkout, inspect the patch, check manifests and run all three test suites.

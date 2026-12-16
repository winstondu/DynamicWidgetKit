# OpenUI Swift split and the DynamicWidgetKit switch: handoff plan

This document hands the work to an agent that has a Mac with Xcode. It was designed in a Linux-only session where no SwiftUI code could be compiled; this revision removes the workarounds that existed only for that reason and puts the compiler first.

## Why this work exists

DynamicWidgetKit draws server-defined widgets: a program arrives as OpenUI Lang text, JavaScript actions and a JSON state file, and the kit renders it in a WidgetKit extension and applies taps through App Intents. Until now the kit used only OpenUI's parser (`OpenUILang`) and carried its **own** SwiftUI renderer, its own component set and its own formatting functions. That duplicates what OpenUI's Swift package already has, and the two drift apart.

OpenUI's SwiftUI runtime cannot be used in a widget as shipped, for three reasons found in its sources:

1. **The first frame is empty.** `OpenUIView` builds its session in a task after the view appears. A widget is archived once per timeline entry and never runs that task.
2. **Presses are closures.** Components call `session.press` from `Button { }` closures. A widget can only use `Button(intent:)`, and the tap is handled later in a different process that has no view and no session.
3. **Some components need a live view** (text fields, pickers, sliders, timers, popovers, animation). They can never work in a widget.

None of that is a reason to keep two renderers. The engine, the layout and text components, the theme and the functions are all usable in a widget if three small seams are added. So the plan is:

- **Split OpenUI's Swift code in two.** A *shared* package holds everything that works in both an app and a widget. An *app* package depends on it and holds the rest (the streaming view, the setup modifiers, the live-only components). The owner intends to propose the same split upstream, so upstream files stay in place and edits are kept small and recorded.
- **Add three seams to the shared part:** a session that can be prepared synchronously and drawn as a snapshot; a stable *address* for every pressable element, resolvable without a view; and a *press delivery* setting that lets the host decide what a press becomes (a closure in an app, `Button(intent:)` in a widget, or nothing).
- **Switch the kit onto the shared renderer.** The kit deletes its own renderer, resolver, component table and formatting, and keeps what is specific to widgets: the store, the JavaScript bridge, the catalog client, validation before a timeline is saved, and applying a press headlessly in the intent process.

The cost is a breaking layout language (kit version 5) and loss of some control: look and feel now come from OpenUI's theme, so sections 4.6, 4.7 and 7 list exactly what authors lose.

## State of the repository at handoff

Branch `winston/widgetkit-simplify`, commit `8cfd751` or later.

- **Done:** `OpenUI/packages/swift-lang`, `OpenUI/packages/libraries/intelligent-ui-swift` and `OpenUI/LICENSE` are a byte-identical copy of `thesysdev/openui` main at `59610d094a9075381c594b40d3d3753655df537e` (checked with `diff -rq`, ignoring `.build` and the gitignored `Package.resolved`). Both upstream sub-manifests are still present.
- **Not started:** everything else in this plan. No manifest, seam, split, kit change, example, test or doc for version 5 exists. The root `Package.swift` still depends on `openui` `exact: "1.3.0"`.
- **The kit at this commit is version 4 and has never been built on Apple platforms.** `DynamicWidgetCore` and its 63 tests pass on Linux. `DynamicWidgetScript`, `DynamicWidgetKit`, `DynamicWidgetKitIntents`, `DynamicWidgetKitTests` and `Examples/WidgetDemo` were written without a compiler. Several of those files survive the switch (`ProgramScript`, `ProgramNetwork`, `WidgetCatalog`, `WidgetHost`, the store, the demo's browser), so their compile errors are yours to find. Step 0 below does that first, so later errors can be attributed to the split.
- **Nothing in this plan has been compiled against SwiftUI.** Every claim about OpenUI's SwiftUI sources is from reading them. Line numbers refer to `59610d0`.

## Rules for the agent taking over

- Work only on branch `winston/widgetkit-simplify`. Do not open a pull request unless the owner asks. Do not push to `thesysdev/openui`.
- Keep upstream files byte-identical except for edits this plan calls for. Record every changed or added path under `OpenUI/` in `OpenUI/Tools/intended/<WP>.txt` with a one-line reason; `drift.sh` fails on anything unlisted. The owner will turn this into an upstream proposal, so small, explainable diffs matter more than elegance.
- Build after every work package. The compiler replaces the source-level checking tools of the earlier draft (a name-based boundary checker, Linux stand-in modules, sliced test files). Do not build those.
- Where this plan and the compiler disagree, the compiler wins. Choose the smallest change that keeps the plan's intent, and write the deviation into `OpenUI/UPSTREAM.md`.
- The decisions in section 7 are settled as recommended. Raise them again only if a build result contradicts one.
- A widget's render must stay pure: no `.task`, `onAppear`, `@State` changes during render, gestures or closure buttons on the widget delivery path.

## Evidence the design rests on

Six SwiftPM experiments were run on Linux with Swift 6.4.3 (X5 was a Linux-only stand-in and is dropped). Their directories are not available to you; each takes a few minutes to recreate, and X1, X6 and X7 decide the package layout, so rerun them on the Mac if a result looks wrong there.

| # | Experiment | Result | Effect on the plan |
|---|---|---|---|
| X1 | A package with a `.package(path:)` dependency, consumed by another package by git URL | **Refused.** By version: "depends on an unstable-version package". By branch: "depends on local package … not supported". | The kit's manifest cannot depend on the shared package by path. |
| X2 | The kit declares the vendored targets itself with `path:`, next to a nested `OpenUI/Package.swift` | Resolves and builds for a remote consumer. The nested manifest also builds on its own. | This is how the kit takes the code (§1.4). |
| X3 | Three manifests (shared, app with `.package(path: "..")` and `sources:`, kit) | All three build; the app target gets a harmless "unhandled files" warning. | The local-development layout works. |
| X4 | SPI imports | `@_exported import` covers the whole target, but **`@_spi` visibility is per file**. | Every file that uses SPI needs its own `@_spi(…) import` line. |
| X6 | Two packages in one graph that declare the same target name | `error: multiple packages … declare targets with a conflicting name`. | The app package and the kit can never be in one graph. The kit must declare the app targets itself (§1.4). |
| X7 | Two targets of **one** package with the same `path:`, split by `exclude:` and `sources:`, one depending on the other | Builds cleanly. | The kit can declare the shared and app targets over the same upstream folders. |

- `ChildKey` (Node.swift:103), `OpenUIView.init(session:)` (:65, :117) and `OpenUIFunctionDefinition.implementation` (TypedActions.swift:134) are internal.
- The only `package` symbols are `errorMessage` (Evaluator.swift:631) and `isBuiltinOrReservedCall` (Builtins.swift:69).
- `OpenUILibrary.init(root:components:componentGroups:functions:actions:tools:)` is public and takes metatypes.
- TypedActions.swift:149 is `// MARK: Typed handlers`, and TypedTools.swift:44 is `extension View {`.
- Shared code names app components in exactly three places: Pressable.swift:235-241, Popover.swift:75-77 and LayoutChildren.swift:166.
- New in this pass:
  - The `OIUNode`, `OIUColor` and `OIUAlign` prop types are internal (Types.swift:8-12, :27-31, :66).
  - `intelligentForegroundStyle` (ForegroundStyle.swift:13) and `onColor` (OnColor.swift:6) are internal.
  - `IntelligentTheme`, its `font` and `ink`, `ThemeColor.color` and `intelligentUIMode(_:)` (Theme.swift:342) are public.
  - The root theming (font, ink, CelebrationHost) applies only to a root `Col` (LayoutPanel.swift:44-60).
  - `StateStore.evaluationState` unwraps top-level `{value: …}` entries (StateStore.swift:48-66).
  - `SessionView` keys the root by `.id(root.id)` (SessionView.swift:70, :92).

---

**Reading order:** section 1 (layout), section 6 (work order), then sections 2 to 4 as each work package needs them. Section 5 is how to verify. Section 7 lists risks and settled decisions.

---
## 1. Layout, packages and module names

### 1.1 Directory layout (one new top-level directory, `OpenUI/`)

```
DynamicWidgetKit/
  Package.swift                      kit manifest: also declares the 4 shared and 2 app OpenUI targets by path (§1.4)
  OpenUI/                            vendored OpenUI main @59610d0 (MIT), upstream paths kept
    LICENSE                          upstream root LICENSE, verbatim
    UPSTREAM.md                      new: pin, what was taken, split rule, re-sync steps, local-dev-only note for packages/
    Package.swift                    upstream root-manifest path, new content: the SHARED package "openui"
    packages/
      Package.swift                  new: the APP package "openui-app" (depends on ".."), for local development only
      swift-lang/                    upstream tree minus Package.swift (Package.resolved is gitignored upstream and not vendored)
      libraries/intelligent-ui-swift/  upstream tree minus Package.swift
    Tools/                           new: drift.sh, manifest-check.sh, intended/<wp>.txt, spi-list.txt, UPSTREAM.patch
```

- Upstream files are not moved.
- Both upstream sub-manifests are deleted, and the deletions are recorded in `Tools/intended/`.
- `scripts/check.sh` is vendored verbatim and marked stale in UPSTREAM.md.

### 1.2 The split rule (decision)

- **The shared package** holds the engine, the widget-safe library, and every file those name.
- **The app package** holds the rest.
- **Cheap cuts only.** Where a shared file knows an app component only by name, the reference is cut with a small edit (§3.4).
- **Carousel and Popover stay shared but inert.** They compile and are not registered in `sharedLibrary`. Shared code reads them structurally (Pressable, LayoutChildren, ListItem), so moving them would cost about 43 more promotions (D2).
- **Queries stay shared and dormant.**

### 1.3 The packages

| Package (manifest, identity) | Targets (module) | Products | Depends on | Platforms / tools | Resources |
|---|---|---|---|---|---|
| **Shared**, `OpenUI/Package.swift`, identity `openui` | `OpenUILang` (Swift 5 mode), `OpenUIMacros` (macro), `OpenUI`, `OpenUIIntelligentUI` | `OpenUILang`, `OpenUI`, `OpenUIIntelligentUI` | swift-syntax `604.0.0..<700.0.0` | iOS 17, macOS 14, tools 6.4; `OIU_STRICT` → `.treatAllWarnings` as upstream | `OpenUIIntelligentUI`: `.copy("Lucide")` |
| **App**, `OpenUI/packages/Package.swift`, identity `packages`, name `openui-app` | `OpenUIApp` (path `swift-lang/Sources/OpenUI`, `sources:` 5 files), `OpenUIIntelligentUIApp` (path `libraries/intelligent-ui-swift/Sources/OpenUIIntelligentUI`, `sources:` 11 files) | `OpenUIApp`, `OpenUIIntelligentUIApp` | `.package(path: "..")` | same as shared | none (Lucide comes through the shared `Bundle.module`) |

Dependency graph (no cycles):

```
OpenUILang ─┐
OpenUIMacros┴→ OpenUI → OpenUIIntelligentUI                          (shared)
OpenUI → OpenUIApp → OpenUIIntelligentUIApp ← OpenUIIntelligentUI      (app)
OpenUILang → DynamicWidgetCore → DynamicWidgetScript
OpenUI + OpenUIIntelligentUI + Core + Script → DynamicWidgetKit → DynamicWidgetKitIntents   (kit)
```

- The widget extension links only DynamicWidgetKit and DynamicWidgetKitIntents, and those never import an app module (`manifest-check.sh` and a grep guard enforce this).

**Two packages, as the owner asked: access-level cost.**
- `package` access never crosses packages, so every internal declaration used from another package becomes `@_spi(<group>) public`. The same rule covers the kit, even though in the kit build all targets share one package: the code must also compile as the two standalone packages, and keeping one rule avoids two access levels per symbol.
- The counts (§3.7) are 13 engine declarations and 51 library declarations (47 for the app package plus 4 for the kit), plus members.
- The per-file SPI import lines are: 4 engine app files, 10 library app files and 4 kit files.
- The two existing `package` symbols in OpenUILang stay `package`, because OpenUILang and OpenUI always sit in one package.

### 1.4 How DynamicWidgetKit takes the code

X1 rules out a path dependency, and X6 rules out putting the app package in the same graph as the kit. So the kit's root manifest declares all six vendored targets itself and exports the app modules as products. This is the only way any app, WidgetDemo included, can use `OpenUIApp` or `OpenUIIntelligentUIApp` together with the kit. `OpenUI/packages/Package.swift` exists for local development and the upstream proposal only, and UPSTREAM.md says so.

```swift
// swift-tools-version:6.4
import PackageDescription
import CompilerPluginSupport

let lang = "OpenUI/packages/swift-lang/Sources"
let iui  = "OpenUI/packages/libraries/intelligent-ui-swift/Sources/OpenUIIntelligentUI"
/// Files of the OpenUI app package (OpenUI/packages/Package.swift); no widget links them.
let openUIAppFiles = ["API/OpenUIView.swift", "API/OpenUISetup.swift", "API/Typed/TypedActionHandlers.swift",
                      "API/Typed/TypedToolHandlers.swift", "API/OpenUIAppExports.swift"]
let intelligentUIAppFiles = ["Inputs/Form.swift", "Inputs/Input.swift", "Inputs/TextArea.swift", "Inputs/Select.swift",
                             "Inputs/DatePicker.swift", "Inputs/Slider.swift", "Inputs/Timer.swift", "Play/Flashcard.swift",
                             "Play/Celebration.swift", "IntelligentUILibrary.swift", "OpenUIIntelligentUIAppExports.swift"]
products: [/* existing kit products */ .library(name: "OpenUIApp", targets: ["OpenUIApp"]),
           .library(name: "OpenUIIntelligentUIApp", targets: ["OpenUIIntelligentUIApp"])],
dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax.git", "604.0.0"..<"700.0.0")],  // replaces openui exact: "1.3.0"
targets: [
  .target(name: "OpenUILang", path: "\(lang)/OpenUILang", swiftSettings: [.swiftLanguageMode(.v5)]),
  .macro(name: "OpenUIMacros", dependencies: [SwiftSyntax, SwiftSyntaxMacros, SwiftDiagnostics, SwiftCompilerPlugin], path: "\(lang)/OpenUIMacros"),
  .target(name: "OpenUI", dependencies: ["OpenUILang", "OpenUIMacros"], path: "\(lang)/OpenUI", exclude: openUIAppFiles),
  .target(name: "OpenUIIntelligentUI", dependencies: ["OpenUI", "OpenUILang"], path: iui,
          exclude: intelligentUIAppFiles, resources: [.copy("Lucide")]),
  .target(name: "OpenUIApp", dependencies: ["OpenUI"], path: "\(lang)/OpenUI", sources: openUIAppFiles),
  .target(name: "OpenUIIntelligentUIApp", dependencies: ["OpenUIIntelligentUI", "OpenUIApp", "OpenUI"], path: iui,
          sources: intelligentUIAppFiles),
  .target(name: "DynamicWidgetCore", dependencies: ["OpenUILang"], linkerSettings: [.linkedLibrary("sqlite3")]),
  .target(name: "DynamicWidgetScript", dependencies: ["DynamicWidgetCore"], swiftSettings: appleOnly),
  .target(name: "DynamicWidgetKit", dependencies: ["DynamicWidgetCore", "DynamicWidgetScript", "OpenUI", "OpenUIIntelligentUI"],
          swiftSettings: appleOnly),
  .target(name: "DynamicWidgetKitIntents", dependencies: ["DynamicWidgetKit"], swiftSettings: appleOnly),
  .testTarget(name: "DynamicWidgetCoreTests", dependencies: ["DynamicWidgetCore"], resources: [.copy("Fixtures")]),
  .testTarget(name: "DynamicWidgetKitTests", dependencies: ["DynamicWidgetKit"], swiftSettings: appleOnly)]
```

`manifest-check.sh` checks on `swift package dump-package` output, so the manifests cannot drift apart:
- The kit's 4 shared targets must equal `OpenUI/Package.swift` (path, exclude, resources, settings).
- The kit's 2 app targets must equal `OpenUI/packages/Package.swift`.

### 1.5 Module names and what existing app code changes

| Module | Package | Holds |
|---|---|---|
| `OpenUILang` | shared | unchanged, plus `ElementAddress`, `ValuePathStep` and `PressRequest` |
| `OpenUI` | shared | the whole engine except the streaming view and setup modifiers; plus snapshot and the press seam |
| `OpenUIIntelligentUI` | shared | the components; `IntelligentUI.functions` and the function environment `IntelligentUI.environment` (Functions.swift:60-73); theme; `sharedLibrary` and the component lists shared by widgets and the main iOS app |
| `OpenUIApp` | app | `OpenUIView`, `.openUILibrary`, `.openUITools`, `.openUITool`, `.onOpenUIAction` (both), `.onOpenUIError`; `@_exported import OpenUI` |
| `OpenUIIntelligentUIApp` | app | `IntelligentUI.library` (the full 50-component library, spec unchanged); `@_exported import OpenUIIntelligentUI` and `@_exported import OpenUIApp` |

What existing app code changes:
- **App code that uses OpenUIView, a setup modifier or `IntelligentUI.library`** changes `import OpenUI` to `import OpenUIApp` and `import OpenUIIntelligentUI` to `import OpenUIIntelligentUIApp`. Its package dependency changes to the app products. If it uses the kit, those products come from the DynamicWidgetKit package. Nothing else changes.
- **Code that only defines components or functions** needs no change.
- **Renaming the shared modules instead,** to get zero changes, would mean editing the `import OpenUI` line in about 100 shared files. That option was rejected (D6).

---

## 2. File manifest

S = shared target, A = app target. "Edit" means the file stays whole with an in-place change, listed in §3. All paths are under `OpenUI/packages/`.

### 2.1 Engine `swift-lang/Sources/OpenUI` (39 upstream files)

| File | Dest | Note |
|---|---|---|
| API/OpenUIActionEvent, OpenUIActionPlan, OpenUIChildren, OpenUIComponent, OpenUIEmpty, OpenUILibrary, OpenUILimits, OpenUIProp, OpenUIRender, OpenUIRenderObserver | S | unchanged |
| API/OpenUIComponentContext.swift | S | edit: `OpenUIPress` at 164-177 (§3.3) |
| API/OpenUISession.swift | S | edit: SPI on items 1-8 (§3.7) |
| API/OpenUIToolProvider.swift | S | edit: SPI on `MainActorToolProvider`, `callOnMainActor` (:16-18) |
| API/OpenUISetup.swift | **A** | edit: add `@_spi(OpenUIApp) import OpenUI` after :4 |
| API/OpenUIView.swift | **A** | edit: add `@_spi(OpenUIApp) import OpenUI` after :3 |
| API/Typed/PropValues, TypedComponent, TypedForm | S | unchanged |
| API/Typed/TypedField.swift | S | edit: press seam at :181-192, :215-228 (§3.3) |
| API/Typed/TypedActions.swift | **CUT** | lines 1-147 stay S. Lines 149-173 (from `// MARK: Typed handlers` to the end) move to **A** as `API/Typed/TypedActionHandlers.swift`, headed `import SwiftUI` / `import OpenUI` |
| API/Typed/TypedTools.swift | **CUT** | lines 1-42 stay S. Lines 44-74 (from `extension View {` to the end) move to **A** as `API/Typed/TypedToolHandlers.swift`, same header |
| Lang/LangTypes, LibrarySpec, ValueBridge | S | unchanged |
| Runtime/Actions, Errors, Fields, Forms, Limits, Node, NodeTree, StateStore, TypedFields, Queries/QueryErrors, Queries/QueryManager | S | unchanged |
| Runtime/Session+Refresh.swift | S | edit: SPI on `restoreState(_:)` (:205) |
| Views/ChildList, NodeHost | S | unchanged |
| Views/SessionView.swift | S | edit: SPI on the struct, `body` and an explicit `init(session:content:)` |

New engine files:

| New file | Dest |
|---|---|
| API/OpenUISnapshot.swift | S |
| API/OpenUIPressDelivery.swift | S |
| API/OpenUIChildProps.swift | S |
| API/Typed/TypedFunctionImplementations.swift | S |
| Lang/ElementAddressTypes.swift (aliases plus scoped `@_exported import`) | S |
| Runtime/Addresses.swift (uses only the aliases) | S |
| API/OpenUIAppExports.swift | **A** |
| API/Typed/TypedActionHandlers.swift | **A** |
| API/Typed/TypedToolHandlers.swift | **A** |

- `OpenUILang`: all 30 files go to S unchanged, plus 2 new files, `ElementAddress.swift` and `PressRequest.swift`.
- `OpenUIMacros`: all 3 files go to S unchanged.

### 2.2 Library `libraries/intelligent-ui-swift/Sources/OpenUIIntelligentUI` (109 files plus Lucide)

The library SPI group is renamed `OpenUIIntelligentUIParts`, for packages that build components on the library: the app package and the kit.

| Directory | Files → Dest |
|---|---|
| top | `Types.swift`: S, edit (SPI on OIUNode, OIUSlot, OIURules, OIUColor, OIUAlign). `IntelligentUI.swift`: **CUT in place**, stays S (§3.5) |
| Drawing (13) | all S, unchanged |
| Functions (10) | all S. FunctionSupport is edited (SPI on `OIUFn` and 4 members); the rest are unchanged |
| Inputs (15) | Button, IconButton, Checkbox, RadioGroup, SegmentedControl: S, edit (press seam; Button also SPI). Pressable: S, edit (press seam plus `controlLabel` :231-243). Controls, Field: S, edit (SPI). **A**: Form, Input, TextArea, Select, DatePicker, Slider, Timer (one SPI import line each) |
| Layout (13) | Box, Card, Col, Divider, FlexLayout, Grid, Row, Spacer: S. Carousel: S, inert. LayoutChildren: S, edit (:166, SPI). LayoutPanel, ScrollStart: S, edit (SPI). Popover: S, inert, edit (:73-79, SPI on `panelBackground`, `OIUPanelEdge`) |
| Media (6) | Chart, Icon, Image, LucidePath, Table: S. LucideGlyph: S, edit (SPI on `LucideDrawing`) |
| Media/Chart (11), Media/Photo (5), Media/Table (5) | all S, unchanged |
| Play (2) + Play/Celebration (1) | Celebration.swift and Flashcard.swift: **A** (import line). CelebrationHost.swift: S, edit (SPI) |
| Text (20) | all S. InlineText and TextStyle are edited (SPI); the other 18 are unchanged |
| Theme (5) | ForegroundStyle: S, edit (SPI on `intelligentForegroundStyle`, for the kit). OnColor: S, edit (SPI on `onColor`, for the kit). Theme: S, edit (SPI on `forScheme(_:ink:)` (:184) and others). ThemeColor, ReduceMotion: S, edit (SPI) |
| Values (1) | S, edit (SPI on `JSWhitespace`) |
| Lucide/ | catalog.json and LICENSE.txt: S resource |

New library files:

| New file | Dest |
|---|---|
| IntelligentUIShared.swift | S |
| Inputs/AppComponentNames.swift | S |
| Theme/ThemeLookup.swift | S |
| IntelligentUILibrary.swift | **A** |
| OpenUIIntelligentUIAppExports.swift | **A** |

### 2.3 Tests, fixtures and other files

| Upstream path | Destination |
|---|---|
| swift-lang/Tests/OpenUILangTests (EvaluationBudget, QuickStart, SharedValueWalk, SortParity, StreamingParity, LangCore/streaming-reference.mjs) | shared `OpenUILangTests`. LangCore is excluded. StreamingParity is excluded under `OPENUI_LINUX_CHECKS` (CryptoKit, node). New tests here: `ElementAddressTests.swift` and `StateUnwrapParityTests.swift` |
| swift-lang/Tests/OpenUIMacrosTests (4) | shared `OpenUIMacrosTests` |
| OpenUITests: LibrarySpecTests, QueryErrorsTests | shared `OpenUITests` (`sources:`) |
| OpenUITests: the other 16 behaviour tests (ClearAndFormName … RenderedText) | app `OpenUIAppTests`. Each file gets `@testable import` of every module whose internal symbol it uses, by declaring module; the compiler reports each missing one |
| OpenUITests/RootManifestTests.swift | in no target (listed in both `exclude:`), replaced by manifest-check.sh, recorded |
| swift-lang/Tests/SharedFixtureTests (1 file plus Fixtures) | shared, `resources: [.copy("Fixtures")]` |
| DefaultIsolationTests/DefaultIsolationTests.swift | shared `DefaultIsolationTests` |
| DefaultIsolationTests/ImportVisibilityTests.swift | app `DefaultIsolationAppTests`; its `import OpenUI` becomes `import OpenUIApp` |
| intelligent-ui-swift/Tests/…/SourceRulesTests.swift | shared `IntelligentUISourceRules`, no dependencies, runs on Linux, unchanged |
| the other 35 library test files plus Fixtures (66 examples, spec and JSON fixtures, reference.mjs) | app `OpenUIIntelligentUITests` (depends on OpenUIIntelligentUIApp and OpenUIApp), `resources: [.copy("Fixtures")]`. Rule: a file gets `@testable import X` for each module X whose **internal** symbol it uses. A testable import of a module that re-exports another does not open the re-exported module's internals. So Harness.swift:66 and PerformanceTests.swift:28-29 (`OpenUIView(session:)`) need `@testable import OpenUIApp`, and files using `IntelligentUI.library` need `import OpenUIIntelligentUIApp` |
| new `AppComponentNamesTests.swift` | app `OpenUIIntelligentUITests` |
| READMEs, CHANGELOGs, .gitignores, scripts/check.sh, root LICENSE | same paths, verbatim |
| swift-lang/Package.swift, intelligent-ui-swift/Package.swift | deleted (recorded) |
| swift-lang/Package.resolved | not vendored: gitignored upstream (`swift-lang/.gitignore:3`), so it is not an upstream file |
| root Package.swift | replaced by the shared manifest |

### 2.4 Per-target counts

| Target | Whole upstream files | Edited in place | Cut halves | New | Total |
|---|---|---|---|---|---|
| OpenUILang | 30 | 0 | 0 | 2 | 32 |
| OpenUIMacros | 3 | 0 | 0 | 0 | 3 |
| OpenUI (shared) | 29 | 6 | 2 | 6 | 43 |
| OpenUIApp | 0 | 2 | 2 | 1 | 5 |
| OpenUIIntelligentUI (shared) | about 67 | about 33 | 0 | 3 | 103 (+2 resources) |
| OpenUIIntelligentUIApp | 0 | 9 | 0 | 2 | 11 |

The library edited-in-place count of 33 is approximate. It is 6 press files, 6 split or press-plus-SPI files and about 21 SPI-only files (ForegroundStyle and OnColor are now among them). The compiler fixes the exact set.

Lines moving out to the app targets:
- engine: 288 lines in 2 whole files, plus 56 lines in the 2 cut halves;
- library: 1,154 lines in 9 files.

---

## 3. Seams (exact declarations)

### 3.1 Stable press address and press request (OpenUILang, headless)

`Sources/OpenUILang/ElementAddress.swift`:

```swift
public enum ValuePathStep: Hashable, Sendable, Codable { case key(String), index(Int) }

/// An element's place from the root: each step is the engine's ChildKey (prop text as written, array path, type).
public struct ElementAddress: Hashable, Sendable, Codable {
    public struct Step: Hashable, Sendable, Codable {
        public let prop: String; public let path: [Int]; public let type: String
        public init(prop: String, path: [Int], type: String)
    }
    public let steps: [Step]
    public init(_ steps: [Step])
    public static let root = ElementAddress([])
    public func appending(_ step: Step) -> ElementAddress
    /// True when some step goes through a list position (non-empty path), so a state change can move it.
    public var isPositional: Bool { steps.contains { !$0.path.isEmpty } }
}

extension ElementNode {
    public func element(at address: ElementAddress) -> ElementNode?            // checks each step's type
    public func path(ofAction plan: ActionPlan) -> [ValuePathStep]?
    public func action(at path: [ValuePathStep]) -> ActionPlan?
    public func addressedElements() -> [(address: ElementAddress, element: ElementNode)]
}
```

`Sources/OpenUILang/PressRequest.swift`:

```swift
public struct PressRequest: Sendable, Hashable, Codable {
    public enum Kind: Sendable, Hashable, Codable {
        case action(label: String, plan: [ValuePathStep]?, validateForm: Bool, itemContext: String?, formName: String?)
        /// value: JSON to write; shown: JSON of the field's value in the frame that was pressed.
        case write(prop: String, key: String, formName: String?, value: String, shown: String?)
    }
    public let address: ElementAddress
    public let kind: Kind
    public init(address: ElementAddress, kind: Kind)
    public var encoded: String { get }            // compact JSON, sorted keys (AppIntent @Parameter)
    public init(encoded: String) throws
}
```

The engine's parser seam (critique 10) is preserved. Only `Lang/` imports OpenUILang. The new `Lang/ElementAddressTypes.swift` is:

```swift
import OpenUILang
@_exported import struct OpenUILang.ElementAddress
@_exported import struct OpenUILang.PressRequest
@_exported import enum OpenUILang.ValuePathStep
public typealias OpenUIElementAddress = ElementAddress
public typealias OpenUIPressRequest = PressRequest
```

`Runtime/Addresses.swift` names only `OpenUIElementAddress` and `OpenUIPressRequest`. It contains:
- `extension ChildKey { var step: OpenUIElementAddress.Step; init(_ step: OpenUIElementAddress.Step) }`;
- `extension OpenUISession { func address(of node: Node) -> OpenUIElementAddress?` (depth-first from `root`, only when a request is built) `; func node(at: OpenUIElementAddress) -> Node? }`.

Node.swift and NodeTree.swift are not edited.

### 3.2 Prepared session (snapshot)

New file `API/OpenUISnapshot.swift`:

```swift
@MainActor public final class OpenUISnapshot {
    let session: OpenUISession
    public init(library: OpenUILibrary, source: String, state: OpenUIState? = nil,
                onAction: @escaping @MainActor (OpenUIActionEvent) -> Void = { _ in },
                onError: @escaping @MainActor ([OpenUIError]) -> Void = { _ in }) {
        session = OpenUISession(library: library, toolProvider: nil, initialState: state, onAction: onAction, onError: onError)
        session.deactivate()                                 // no query effect, no fetches, no plan tasks
        session.update(source: source, isStreaming: false)   // synchronous parse, store, tree, root, errors
    }
    public var state: OpenUIState { session.state }
    public var errors: [OpenUIError] { session.errors }
    public var hasRoot: Bool { session.root != nil }
}
public struct OpenUISnapshotView<Content: View>: View {
    let snapshot: OpenUISnapshot; let content: (OpenUIViewScope) -> Content
    public init(_ snapshot: OpenUISnapshot, @ViewBuilder content: @escaping (OpenUIViewScope) -> Content)
    public var body: some View { SessionView(session: snapshot.session, content: content) }
}
extension OpenUISnapshotView where Content == OpenUIContent { public init(_ snapshot: OpenUISnapshot) }
```

Hosts must keep a snapshot across body evaluations. Building one in `body` makes new `Node` ids from the process-wide counter, and `SessionView` keys the root by `.id(root.id)`, so every redraw would reset component `@State`. The kit caches the snapshot (§4.1).

### 3.3 Press delivery

Edit `OpenUIComponentContext.swift:164-177`:

```swift
@MainActor
public struct OpenUIPress {
    public let label: String
    let run: @MainActor () -> Void
    /// What a host needs to deliver this press out of process; nil for a view-local press.
    let request: (@MainActor () -> OpenUIPressRequest?)?
    init(label: String, request: (@MainActor () -> OpenUIPressRequest?)? = nil, action: @escaping @MainActor () -> Void) {
        self.label = label; self.request = request; run = action
    }
    public init(local label: String = "", _ run: @escaping @MainActor () -> Void) { self.init(label: label, action: run) }
    public static var none: OpenUIPress { OpenUIPress(local: "") {} }
    public func callAsFunction() { run() }
}
```

New file `API/OpenUIPressDelivery.swift`:

```swift
public struct OpenUIPressDelivery: Sendable {
    enum Kind: Sendable { case closure, view(@MainActor @Sendable (OpenUIPressRequest, AnyView) -> AnyView) }
    let kind: Kind
    public static let closure = OpenUIPressDelivery(kind: .closure)
    public static func view(_ make: @escaping @MainActor @Sendable (OpenUIPressRequest, AnyView) -> AnyView) -> OpenUIPressDelivery
}
extension EnvironmentValues { @Entry public var openUIPressDelivery: OpenUIPressDelivery = .closure }
extension View { public func openUIPressDelivery(_ delivery: OpenUIPressDelivery) -> some View }

public struct OpenUIPressButton<Label: View>: View {
    public init(_ press: OpenUIPress?, @ViewBuilder label: () -> Label)
    // .closure        → Button { press?() } label: { label }
    // .view(make)     → if let r = press?.request?() { make(r, AnyView(label)) }
    //                   else { Button(action: {}) { label } }   // inert, but still a Button so the outer
    //                                                           // .buttonStyle (OIUButtonStyle, IconButtonStyle,
    //                                                           // PressableStyle) draws pill, circle and press look
}
extension OpenUITrigger {
    /// Same run as callAsFunction; request = .action(label, plan: owner.path(ofAction:), validateForm,
    /// itemContext?.jsonString, form?.currentName) at session.address(of: owner.node); nil without an owner.
    @MainActor public func press(_ label: String, _ action: OpenUIActionPlan?, validateForm: Bool = true,
                                 itemContext: OpenUIValue? = nil) -> OpenUIPress
}
```

The no-request case keeps the `Button` (critique 4). The cases that hit it are:
- an IconButton or Pressable without an action;
- a disabled Checkbox, RadioGroup or SegmentedControl (`.none`);
- previews without an owner.

Edit `TypedField.swift`:
- At :181-192, `OpenUIFormField.body` builds a `request: @MainActor (Value) -> OpenUIPressRequest?`. It returns `.write(prop: element.prop, key: name, formName: form?.currentName, value: v.openUIValue.jsonString, shown: currentValue.openUIValue.jsonString)` at `address(of: element.node)`.
- At :215-228, `OpenUIField` stores that closure and adds `public func press(setting value: Value) -> OpenUIPress`. The press runs `self.value = value`, and it is `.none` when `!enabled`.

Library adoption, all inside the shared Inputs files:

| File:lines | Change |
|---|---|
| Button.swift:36-41 | `OIUButtonView(…, press: trigger.press(label, action))` |
| Button.swift:136 | `let press: OpenUIPress` |
| Button.swift, new init | a closure-taking init wrapping `.init(local:)`, so Timer.swift stays unedited |
| Button.swift:141 | `Button(action: press) {` → `OpenUIPressButton(press) {` |
| IconButton.swift:30-34 | `OpenUIPressButton(action.map { trigger.press(spokenLabel, $0) }) { … }` |
| Pressable.swift:28-32 | the same, with `message` |
| Checkbox.swift:27-29 | `OpenUIPressButton(field.press(setting: !checked)) {` |
| RadioGroup.swift:39 | `let pick: (String) -> OpenUIPress = { field.press(setting: $0) }` |
| RadioGroup.swift :60, :124, :177 | parameter types follow |
| RadioGroup.swift :69-71, :144, :199 | `OpenUIPressButton(…)` |
| RadioGroup.swift :130, :184 | the pill and card take `pick(items[index].value)` |
| RadioGroup.swift :139, :193 | `let pick: OpenUIPress` |
| SegmentedControl.swift :28-30, :53, :64 | the same three changes |

These stay plain `Button`s, view-local and inert in a widget: the chart legends (CartesianChart:133, PolarChartLegend:59/82/103), Timer, Flashcard and Carousel.

### 3.4 Cutting shared references to app components

New file `Inputs/AppComponentNames.swift` (S, owned by WP I1):

```swift
/// Components of OpenUIIntelligentUIApp that shared code knows only by name
/// (AppComponentNamesTests checks each against its openUIComponentName).
@_spi(OpenUIIntelligentUIParts) public enum OIUAppComponentName {
    public static let input = "Input", textArea = "TextArea", select = "Select", slider = "Slider",
                      datePicker = "DatePicker", timer = "Timer", form = "Form", flashcard = "Flashcard",
                      celebration = "Celebration"
    static let interactive: Set<String> = [input, textArea, select, slider, datePicker, form, timer, flashcard]
    static let labelled: Set<String> = [input, textArea, select, slider, datePicker, timer]
}
```

New engine file `API/OpenUIChildProps.swift`:

```swift
extension OpenUIChild { public func stringProp(_ name: String) -> String? }   // node.element.props[name], .string kind
```

The edits:
- **Pressable.swift:231-243.** Keep the `OIUButton`, `OIUCheckbox` and `OIURadioGroup` cases. The default case becomes `OIUAppComponentName.labelled.contains(typeName) ? stringProp("label") : nil`.
- **Popover.swift:73-79.** The types array keeps the 9 shared types. The return becomes `.union(OIUAppComponentName.interactive)`.
- **LayoutChildren.swift:166.** `typeName == OIUAppComponentName.celebration`.

These lines deliberately get around SourceRules' "component name as a string" intent. Record that in UPSTREAM.md and in a comment in AppComponentNames.swift.

### 3.5 Shared and full app libraries

**IntelligentUI.swift** is cut in place and stays S:
- **Unchanged:** :1-17, :27-31 and :38-50.
- **:58-59** become `static let layoutNotes`.
- **:19-25** become `static func inputs(_ app: AppComponents)`, keeping upstream order.
- **:33-36** become `static func play(_ app: AppComponents)`.
- **:52-72** become `@_spi(OpenUIIntelligentUIParts) public static func _library(_ app: AppComponents) -> OpenUILibrary`.
- **Added:** `@_spi(OpenUIIntelligentUIParts) public struct AppComponents { … 9 metatypes …; public init(…) }`.

The app file **IntelligentUILibrary.swift**:

```swift
@_spi(OpenUIIntelligentUIParts) import OpenUIIntelligentUI
import OpenUI
extension IntelligentUI {
    /// (the doc comment of upstream :51)
    public static let library = _library(AppComponents(input: OIUInput.self, textArea: OIUTextArea.self, select: OIUSelect.self,
        slider: OIUSlider.self, datePicker: OIUDatePicker.self, timer: OIUTimer.self, form: OIUForm.self,
        flashcard: OIUFlashcard.self, celebration: OIUCelebration.self))
}
```

The shared file **IntelligentUIShared.swift**:

```swift
extension IntelligentUI {
    public static var sharedLayout: [any OpenUIComponentType.Type] { [OIUCol.self, OIURow.self, OIUBox.self, OIUGrid.self, OIUCard.self, OIUDivider.self, OIUSpacer.self] }
    public static var sharedText:   [any OpenUIComponentType.Type] { [OIUTitle.self, OIUText.self, OIUCaption.self, OIULabel.self, OIUBadge.self, OIUList.self, OIUListItem.self, OIUMarkdown.self, OIUQuote.self] }
    public static var sharedInputs: [any OpenUIComponentType.Type] { [OIUButton.self, OIUIconButton.self, OIUPressable.self, OIUSegmentedControl.self, OIUCheckbox.self, OIURadioGroup.self] }
    public static var sharedMedia:  [any OpenUIComponentType.Type] { [OIUIcon.self, OIUChart.self] }
    public static var sharedDrawing: [any OpenUIComponentType.Type] { drawingGroup }
    /// Components that draw a complete first frame and whose presses go through openUIPressDelivery.
    public static let sharedLibrary = OpenUILibrary(root: OIUCol.self,
        components: sharedLayout + sharedText + sharedInputs + sharedMedia + drawing,
        componentGroups: [/* as before */], functions: functions)
}
```

Not in the shared library until their seams land (§7): Link, Code, Math, Table, Image, Carousel and Popover.

Widget-safety caveats, documented in IntelligentUIShared.swift and the kit README (critique 14):
- **SegmentedControl** falls back to a horizontal `OIUScrollView` when the track is too wide (SegmentedControl.swift:40-43), and a widget clips it. Keep to options that fit.
- **Chart is "small"** only with a fixed category count whose rows fit. CartesianChart.swift:118 scrolls for many categories. PolarChartLegend.swift:37 scrolls, and its "Show more" button at :59 is drawn but dead.
- **Inline links** in Text, Markdown, ListItem and Quote go through `session.openLink` (SessionView.swift:20-27), which does nothing in a widget. The kit's validation rejects them (§4.3).
- **Markdown tables** are clipped when wide.

New file **Theme/ThemeLookup.swift** (for kit components):

```swift
extension IntelligentTheme {
    /// The same resolution as a Color prop (tokens or CSS).
    @_spi(OpenUIIntelligentUIParts) public func color(_ value: OIUColor) -> ThemeColor?
}
```

It takes `OIUColor`, not `String`, so a kit prop prints as `Color` and shares the one `$defs` entry (critique 3).

### 3.6 Headless home of the functions and value rules (this pass)

- **The functions stay in `OpenUIIntelligentUI`.** A real headless target is deferred.
- **New file `API/Typed/TypedFunctionImplementations.swift`** (S):

  ```swift
  extension OpenUIFunctionDefinition { public var libraryFunction: LibraryFunction { implementation } }
  extension OpenUILibrary { public var functionImplementations: [String: LibraryFunction] { get } }
  ```

- **Core takes the language by injection** (§4.3). Core tests inject a spec fixture and a few test functions; tests that need the real functions live in `DynamicWidgetKitTests` and use `WidgetLanguage.kit()`.
- **No value-rules Linux target and no image raster source this pass** (§7).

### 3.7 Access changes

The rule:
- An internal declaration used from a file of another module and another package (the app targets, the kit) becomes `@_spi(<group>) public`.
- A View type exposed that way also gets `public var body`.
- A struct used through its memberwise init gets an explicit SPI init.
- `@OpenUIModel` and `@OpenUIComponent` types follow the modifier in their generated members (OpenUIComponentMacro.swift:144-152).

The groups are `OpenUIApp` (engine) and `OpenUIIntelligentUIParts` (library, used by the app package and the kit).

| Group | Declarations |
|---|---|
| Engine → OpenUIApp | **13**: `OpenUISession` (class), its `init(library:toolProvider:initialState:onAction:onError:onStateUpdate:)`, `update(source:isStreaming:)`, `toolProvider`, `state`, `deactivate()`, `setPollingPaused(_:)`, `setInputs(…)`, `restoreState(_:)`; `SessionView`, explicit `init(session:content:)`, `body`; `MainActorToolProvider` with `callOnMainActor` |
| Library, Inputs | **17**, with 6 members and 3 explicit inits: OIUFieldName (.generated, .resolve), OIURules.openUIRules, `marksRequired(inForm:)`, OIUInputValue (.text, .empty), OIUOptionItem, OIUOption(.item), OIUField (init), OIUFieldState (init), `oiuFieldBox`, OIUFieldBox (.font, .verticalPadding), `oiuLineHeight`, OIUButtonView (init), ButtonLook (init), OIUButtonVariant, OIUButtonColor, OIUButtonSize, LucideDrawing (init?) |
| Library, other areas | **26**: OIURules, OIUNode, OIUSlot; JSWhitespace.trim; OIUFn with toNum, jsRound, localeNumber, numberText; `layoutFont`, `layoutLineHeight`, LayoutChild (.items, .draw), `clipControl`, `layoutPoints`, LayoutContainer, PanelProps (.Kind.form), OIUScrollView (init), OIUPanelEdge, `IntelligentTheme.panelBackground`, TextMetrics, WordStyle, StyledWords, `InlineText.parse`, `ThemeColor.mixedWithTransparent`, `ASCII.isDigit`, `IntelligentTheme.forScheme(_:ink:)` (Theme.swift:184; the one-argument overload at :190 is already public), `EnvironmentValues.reducesMotion` |
| Library, Celebration | **4**: `celebrationClock`, `celebrationActivity`, CelebrationActivity (presses, replace), `Confetti.lifetime` |
| Library → kit (new, critique 3) | **4**: `OIUColor` (Types.swift:27-31), `OIUAlign` (:66), `View.intelligentForegroundStyle(_:)` (ForegroundStyle.swift:13), `onColor(_:)` (OnColor.swift:6). `OIUNode` is already counted above |
| New SPI | `_library(_:)`, `AppComponents`, `OIUAppComponentName`, `IntelligentTheme.color(_: OIUColor)` |
| New public API | OpenUILang: about 13 (§3.1). OpenUI: about 16. Library: 6 (5 lists, `sharedLibrary`) |
| Unchanged | the 2 OpenUILang `package` functions; every engine symbol the library uses |

Total existing declarations promoted: **13 engine and 51 library** (47 for the app package, 4 for the kit), plus about 15 members and 3 explicit inits.

Per-file SPI import lines:
- 4 engine app files: OpenUIView, OpenUISetup, and the two handler files if the compiler asks for it;
- 10 library app files: 7 Inputs, Flashcard, Celebration, IntelligentUILibrary;
- 4 kit files: `Components/Kit*.swift`.

**The compiler decides the final list.** Promote only what a build error asks for, then write the result to `Tools/spi-list.txt` and compare it with the counts above; a large difference means a file landed in the wrong target.

---

## 4. The kit switch

### 4.1 DynamicWidgetKit files

**Deleted:**
- `Core/WidgetNode.swift`.
- `Core/Runtime/NodeResolver.swift`. Its `widgetDate` and `isIdentifier` move to `Runtime/Validation.swift`.
- `Core/Runtime/ComponentLibrary.swift`.
- `Core/Runtime/Formatting.swift`. The kit takes formatting from OpenUI's functions instead.
- In `DynamicWidgetView.swift`: `NodeView`, `StyleModifier`, `ActionScope` and the mapping extensions (:85 to the end).

**Kept, unchanged:** `JSONValue.swift`, `Store/*`, `ProgramScript`, `ProgramNetwork`, `WidgetCatalog` and `Exports.swift`. `WidgetProgram.swift` changes only `kitVersion = 5`.

**Kept and changed:**

- **`WidgetRuntime.swift`** keeps `validate`, `state(adopting:)`, injection and the step loop (§4.3-4.5).
- **`DynamicWidget.swift`:**

  ```swift
  public struct DynamicWidget: Sendable {
      public let documentID: String; public let revision: Int; public let source: String
      public let states: [WidgetProgram.Family: JSONValue]   // "$"-keyed, $family/$now included
      public let now: Date; public let stateDigest: String
      public let failure: String?; public let sensitive: Bool
      public init(document: WidgetDocument, now: Date = .now)   // runs runtime.check per family
  }
  ```

- **`DynamicWidgetView.swift`** keeps the shell: family mapping, error card, preview margin and background. It gains `displaySize: CGSize? = nil`. The snapshot is cached (critique 13):

  ```swift
  @State private var cache = SnapshotCache()          // final class; mutating it in body is not observed
  var body: some View {
      let snapshot = cache.snapshot(key: .init(source: widget.source, digest: widget.stateDigest, family: family)) {
          OpenUISnapshot(library: KitLibrary.library, source: widget.source, state: OpenUIState(…states[family]))
      }
      OpenUISnapshotView(snapshot)
          .openUIPressDelivery(delivery)
          .intelligentUIViewport(displaySize ?? nominal(family))
          .privacySensitive(widget.sensitive)
  }
  ```

  `delivery` comes from `widgetActionHandler`:
  - `.intent` gives `.view { req, label in AnyView(Button(intent: make(WidgetActionRequest(…, press: req.encoded, …))) { label }) }`;
  - `.perform` gives `.view { req, label in AnyView(Button { Task { await perform(…) } } label: { label }) }`.

  The view never uses `.closure` delivery, so ordering and persistence are the same in the app and the widget.

- **`WidgetActionHandler.swift`:**

  ```swift
  public struct WidgetActionRequest: Sendable, Hashable {
      public let documentID: String; public let revision: Int
      public let press: String          // PressRequest.encoded
      public let family: WidgetProgram.Family
      public let now: Double            // the entry's Unix ms
      public let stateDigest: String
  }
  ```

- **`ExecuteWidgetAction.swift`:** `actionID` becomes `press`, and `now` and `stateDigest` are added.
- **`WidgetHost.perform`:** the same retry loop as today (WidgetHost.swift:57-75), so the promise "quick taps all count" is kept (critique 2). Each pass calls `runtime.perform(PressRequest(encoded:), state: current, family:, now:, frameDigest: request.stateDigest)`, which applies the re-find rule of §4.4. Only a press that ran script throws `conflict` on a save race, as today.

**Added:**
- `DynamicWidgetKit/KitLibrary.swift`;
- `DynamicWidgetKit/Components/{KitWidget,KitTime,KitProgress,KitLayers}.swift`;
- `DynamicWidgetKit/KitExecute.swift`;
- `DynamicWidgetKit/SnapshotCache.swift`;
- `DynamicWidgetCore/WidgetLanguage.swift`;
- `DynamicWidgetCore/Runtime/{Validation,PressApplication,EvaluationState}.swift`;
- `Tests/DynamicWidgetCoreTests/Fixtures/kit-library.json`.

### 4.2 Library and components

```swift
enum KitLibrary {
    static let impure: Set<String> = ["Now", "Today", "Random", "Pick", "Shuffle"]
    static let openUI: Set<String> = ["Col","Row","Box","Card","Spacer","Divider","Text","Title","Caption","Label","Badge",
                                      "Icon","Chart","Button","IconButton","Pressable","Checkbox","RadioGroup","SegmentedControl"]
    static let library = OpenUILibrary(root: KitWidget.self,
        components: [KitWidget.self, KitTime.self, KitProgress.self, KitLayers.self]
            + (IntelligentUI.sharedLayout + IntelligentUI.sharedText + IntelligentUI.sharedInputs + IntelligentUI.sharedMedia)
                .filter { openUI.contains($0.openUIComponentName) },
        componentGroups: […], functions: IntelligentUI.functions.filter { !impure.contains($0.openUIFunction.name) },
        actions: [Execute.self])
}
@OpenUIAction struct Execute { var function: String; var args: OpenUIValue? }
```

The kit components use `@OpenUIComponent` and the library's prop types through `@_spi(OpenUIIntelligentUIParts) import OpenUIIntelligentUI`:

- **`Widget(children: Node[], gap?: number, align?: "start"|"center"|"end"|"stretch", background?: Color, scheme?: "light"|"dark")`**, using props `[OIUNode]`, `Double?`, `OIUAlign?`, `OIUColor?` and a kit `OpenUIChoice` enum. It renders a `VStack` filling the widget. It is reimplemented, not built on LayoutContainer, and its gap is in the library's 4-point units via the public layout metric. Then:
  - `scheme` maps to `.intelligentUIMode(.light/.dark)`, applied outside an inner view that reads `@Environment(\.intelligentTheme)`;
  - inside, the inner view applies `.fontDesign(theme.font).intelligentForegroundStyle(bg.flatMap(onColor) ?? theme.ink)`. This replaces the root-`Col` theming of LayoutPanel.swift:58-60, which no longer fires because the root is `Widget` (critique 6);
  - `background` becomes `.containerBackground(theme.color(bg)?.color ?? .clear, for: .widget)`.
  - No CelebrationHost is needed, because Celebration is not in the kit library.
- **`Time(at: number, format?: "relative"|"timer"|"offset"|"time"|"date", size?: "xs"|"sm"|"md"|"lg", color?: Color)`**: `Text(date, style:)`, locale-aware.
- **`Progress(value: number, color?: Color)`**: a linear bar, clamped to 0…1.
- **`Layers(children: Node[], align?)`**: a ZStack.

The SF Symbol icon is dropped; Lucide `Icon` replaces it.

### 4.3 The language and validation before a timeline is saved (Core)

```swift
public struct WidgetLanguage: Sendable {
    public let library: Library
    public init(specJSON: String, functions: [String: LibraryFunction]) throws
}
// Kit: extension WidgetLanguage { public static func kit() throws -> WidgetLanguage }
public init(program: WidgetProgram, language: WidgetLanguage) throws
public func check(state: WidgetState, family: WidgetProgram.Family, now: Date) throws
public func openUIState(_ state: WidgetState, family: WidgetProgram.Family, now: Date) -> JSONValue
```

**Evaluation state** (`EvaluationState.swift`, critique 7). Core builds the evaluation object exactly as `StateStore.evaluationState` does: each top-level entry that is a non-array object with a `value` key is replaced by that value (StateStore.swift:62-66). Core uses this object for `check`, for press application and for address resolution. Persisted state stays raw. `StateUnwrapParityTests` (OpenUILang) and a Core test pin the rule with `$pick = {value: 1, label: "a"}`.

**Validation.** Core stays strict and OpenUI stays lenient.
- **Parse:** no `incomplete`, errors, unresolved or orphaned statements, Query or Mutation.
- **Evaluate:** in every family; any `reportError` is `invalidLayout`.
- **Walk `addressedElements()`.** Each of these must hold:
  - the root type is `Widget`;
  - every action plan is only `@Set` or `@Reset` on declared state, plus `@Execute` with an identifier function, and the `@Execute` steps come last;
  - **every Button, IconButton and Pressable has an `action`** (critique 8). Without one, upstream sends the label to the assistant, which a widget cannot do;
  - `$family` and `$now` are never written or bound;
  - the `checked` or `value` prop of every Checkbox, RadioGroup and SegmentedControl binds a declared `$state`;
  - **no string in Text, Markdown, ListItem, Quote, Label or Caption contains an inline link** (`](` followed by a URL scheme) (critique 14);
  - `Time.at` is in range;
  - script functions are collected.
- Visual values are not checked.

### 4.4 Applying a press without a view (App Intent process)

`PressApplication.swift`, called once per retry pass, on the state that is stored **now**:

1. Build the evaluation state (§4.3) and evaluate the root at the request's `now` and family.
2. Re-find the element:
   - `element(at: request.address)` must exist; the type is checked per step;
   - for `.action`, `action(at: plan) ?? props["action"]` must exist and must not be disabled.

   Any failure gives `unknownAction`, and the timeline reloads.
3. **Stale-frame rule** (critique 2, replacing the blanket digest refusal). If `request.address.isPositional` and the current state digest differs from `frameDigest`, the result is `conflict`, because a list may have shifted under the tapped position. Otherwise the press applies to the current state. So repeated taps on a non-positional control all count, as today.
4. `.action`: run the steps in order, as today (`.set`, `.reset`, `.custom("Execute")`), adopting the script result between steps.
5. `.write(prop:key:formName:value:shown:)`:
   - the element's `prop` must bind a declared `$x`;
   - decode `value` and `shown`;
   - if `shown` is a boolean, `value == !shown` and the current value differs from `shown` (a second tap on a stale Checkbox frame), write `!current`, so two quick taps toggle twice;
   - otherwise write `value` (choices are idempotent);
   - then `state(adopting:)`.
6. Persist without `$family` and `$now`.

### 4.5 `$family` and `$now`

- They are declared only as `null`.
- The renderer passes them in the snapshot's initial state, from `openUIState`. Core passes them in the `EvaluationContext`.
- `$now` is the entry date in milliseconds. The intent evaluates at the request's `now`.
- A test checks that `Store.initialize` keeps initial-state keys over declared `null`s.

### 4.6 Kit version 5 vocabulary and the examples

**Removed:**
- the `style` object and every style key, including `minScale` text auto-shrink (used by the counter's large number and all subway text styles) and `scheme` inside style (now a `Widget` prop);
- the colour tokens `tint`, `white`, `black` and `transparent`;
- `Button(content, …)`;
- SF Symbol names;
- the locale-aware kit formatting: `@Format` and `@FormatDate` now write en-US, and `Time` stays locale-aware.

**Vocabulary:**
- the 19 OpenUI components, with their upstream `expected-spec.json` signatures;
- the kit components `Widget`, `Time`, `Progress` and `Layers`;
- `IntelligentUI.functions` minus the 5 impure functions;
- the unchanged built-ins;
- the actions `@Set`, `@Reset` and `@Execute`.

| Example | New revision | Rewrite |
|---|---|---|
| counter | 5 | `Title(@Format($count, "number", 0), large ? "3xl" : "2xl")` under `Caption("Count")`. Small family: `IconButton("plus", @Set($count, $count + 1), "Add one", "solid")` and `IconButton("rotate-ccw", @Reset($count), "Reset")`. Otherwise: `Button("Add one", …, "solid", "primary", null, "plus", null, true)` and `Button("Reset", …, "outline", null, null, "rotate-ccw", null, true)`. No auto-shrink: sizes are chosen per family |
| travel | 4 | `Checkbox($passport, "Passport", true)` and the like; `Progress(done / total)`; Lucide icons (`id-card`, `credit-card`, `battery-full`) |
| subway | 6 | root `Widget([header, smallTitle, content], large ? 4 : small ? 2 : 1.5, "start", "#000000", "dark")`. Route badges are `Box([Text(line.name, "xs", line.textColor, "semibold")], "row", 0, 0, line.color, "full", false, 22, 22, null, "center", "center")`, which matches the spec order children, direction, gap, padding, background, radius, border, width, height, flex, align, justify (critique 5). Minutes stay `@Ceil(… $now …)`; arrival uses `Time(at, "relative")`; text that used `minScale` gets `maxLines`-free short labels |

- **`Server/test/catalog.test.mjs`:** revisions become 5/4/6 and `kit=5`. Keep the existing vocabulary assertions. Add: no `style` object keys, no `Icon("arrow.`, a `Box(` badge with a boolean in the 7th position, and no inline links.
- **`seed.mjs` and migrations:** unchanged.
- **Examples** must pass validation in every family (`DynamicWidgetKitTests`, with `WidgetLanguage.kit()`).

### 4.7 Docs, demo and tests

**README:**
- **Rewrite:**
  - Targets: the vendored OpenUI targets, plus the `OpenUIApp` and `OpenUIIntelligentUIApp` products and when to use them;
  - Kit version (5), Components, Formatting functions (en-US) and Example;
  - "How the language relates to OpenUI": OpenUI's shared library plus four kit components;
  - **Design** (critique 15): the kit no longer draws plain primitives. Look and feel come from the OpenUI library's theme, so a server can still change layout and content without an app update, but changing the visual design means a new kit release. State this as a lost guarantee;
  - **Actions** (critique 15): press addresses replace statement-name IDs. An address is stable for one revision and state shape. A tap on a list position whose state changed is refused and the timeline reloads, while a tap on any other control applies to the newest state. The advice "name buttons as statements" goes;
  - Development: the build and test commands of §5.2.
- **Delete:** the Style section, and say that text auto-shrink (`minScale`) is gone.
- **New section "Vendored OpenUI":** the licence, UPSTREAM.md and the drift check.

**SKILL.md** (`.agents/skills/creating-dynamic-widgets/`):
- §2 is rewritten for v5, including the Box argument order, the Widget `scheme`, the required `action` and no links;
- §4 gives the build and test commands;
- §5 bumps the versions.

**Demo:**
- Keeps its shape.
- `Widgets/Display.swift` and `Console.swift` pass `context.displaySize`.
- In-app OpenUI use, if any, imports `OpenUIIntelligentUIApp` from the DynamicWidgetKit package.
- The `WidgetNode` helpers in `DemoTests.swift` (:585) are rewritten on `addressedElements()`.
- `IconButtonSnapshotTests` is rewritten.

**Core tests:**
- **StoreTests:** unchanged.
- **RuntimeTests** keep injection, families, overlay and adoption, set/reset, step order, Execute arguments, undeclared keys, disabled and unknown actions, unsupported steps, loop item, script functions, manifest, kit version, legacy bundle and the Time range.
- The action-ID tests become:
  - press-address tests;
  - `.write` tests, including the stale double-toggle;
  - stale positional refusal and non-positional repeat;
  - unwrap parity;
  - required action;
  - the link rejection.
- Delete the 10 resolver and style tests and the 12 format tests.
- **ExampleProgramTests** move to `DynamicWidgetKitTests`, where the real library and functions are available.

**Kit tests:**
- **ScriptTests:** unchanged.
- **CatalogTests:** the version number changes.
- **HostTests:** adapted to `press`, `now` and the digest, plus "two quick taps both count".
- **ViewTests:** rewritten, plus a snapshot-cache identity test.
- **New:** `checkSpec(KitLibrary.library, at: fixture)` and the address-agreement test.

---

## 5. Verification

The Mac compiler and test runner are the check. Three small scripts guard what the compiler cannot see.

### 5.1 Scripts (`OpenUI/Tools/`)

- **`drift.sh <upstream checkout at 59610d0>`**
  - Runs `git diff --no-index` of `OpenUI/packages/{swift-lang,libraries/intelligent-ui-swift}` and `OpenUI/LICENSE` against upstream. Gitignored files (`Package.resolved`, `.build`) are ignored.
  - Each changed or added path must be listed in `Tools/intended/<wp>.txt` with a reason and, for a cut file, the cut boundary.
  - For a cut file, it checks that the app half equals the removed upstream lines byte for byte, apart from the new header.
  - It fails on any unlisted change and regenerates `Tools/UPSTREAM.patch`, the diff the owner will propose upstream.
- **`manifest-check.sh`**, on `swift package dump-package` output:
  - every Swift file belongs to exactly one target in each graph (shared plus app manifests; the kit manifest);
  - the `sources:` lists equal the `exclude:` lists;
  - the kit's 6 vendored targets equal the two OpenUI manifests (path, exclude, resources, settings);
  - no kit `DynamicWidget*` target depends on an app target.
- **Grep guards** (a short script or a test):
  - no kit source imports `OpenUIApp` or `OpenUIIntelligentUIApp`;
  - in shared `Inputs/` files, `Button(action:` and `Button {` appear only at the listed view-local sites (§3.3);
  - `Tools/spi-list.txt` (grep of `@_spi(` declarations) matches §3.7, updated for whatever the compiler required.

### 5.2 Builds and tests, in the order they become possible

| Where | Command | Proves |
|---|---|---|
| `OpenUI/` | `swift build`, `swift test`; `xcodebuild -scheme OpenUIIntelligentUI -destination 'generic/platform=iOS' build` | the shared package compiles alone, including `@_spi public` on the `@Observable` session, macro expansion on SPI types and `@Entry public`; shared tests pass |
| `OpenUI/packages` | `swift build`, `swift test` | the app package compiles against the shared one through SPI only; all upstream behaviour tests pass, including SpecParity (the full library's spec is unchanged) and ImportVisibility |
| repository root | `swift build`, `swift test` | the kit graph with six vendored targets; Core tests; kit tests including `checkSpec(KitLibrary.library, at: kit-library.json)`, the example programs in every family, and address agreement |
| `Server/` | `npm install`, `npm test` | the catalog and the example manifests |
| `Examples/WidgetDemo` | `xcodegen` if `project.yml` changed, then `xcodebuild test` on an iOS 18 simulator | the app, the widget extension and their tests |

**Address agreement** is the test that matters most: for every example program, family and pressable element, the address the renderer puts on the press (`session.address(of:)`) must resolve in Core (`element(at:)`) to the same element, using the unwrapped evaluation state (§4.3). The renderer and Core evaluate separately; this test is the only thing tying them together.

### 5.3 Checks that need eyes, on the simulator and a device

1. Each example widget's first frame in small, medium and large. An empty frame means the snapshot path still depends on a task.
2. `Button(intent:)` inside `AnyView` picks up the component's button style: Button, IconButton, Pressable (including a `Button(intent:)` nested inside Pressable's own style) and Checkbox.
3. Controls with inert delivery keep their look.
4. Two quick taps on the counter both count. A tap on an `@Each` row after its state changed reloads the timeline and applies nothing.
5. The subway widget's dark scheme gives white ink on black.
6. Accented and vibrant rendering modes, light and dark: opaque fills must not hide text.
7. Extension memory: the Lucide JSON (about 470 KB) and the `UIHostingController` created in `TextStyle.swift:145`. If the hosting controller is created on the widget path, cut that path.
8. Install DynamicWidgetKit by git URL into a scratch app that uses both the kit and `OpenUIIntelligentUIApp`.
9. Open `OpenUI/packages` alone in Xcode's package editor.

---
## 6. Work order

Each work package (WP) ends with a build and a commit. Every WP that touches `OpenUI/` adds `Tools/intended/<wp>.txt`. Sections in brackets are what to read.

| # | WP | Does | Done when |
|---|---|---|---|
| 0 | **Baseline** | Build and test the kit as it stands (version 4, remote `openui` 1.3.0): root `swift build && swift test`, then the demo. Fix compile errors in files that survive the switch (§4.1 "Kept"); do not polish files §4.1 deletes or rewrites. | root tests pass; the demo builds; fixes committed separately |
| 1 | **SPI spike** | In a scratch copy of the vendored engine, mark the `@Observable` session and one `@OpenUIComponent` model type `@_spi(X) public` and use them from a second module, including inside a macro expansion. | You know whether SPI works here. If not, use the fallback everywhere: `public` plus `@_documentation(visibility: internal)`, with no per-file SPI imports. Record the outcome in UPSTREAM.md before any promotion is written. |
| 2 | **V0 Vendor tooling** | The tree is already vendored. Add `OpenUI/UPSTREAM.md`, `Tools/drift.sh`, `intended/V0.txt`. | `drift.sh` is clean |
| 3 | **M1 Manifests** [§1.3, §2] | `OpenUI/Package.swift` (shared), `OpenUI/packages/Package.swift` (app), delete the two sub-manifests, `Tools/manifest-check.sh`. Start with every file in the shared targets and empty app targets, so the tree builds before anything is cut. | `swift build && swift test` in `OpenUI/` passes with upstream behaviour unchanged |
| 4 | **L1 Address and request** [§3.1] | `OpenUILang/ElementAddress.swift`, `PressRequest.swift`, `ElementAddressTests`, `StateUnwrapParityTests`. | tests pass: `encoded` round trips; `element(at:)` on nested arrays, dotted keys and type mismatch; `isPositional`; `path(ofAction:)` and `action(at:)` |
| 5 | **E1 Engine split and seams** [§2.1, §3.2-3.4, §3.7] | Cut `TypedActions.swift` and `TypedTools.swift`; move the app files to `OpenUIApp`; add the prepared session and snapshot view, the session-side address, and the press-delivery seam; promote what the compiler asks for. | both OpenUI packages build; engine tests pass in their new targets; cut halves pass drift |
| 6 | **I1 Input presses** [§3.3, §3.4] | Add `Inputs/AppComponentNames.swift`; move presses in Button, IconButton, Pressable, Checkbox, RadioGroup, SegmentedControl, Controls and Field onto the seam. | builds; upstream input tests pass with the default closure delivery; grep guards pass |
| 7 | **I2 Library split and T1 tests** [§2.2, §2.3, §3.5-3.7] | `IntelligentUIShared.swift` (`sharedLibrary` and the shared lists), `IntelligentUILibrary.swift` and the nine live-only components into `OpenUIIntelligentUIApp`; cut the three shared references to app components; move tests to their targets. | both packages build and test; SpecParity passes unchanged; `spi-list.txt` written |
| 8 | **K1 Kit Core** [§1.4, §4.1, §4.3-4.6] | Root `Package.swift` as in §1.4; delete WidgetNode, NodeResolver, ComponentLibrary, Formatting; add WidgetLanguage, Validation, PressApplication, EvaluationState; `kitVersion = 5`; rewrite Core tests. Core tests inject a spec fixture and a few test functions. | root `swift test` passes for Core |
| 9 | **K2 Kit SwiftUI** [§4.1, §4.2, §4.4, §4.5] | KitLibrary, the four kit components, KitExecute, SnapshotCache, the new DynamicWidget and view shell, press delivery through `Button(intent:)`, WidgetActionRequest, ExecuteWidgetAction, WidgetHost on the new Core API, `WidgetLanguage.kit()`. Generate `kit-library.json` from `KitLibrary.library` and commit it. | root `swift build && swift test`; `checkSpec` and address agreement pass |
| 10 | **D1 Examples, server, docs** [§4.6, §4.7] | Rewrite the three programs (revisions 5, 4, 6), `Server/test`, README, SKILL.md. | examples validate in every family in `DynamicWidgetKitTests`; `npm test` passes |
| 11 | **D2 Demo** [§4.7] | Adapt `Examples/WidgetDemo` (display size, press requests, test helpers, project files). | `xcodebuild test` passes; §5.3 walked through |
| 12 | **Z Integration** | Run all of §5; regenerate `Tools/UPSTREAM.patch`; update UPSTREAM.md with deviations and results. | everything in §5.2 green; §5.3 results written down |

Notes on order:
- Steps 4 to 7 keep OpenUI's own tests green at every step with the default closure delivery, so an upstream behaviour change is caught where it is made, before the kit depends on it.
- Step 8 can start after step 4; it needs only OpenUILang.
- After step 9 the catalog must be republished: production holds only older bundles, and the demo lists nothing for kit version 5 until the three examples are seeded.

---
## 7. Risks, open decisions and what is left out

**Risks**
- **SPI and macros are untested.** `@_spi public` on the `@Observable` session, on macro-generated members of SPI model types, inside macro expansion buffers in other modules, and with `@Entry`, is unchecked. Work-order step 1 settles it before any promotion is written. The fallback is `public` plus `@_documentation(visibility: internal)`, which also removes the per-file imports.
- **Two evaluation paths.** The renderer (OpenUISession) and Core (OpenUILang) must build the same tree. The unwrap rule is now mirrored and tested, and the agreement tests guard the rest.
- **Positional addresses.** They are mitigated by the per-step type check, the re-find on current state, refusal of stale positional presses, and the revision check.
- **The snapshot relies on `deactivate()`.** A dedicated `freeze()` would be safer.
- **Memory in the extension.** Lucide JSON is about 470 KB, and TextStyle creates a `UIHostingController`.
- **Accented and vibrant modes:** opaque fills hide text.
- **Module-name clash.** An app that links the kit and also installs upstream `openui` by URL gets duplicate targets (X6). It must take OpenUI from the kit's products.
- **The pin moves** from OpenUILang 1.3.0 to main.
- **Device locale is lost** for `@Format` and `@FormatDate`. SF Symbols and `minScale` auto-shrink are gone.
- **Design control moves to the library theme** (README Design section).
- **The baseline is uncompiled.** Kit version 4's Apple-only code has never been built (work-order step 0).
- **The kit owns a third view of the same files** (6 targets). manifest-check is the only guard.

**Open decisions (with recommendation)**
1. **D1, packaging.** Recommended: two OpenUI packages as asked, used in standalone development and in the upstream proposal. The kit declares all six targets and exports `OpenUIApp` and `OpenUIIntelligentUIApp` as products. These products are required, not optional, because of X1 and X6.
2. **D2, Carousel and Popover.** Recommended: keep them shared and inert (moving them costs about 43 promotions).
3. **D3, Celebration.** Recommended: app (4 promotions).
4. **D4, kit version.** Recommended: 5. Use 4 only if no v4 bundle ever reached the live catalog.
5. **D5, stale presses.** Recommended: re-find on current state. Refuse only positional presses whose state digest changed, and toggle-from-current for boolean writes. This keeps "quick taps all count".
6. **D6, module names.** Recommended: keep the shared names; app code changes its import line.
7. **D7, `OpenUISnapshot.perform`.** Recommended: leave it out.
8. **D8, library SPI group name.** Recommended: `OpenUIIntelligentUIParts`, one group for the app package and the kit. The alternative is separate groups, which is cleaner upstream but untested with two `@_spi` attributes per declaration.
9. **D9, statement-anchored addresses.** Recommended: not in this pass (Appendix A).

**Deliberately left out of this pass**
- The phase-2 headless OpenUI runtime, and functions as their own target.
- A Linux build of anything beyond what already builds there, and the source-level checking tools of the earlier draft (boundary checker, stand-in modules, sliced tests).
- Physically moving queries out.
- The seams that would add these to the shared library: Image (photo snapshot source, prefetch), Table and Markdown-table width fallback, Code, Math, Link and inline links, and the rendering-mode seam. They are a follow-up after WP I2.
- Stable generated field names.
- `RootManifestTests` (replaced by manifest-check).
- Statement-anchored addresses.

---

## Appendix A. Critique items: what was accepted and what was rejected

The design was reviewed adversarially before this revision; "critique N" in the sections above refers to the items below. Items about Linux-only tooling no longer apply and are kept only as history.

Accepted in full, each verified in source:
- **1, app package unusable alongside the kit.** Confirmed by the `dupname` experiment (X6). Fixed in §1.4. X7 shows that same-path targets split by `exclude:` and `sources:` build.
- **3, kit boundary.** Confirmed: Types.swift:8-12, :27-31 and :66 are internal, and so are ForegroundStyle.swift:13 and OnColor.swift:6. The fix adds 4 promotions, `color(_: OIUColor)`, and 4 kit import lines.
- **4, inert fallback.** Confirmed: the styles sit at IconButton.swift:40, Button.swift:153 and Pressable.swift:37.
- **5, Box argument order.** Confirmed against `expected-spec.json`.
- **6, scheme and root theming.** Confirmed at subway layout.openui:80 and LayoutPanel.swift:44-60.
- **7, state unwrap.** Confirmed at StateStore.swift:48-66.
- **8, required action.** Confirmed at Button.swift:20.
- **9, testable imports.** Confirmed at Harness.swift:66 and PerformanceTests.swift:28-29.
- **10, parser seam.** Confirmed at LangTypes.swift:1-16.
- **11, WP dependency.** Fixed: I1 owns AppComponentNames.swift, and I2 waits for that commit.
- **12, line-number slices.** Fixed with marker-based extraction.
- **13, snapshot rebuilt in body.** Confirmed at SessionView.swift:70, :92.
- **14, widget-safety caveats.** Confirmed at SegmentedControl.swift:40-42 and SessionView.swift:20-27.
- **16a, 16b, 16d, 16e.** Fixed.
- **17, unchecked items.** Added to the Mac list.

Partly accepted:
- **2, stale presses.** The breakage is confirmed (WidgetHost.swift:57-75). I adopted re-finding on the current state, combined with the critique's second option of refusing on the digest only for positional addresses, and I added an explicit `.write` rule (`shown`, toggle-from-current). I did not refuse on a type change alone: `element(at:)` already checks the type per step.
- **15, README.** The Design and Actions sections and the loss of `minScale` are now listed. I rejected rooting addresses at the nearest statement-named ancestor for this pass:
  - A press from an older revision is already refused, and positional presses on changed state are refused.
  - A statement inside `@Each` occurs many times, so anchoring would need a uniqueness rule.
  - Both the renderer and Core would have to implement that rule identically.

  It is recorded as D9.

Rejected:
- **16c, `packages/swift-lang/Package.resolved` missing from the manifest.** The file exists in the checkout but is gitignored upstream (`swift-lang/.gitignore:3`, confirmed with `git check-ignore`). It is not an upstream file and is not vendored. §2.3 now says so, so the manifest stays complete.

# DynamicWidgetKit

DynamicWidgetKit loads a widget that a server describes and shows it as native
WidgetKit content. A downloaded widget is a *program*: a manifest plus two
files (an OpenUI layout that declares the default state, and optional
JavaScript actions). The package has three jobs:

- **Render** the layout in the widget extension with SwiftUI.
- **Handle presses** by updating bound state, running built-in actions or
  calling a JavaScript function through JavaScriptCore.
- **Persist** installed programs and their state in SQLite, shared between the
  app and the widget extension.

The package knows nothing about any particular program. Example programs and
the demo app live outside it.

[Browse the catalog](https://dynamicwidgetkit.winstondu.com) ·
[REST API](https://dynamicwidgetkit.winstondu.com/v1/programs?kit=6&limit=2) ·
[Program sources](Examples/Programs) · [Architecture](#architecture)

## Home Screen demos

Browse the catalog in Console, increment and reset Counter, check off items in
Travel, and refresh live NYC Subway arrivals. Select a preview to play the MP4.

[<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/6b99235/console.gif" width="400" alt="Console pages through Travel, NYC Subway and Counter, then returns to the first page">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/6b99235/console.mp4)
[<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/6b99235/counter.gif" width="400" alt="Counter rolls from zero to one to two, then resets to zero">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/6b99235/counter.mp4)

[<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/1289ea4/travel.gif" width="400" alt="Travel’s progress bar fills as Passport and Charger are checked, then shrinks to zero on Clear list">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/1289ea4/travel.mp4)
[<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/6b99235/subway.gif" width="400" alt="Refreshing NYC Subway updates A train arrivals toward Euclid Av while Manhattan arrivals stay in place">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/6b99235/subway.mp4)

Recorded on the iOS 26.5 simulator Home Screen with medium WidgetDemo widgets and kit version 5.
Use these recordings as a visual reference for the [WidgetDemo regression checks](#widgetdemo-regression-checks).

## Try the demo

Use Xcode 27 with Swift 6.4 and an iOS 18+ simulator. Open
`Examples/WidgetDemo/WidgetDemo.xcodeproj`, select the **WidgetDemo** scheme,
and run. The project references the package in this checkout.

The demo builds and signs without an App Group. In that mode the app shows
setup directions instead of its library, and the widget extension keeps its
own storage. Add Console widget to the Home Screen to download widgets, then add
**Display** widget and choose one. To share installed widgets between the app and the
extension:

1. Under **Signing & Capabilities**, add the **App Groups** capability with the
   same group to both the **WidgetDemo** and **WidgetExtension** targets.
2. Set the project's `DEMO_APP_GROUP` build setting to that group identifier.
   The value reaches both targets through the `DemoAppGroup` Info.plist key.
   If you regenerate the project, set it in `project.yml` as well.

With the group in place, the app keeps the permissions checklist on its first
screen. Download Counter, Travel, or Subway from the catalog, then browse the
installed widget gallery at small, medium, and large widget sizes. Add
**Display** to the Home Screen and select an installed program in its
configuration.

## WidgetDemo regression checks

Before merging changes that affect the demo, catalog, example programs,
renderer or action handling, run the [development tests](#development) and
repeat the affected flows on the Home Screen. For shared rendering or intent
changes, check all three programs. Add a regression test for any bug you fix.
When changing expected behavior, update these checks and the corresponding tests.

### Catalog and installation

- **Default build.** Launch without an App Group. The app shows setup directions.
  Add Display before installing anything and check that it points to Console.
  Use Console to page forward and back through compatible programs, two per page.
  Download each example. Its status should become **Downloaded** and it should
  appear in **Edit Widget → Widget** on Display. Select a different program for
  each placement.
- **Per-widget state.** With `Demo.perWidgetState` on (the default), add two
  Display widgets showing Counter. Each should count on its own. **Edit Widget →
  Widget Instance** should show New for a new widget, and list Shared, the existing instances by title and New.
  With it off, the Widget Instance row is gone and both widgets count together.
- **Shared App Group.** With the [setup above](#try-the-demo), check that the
  app and Console see the same downloads. Select an app-installed document in
  Display and confirm a widget tap persists when you reopen the app. Removing
  that document should prompt you to choose another on the affected Display.
- **Upgrades.** Set a nonzero count, check a packing item and refresh Subway
  before installing a compatible update. Check that the same placements still
  work and retain compatible state, including the saved board before refresh.
  Use the [upgrade fixtures](Examples/WidgetDemo/Tests/DemoTests.swift) when
  the catalog has no newer revision.

### Rendering and interaction

Check small, medium and large in light and dark appearance. The first frame
must contain readable text and usable controls, without clipping, yellow
backgrounds or red prohibition symbols. Subway uses a dark board in both
appearances. Check the installed widget as well as the generated snapshots.
Image rendering alone can miss platform views that WidgetKit cannot archive.

| Program | Action and expected result |
| --- | --- |
| Counter | Reset to zero, tap **Add one** twice quickly and verify 2. Reset again and verify 0. Repeat using the small icon buttons and the larger labeled buttons. Each change must animate the digits in place with a numeric text transition, not replace the value without animation. |
| Travel | Check Passport and Charger. Both labels strike through, the count reads **2 of 3 packed**, and the progress bar fills two thirds. Toggle Wallet on and off. **Clear list** clears all three checks and returns the count and bar to zero. Each change must animate the checkbox, strikethrough, count and progress bar in place, not replace the frame without animation. |
| NYC Subway | Without location access (denied or not determined), tap **Refresh** and verify the **Location off** fallback appears in small, medium and large. Then grant location access and simulate Brooklyn at `40.6782, -73.9442`. Tap **Refresh**. Check the station, route badges and ETAs. Medium and large show destinations by direction and a relative update time. The station and refresh button must remain visible as that label grows. Refresh again and verify the age resets and changed text/ETAs animate between entries rather than replacing without animation. |

The Nostrand Av test fixture yields **2, 4 and 12 arrivals** in small, medium
and large. Live service varies. Verify that expired fixture arrivals give
**No arrivals — tap refresh**, and that refreshing more than 25 miles from
the nearest station shows vacation mode. The location smoke test can skip
without permission or a nearby simulated location. Report any skips with
the OS, widget size and program revision tested.

For each interaction, check both the saved state and the visible update without
leaving the Home Screen. Record any delay and whether a page swipe was needed.
On the iOS 27 simulator, Counter reset and Subway refresh sometimes saved
successfully while the tile still showed the previous frame. Track that as a
redraw issue even if the intent replay test passes.

## Where the example widgets come from

The demo doesn't bundle its example widgets. The app and the Console widget
load them at runtime from the catalog server at
`https://dynamicwidgetkit.winstondu.com`, set as `Demo.origin` in
`Examples/WidgetDemo/Shared/Services.swift`. The server is the Cloudflare
Worker in [Server](Server). It lists programs at `GET /v1/programs?kit={kitVersion}`
and serves each immutable bundle at `/v1/programs/{programKey}/revisions/{revision}`.
`WidgetCatalog` sends this build's kit version, so the demo lists only the
newest revision of each program written for it, and checks each download's
digest before installing it.

The bundles are built from the sources in [Examples/Programs](Examples/Programs)
when the catalog is published, so a change to a program shows up in the demo
only after the catalog is republished with a new revision. `WidgetCatalog`
accepts only HTTPS origins. To test against your own catalog, deploy the Worker
(see [Server](Server)) and point `Demo.origin` at its HTTPS URL.

This build runs [kit version 6](#kit-version). The example revisions are Counter
6, Travel 5 and Subway 9. The demo lists each program once the catalog serves
a revision for kit version 6.

## Architecture

OpenUI turns source and state into a tree of native views and identifies the
control behind a tap. DynamicWidgetKit decides which programs can run, supplies
the state for each timeline entry, and saves the result of each interaction.
WidgetKit archives the first frame and decides when to display updated entries.

### DynamicWidgetKit package

Link `DynamicWidgetKit` in the app and widget extension. It re-exports Core
and Script. Link `DynamicWidgetKitIntents` only in the extension.

| Target | Responsibility |
| --- | --- |
| [DynamicWidgetCore](Sources/DynamicWidgetCore) | Validates programs for each supported family, evaluates presses without SwiftUI, and stores programs and per-account state in SQLite. |
| [DynamicWidgetScript](Sources/DynamicWidgetScript) | Runs each JavaScript action or refresh in a fresh JavaScriptCore context with the capabilities supplied by the host. |
| [DynamicWidgetKit](Sources/DynamicWidgetKit) | Downloads and verifies bundles, defines the kit's component library, prepares and renders entries, and coordinates installation, scripts, network access and saves through `WidgetHost`. |
| [DynamicWidgetKitIntents](Sources/DynamicWidgetKitIntents) | Turns a widget button tap into an `ExecuteWidgetAction` App Intent that calls the registered host. |

### OpenUI Swift engine package

The [engine](https://github.com/winstondu/openui/blob/winston/widgetkit-simplify/packages/swift-lang/Package.swift) defines how to read a
layout, evaluate it against state, and render it with a component library.
It also defines how to describe a tap so another process can handle it.

| Target | Responsibility | Used by |
| --- | --- | --- |
| `OpenUILang` | Parses and evaluates layouts, assigns element addresses, and defines serializable `PressRequest` values for actions and bound writes. | App and extension |
| `OpenUIMacros` | Generates typed component and function definitions at compile time. | Compiler |
| `OpenUI` | Prepares a synchronous `OpenUISnapshot`, renders it with `OpenUISnapshotView`, and lets the host choose how to deliver presses. | App and extension |
| `OpenUIApp` | Provides the live `OpenUIView`, streaming updates, setup modifiers and typed action and tool handlers. | App only |

### Intelligent UI Swift package

[Intelligent UI](https://github.com/winstondu/openui/blob/winston/widgetkit-simplify/packages/libraries/intelligent-ui-swift/Package.swift)
provides the SwiftUI implementations of components such as `Title`, `Row` and
`Checkbox`. It defines how they look, lay out their children and respond to input.

| Target | Responsibility | Used by |
| --- | --- | --- |
| `OpenUIIntelligentUI` | Supplies the components, functions and theme shared by widgets and the main iOS app, including `IntelligentUI.sharedLibrary`. | App and extension |
| `OpenUIIntelligentUIApp` | Assembles the full `IntelligentUI.library` with nine additional components, including forms, text inputs, sliders and date pickers. | App only |

### Linking the packages

DynamicWidgetKit's [root manifest](Package.swift) depends on OpenUI from the
`winston/widgetkit-simplify` branch of [winstondu/openui](https://github.com/winstondu/openui/tree/winston/widgetkit-simplify).
For live content, add `OpenUIApp` or `OpenUIIntelligentUIApp` from that package
to your app target. The latter re-exports the former. SwiftPM resolves one copy
of OpenUI for the app and the kit.

### From download to Home Screen

1. **Install.** Console or the app asks `WidgetCatalog` for compatible revisions
   and verifies the bundle's SHA-256 digest. `WidgetHost` checks the layout,
   script functions and permissions, then installs the revision and migrates
   compatible saved state.
2. **Prepare the first frame.** The demo's [timeline provider](Examples/WidgetDemo/Widgets/Display.swift)
   refreshes data if due. `DynamicWidget` supplies saved values, family and entry
   time. `DynamicWidgetView` uses OpenUI to draw the complete snapshot synchronously,
   with text selection disabled so WidgetKit can archive the labels.
3. **Handle a tap.** OpenUI supplies the element address and press. The kit adds
   the document ID, revision, family, entry time and state digest. The extension
   sends this request through an App Intent. An in-app preview can call the same
   host directly.
4. **Save and reload.** Core finds the control again in the latest state.
   Counter increments with `@Set`, Travel writes a bound checkbox, and Subway
   calls JavaScript to fetch arrivals using the host's location capability.
   The host saves the result and requests a timeline reload. See [Actions](#actions)
   for how repeated taps and stale list positions are handled.

## OpenUI

The OpenUI Swift sources come from Thesys's OpenUI project under the MIT
license. Changes for widgets are made on the `winston/widgetkit-simplify`
branch of [winstondu/openui](https://github.com/winstondu/openui/tree/winston/widgetkit-simplify),
and its tests run there. Run `swift package update openui` to pick up new commits.

## Use the package

1. **Open a store.** `WidgetStore(url:account:)` opens the SQLite database. Use
   the same file in the App Group container from the app and the extension.
   `account` scopes everything stored; keep it local to your app.
2. **Create and register a host.** `WidgetHost(store:kind:capabilities:)` ties
   the runtime, the script bridge and the store together. `kind` is the
   WidgetKit kind whose timelines reload after a button runs. `capabilities`
   are async functions that scripts may call, keyed by name (the demo registers
   `location`). Call `WidgetHost.register { ... }` in the app and in the widget
   bundle's initializer, so `ExecuteWidgetAction` can find the host with
   `WidgetHost.current()`.
3. **Install programs.** `WidgetCatalog(origin:)` lists a catalog with
   `page(cursor:limit:ifNoneMatch:)`, which asks for the newest revision of
   each program for this build's kit version, and downloads and verifies a bundle with
   `program(for:)`. Pass the result to `host.install(_:digest:)`. Installing
   validates the program, rejects it if it asks for a capability the host does
   not have or names a script function that `actions.js` does not define, and
   migrates the saved state of an older revision. The catalog client holds no
   browsing state; paging, caching and download progress belong to the app.
4. **Render.** In the timeline provider, call `host.refresh(documentID:)` to run
   the program's refresh function. It does nothing if the program has none or
   the document changed within `minimumInterval` (5 minutes by default). Then
   build a `DynamicWidget(document:now:)` for each entry date. It validates
   each family and prepares its evaluation state. Pass the provider's
   `context.displaySize` through the entry to `DynamicWidgetView` for viewport
   sizing. Apply `.executesWidgetActionsInExtension()` to route presses through
   `ExecuteWidgetAction`. Controls are inert without a handler.

```swift
import DynamicWidgetKit
import DynamicWidgetKitIntents

// In the app and the widget bundle. `currentLocation` is a ScriptCapability:
// an async function from one JSONValue to another.
WidgetHost.register {
    WidgetHost(store: try WidgetStore(url: databaseURL, account: "local"),
               kind: "Display", capabilities: ["location": currentLocation])
}

// Timeline provider: refresh if due, then render one entry.
let host = try WidgetHost.current()
_ = try? await host.refresh(documentID: id)
if let document = try host.store.document(id: id) {
    let widget = DynamicWidget(document: document, now: entryDate)
    // ...
}

// Widget view
DynamicWidgetView(widget: widget, displaySize: entry.displaySize)
    .executesWidgetActionsInExtension()
```

For an in-app preview, pass a family and handle taps directly:

```swift
DynamicWidgetView(widget: widget, family: .systemMedium)
    .widgetActionHandler(.perform { try? await host.perform($0) })
```

With a family, the view adds the 16 pt margin that WidgetKit would add and
draws the root background (or a plain system background) behind it. When a program cannot render, the view shows an
error card with the reason instead of a blank widget. Programs that declare any
permission are marked privacy-sensitive.

Every failure is a `WidgetError`. Reload the affected WidgetKit kind after you
install, rename or remove documents or switch accounts. `clearAccount()`
removes the account's documents, their per-widget copies, stored revisions and records.

### State for each placed widget

By default, every widget that shows a document shares its state, so two Counter
widgets count together. Pass `perWidgetState: true` to `WidgetStore(url:account:perWidgetState:)`
in the app and the extension to give each placed widget its own copy:

- A document id may carry a copy: `WidgetStore.address(document:instance:)`
  returns `"<document>#<copy>"`. Pass it anywhere a document id goes
  (`store.document(id:)`, `host.refresh(documentID:)`, `DynamicWidget`, button
  requests). A new copy reads as the program's defaults, and a refresh
  program refreshes it at once. It is stored on its first save, so copies that
  configuration screens and previews only read leave nothing behind.
- A bare document id is the document's shared copy, so widgets placed before
  you turned the option on keep their state.
- Without `perWidgetState`, the copy part is ignored, and every address reads
  and writes the document's most recently created copy.
- Catalog updates migrate every copy. `instances(of:)` lists a document's
  copies, and `removeInstance(_:)` deletes one.

WidgetKit tells a timeline provider nothing about which placement it is
drawing, so the copy has to be stored in the widget's configuration.
`DynamicWidgetKitIntents` provides the choices for that:

```swift
struct SelectWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a widget"
    @Parameter(title: "Widget") var widget: WidgetEntity?
    @Parameter(title: "Widget Instance") var instance: WidgetInstanceEntity?
    var documentID: String? { widget.map { WidgetStore.address(document: $0.id, instance: instance?.id) } }

    // The row shows only when the instance has a value; it gets one only with perWidgetState.
    static var parameterSummary: some ParameterSummary {
        When(\.$instance, .hasAnyValue) {
            Summary { \.$widget; \.$instance }
        } otherwise: {
            Summary { \.$widget }
        }
    }
}

struct WidgetInstanceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Widget Instance"
    static let defaultQuery = WidgetInstanceQuery()
    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(_ choice: WidgetInstanceChoice) { id = choice.id; title = choice.title }
}

struct WidgetInstanceQuery: EntityQuery {
    // Depend only on other parameters: a query that depends on its own parameter
    // leaves the configuration screen without options.
    @IntentParameterDependency<SelectWidgetIntent>(\.$widget) var widget
    func entities(for identifiers: [String]) async throws -> [WidgetInstanceEntity] {
        try identifiers.map { WidgetInstanceEntity(try WidgetInstancePicker.choice(for: $0, in: store)) }
    }
    func suggestedEntities() async throws -> [WidgetInstanceEntity] {
        try WidgetInstancePicker.choices(for: widget?.widget.id, in: store).map(WidgetInstanceEntity.init)
    }
    func defaultResult() async -> WidgetInstanceEntity? {
        (try? WidgetInstancePicker.defaultChoice(in: store)).map(WidgetInstanceEntity.init)
    }
}
```

`choices(for:in:)` offers the shared state, each existing instance and "New".
`defaultChoice(in:)` gives each newly placed widget a new instance with
`perWidgetState`, and nothing without it, which hides the row. Use an entity
for the instance, not a `String` parameter: a string default shows its raw id.
If the system reuses one default for several placements, those widgets share
until a different instance is chosen. A picker that stores one document id, such as a
`String` parameter, can use `WidgetInstancePicker.documents(in:)` instead. Its
values are addresses, and without `perWidgetState` it lists plain documents.

The demo turns all of this on or off with `Demo.perWidgetState` in
[Services.swift](Examples/WidgetDemo/Shared/Services.swift). Keep one intent type
for the kind whichever way the switch is set: a placed widget saved with a
different intent type than the kind now uses draws only a placeholder. WidgetKit keeps the
settings each placed widget was added with, so if you change the perWidgetState boolean,
remove and add Display widgets again to gain or lose the row. A widget that keeps
the row after the switch goes off is offered only Shared there, which is what it
uses anyway. Its row shows its old title until Shared is picked, because WidgetKit
keeps a widget's titles.

## Download format

Each program is an immutable JSON bundle:

```json
{
  "programKey": "counter",
  "revision": 6,
  "title": "Counter",
  "summary": "Count from 0, even offline.",
  "permissions": [],
  "network": [],
  "families": ["small", "medium", "large"],
  "kitVersion": 6,
  "files": {
    "layout.openui": "$count = 0\n...",
    "actions.js": ""
  }
}
```

- `permissions` names the host capabilities that `actions.js` may call.
- `network` lists the exact lowercase hosts that `fetch` may reach.
- `refresh` (optional) names the `actions.js` function the host runs on a
  timeline reload.
- `kitVersion` must be `6`, the kit version of this build (see below).

The sources are under `Examples/Programs/<key>/` as `program.json`,
`layout.openui` and `actions.js`. `layout.openui` also holds the program's
initial state, in its `$name = default` declarations.

### Kit version

`WidgetProgram.kitVersion` is **6**. It identifies the component library,
OpenUILang revision, JavaScript context and download format a build supports.
Only programs with that exact `kitVersion` run. Older documents stay listed,
including those whose bundles used `libraryVersion` and `languageVersion`.
The decoder reads the old library version as the kit version and ignores the
`state.json` file that bundles before kit version 6 carried. An incompatible
program shows an error card until a matching revision replaces it.

The catalog keeps revisions for every kit version. `WidgetCatalog` requests
`GET /v1/programs?kit=6` to list each program's latest compatible revision.
Programs without a matching revision are omitted.

When a change to the kit is not compatible with existing programs, increment
`WidgetProgram.kitVersion`, then publish a new revision of each program with
the new `kitVersion`. Revisions stay unique per program across kit versions, so
the new revision takes the next number. Clients of the old build keep receiving
the newest revision for their version; a fix for them is published as another
revision with the old `kitVersion`. An installed document from an older kit
version updates when its program has a revision for the new version with a
higher number; an installed document never moves to a lower revision, so after
such a fix also publish the new version's program again as a higher revision.

## Layouts

`layout.openui` is OpenUILang source. Statements are `name = expression`; the
statement named `root` must be a `Widget`. State variables are declared with a
default, such as `$count = 0`, and stored without the `$`. The declaration is
the variable's only default. Every statement must be reachable from `root`; an
unused one is an error.

Two read-only variables are injected: `$family` (`"small"`, `"medium"` or
`"large"`) and `$now` (the Unix time in **milliseconds** of the entry being
rendered, as `Date.now()` in JavaScript).

### Components (kit version 6)

Arguments are positional. A `?` marks an optional argument. Use `null` to skip
one before a later argument. The [kit library spec](Tests/DynamicWidgetCoreTests/Fixtures/kit-library.json)
lists the types, choices and function signatures.

```text
Widget(children, gap?, align?, background?, scheme?)
Time(at, format?, size?, color?)
Progress(value, color?)
Layers(children, align?)

Col(children, gap?, align?)
Row(children, gap?, align?, justify?, wrap?)
Box(children?, direction?, gap?, padding?, background?, radius?, border?, width?, height?, flex?, align?, justify?, wrap?)
Card(children, variant?, gap?, padding?)
Spacer()
Divider()

Title(text, size?, color?)
Text(text, size?, color?, weight?, italic?, lineThrough?, tabularNums?, maxLines?)
Caption(text, color?)
Label(text)
Badge(text, color?, icon?)
Icon(name, size?, color?)
Chart(type, data, x?, series?, format?, stacked?, height?)

Button(label, action, variant?, color?, size?, icon?, disabled?, block?)
IconButton(icon, action, label?, variant?)
Pressable(children, action, selected?, padding?, background?, radius?)
Checkbox(checked, label, lineThrough?, rules?)
RadioGroup(value, options, label?, variant?, rules?)
SegmentedControl(value, options, block?)
```

- `Widget` fills the widget with a column. Its background becomes WidgetKit's
  container background. Pass `"light"` or `"dark"` as the fifth argument to
  set the theme, as in `Widget([content], 2, "start", "#000000", "dark")`.
- `gap` and `padding` count 4-point steps. A gap of `1.5` is 6 pt.
  `Row` and `Col` support cross-axis alignment (`start`, `center`, `end`,
  `stretch`). `Row` also supports `justify` (`start`, `center`, `end`,
  `between`) and `wrap`. `Spacer()` takes the free space in a row.
  `Divider()` draws a horizontal rule. `Layers` overlays its children.
- `Box` takes a direction (`row` or `col`), a radius such as `"full"`, then
  a boolean border **before** width and height. Sizes can be numeric or CSS
  lengths such as `"100%"`. A route badge with a 22 × 22 frame is
  `Box([Text("A", "xs", "#FFFFFF", "semibold")], "row", 0, 0, "#0039A6", "full", false, 22, 22, null, "center", "center")`.
- `Text` sizes are `xs`, `sm`, `md`, `lg`. Weights are `normal`, `medium`,
  `semibold`. `Title` supports `sm` through `3xl`. Use Lucide names such as
  `"rotate-ccw"` for icons. Props typed as `Color` accept theme tokens such
  as `ink` and `muted`, or CSS colors. Buttons and badges have their own
  color choices.
- `Time` takes Unix milliseconds. Its formats are `relative` (default),
  `timer`, `offset`, `time` and `date`. The system updates its locale-aware
  text between timeline entries. `Progress` draws a linear bar with its
  value clamped to 0…1.
- Every `Button`, `IconButton` and `Pressable` requires an [action](#actions).
  Use a string label for `Button` and a child array for a custom `Pressable`.
  Bind `Checkbox` to a declared Boolean and `RadioGroup` or `SegmentedControl`
  to a declared string, for example `Checkbox($passport, "Passport", true)`.

Keep all options and chart rows visible in the available frame. Wide
segmented controls, long charts, legends and wide Markdown tables can clip.
Scrolling and the chart legend's “Show more” control are unavailable in a
widget. The kit rejects inline links in text.

### Formatting functions

OpenUI writes `@Format` and `@FormatDate` results in **en-US**. Use `Time` for
dates that should follow the user's locale.

- `@Format(value, kind?, decimals?, currency?)` supports `number` (default),
  `currency`, `percent` and `compact`. Fraction digits are capped at 0…10,
  defaulting to 2 for number and currency and 1 for percent and compact.
  Only currency pads trailing zeroes. Its default code is `USD`.
  `@Format(12345.678)` yields `12,345.68` and `@Format(45, "percent")` yields `45%`.
- `@FormatDate(date, style?)` accepts Unix milliseconds, an ISO date-time
  or a calendar date such as `"2026-10-09"`. Styles are `date` (default),
  `short`, `long`, `weekday`, `month`, `time`, `datetime` and `iso`. Use a
  timestamp or date-time for `time` and `datetime`. The default time zone is
  the device's. `@FormatDate("2026-10-09", "short")` yields `Oct 9`.

### Example

This counter uses round buttons and changes the number's size by family.
The [full program](Examples/Programs/counter) uses labelled buttons on
medium and large widgets.

```text
$count = 0
large = $family == "large"
root = Widget([
    Caption("Count"),
    Title(@Format($count, "number", 0), large ? "3xl" : "2xl"),
    Row([
        IconButton("plus", @Set($count, $count + 1), "Add one", "solid"),
        IconButton("rotate-ccw", @Reset($count), "Reset")
    ], 2)
], 1)
```

### How the language relates to OpenUI

[KitLibrary](Sources/DynamicWidgetKit/KitLibrary.swift) selects 19 components
from Intelligent UI's shared groups with their upstream positional signatures.
It adds `Widget`, `Time`, `Progress`, `Layers` and the `@Execute` action. Core
uses the same library's generated spec and function implementations for
validation and press handling that SwiftUI uses to render the layout.

OpenUILang built-ins such as `@Each`, `@Filter` and `@Ceil` are available
alongside Intelligent UI's functions except `@Now`, `@Today`, `@Random`,
`@Pick` and `@Shuffle`. Use `$now` for the entry date. Fetch data in a
script, since layouts reject queries and mutations.

## Actions

A press runs one step or a sequence written as `Action([...])`.

- `@Set($key, expression)` sets a declared state variable.
- `@Reset($key)` restores its layout default.
- `@Execute("function", args?)` runs a top-level function from `actions.js`.
  Place all script steps at the end of the sequence.

Only these three steps are supported. The kit reserves `$family` and `$now`
for reading. Bound controls write their declared state directly.

OpenUI identifies a control by its address in the evaluated tree. An address
is stable for one program revision and state shape. A `WidgetActionRequest`
carries the encoded press, document ID, revision, family, entry time and
state digest. The App Intent asks the host to evaluate the current state at
that entry time and find the control again.

A different revision, a missing or disabled control, or a changed state for
a list position such as an `@Each` item causes the host to refuse the press
and reload the timeline. Other presses apply to the newest state, so two quick
taps on Counter both count and two quick taps on a checkbox toggle it twice.

### JavaScript

`@Execute` calls `function name(ctx)` in a fresh JavaScript context, and so
does `refresh`. `ctx.state` is the current state, `ctx.args` the step's
arguments, and `ctx.now` the time in **milliseconds**. The function returns the
new state object or changes `ctx.state`; keys it leaves out keep their defaults,
and keys the layout does not declare are an error. The function may be async.
`eval` and `Function` are not available.

Each capability that the manifest lists in `permissions`, and that the host
provides, is a global async function taking one JSON value, for example
`await location()`. A program that asks for a capability the host lacks does
not install.

`fetch(url, options?)` is always defined and returns `{status, ok, headers,
text(), json()}`. It sends only HTTPS GET requests without a body to a host in
`network`, on the default port, without credentials in the URL, and with no
`Host` header for another host. It follows no redirects and sends no cookies.

### Limits

- Layout 32 KiB, `actions.js` 128 KiB, encoded state 64 KiB, encoded bundle
  256 KiB (`WidgetProgram.Limit`).
- A script run times out after 10 seconds.
- A `fetch` response may be at most 512 KiB and must finish within 8 seconds.

## Design

Kit version 5 drops the guarantee that a server can restyle every part of
a widget. OpenUI's theme now controls typography, control shapes and visual
variants. A program can still change the content, layout, spacing, colors and
available variants without an app update. Changing the underlying visual
design requires a new kit release.

When porting a layout, replace style objects with component arguments and
SF Symbols with Lucide names. The old `tint`, `white`, `black` and `transparent`
tokens are gone. Use theme colors or explicit CSS values. Text auto-shrink
(`minScale`) is gone too. Choose a type size per family and shorten long
labels before rendering. Inspect the result in each widget size and color scheme.

## Development

Use Xcode 27 with Swift 6.4, Node.js 22.13 or newer, and XcodeGen. Run these
checks from the repository root. For the demo, set `SIMULATOR_UDID` to the
identifier of an installed iOS 18 or later simulator.

```sh
swift build && swift test
npm --prefix Server install
npm --prefix Server test

# Regenerate the demo project after changing project.yml.
xcodegen generate --spec Examples/WidgetDemo/project.yml
xcodebuild test -project Examples/WidgetDemo/WidgetDemo.xcodeproj -scheme WidgetDemo \
    -destination "platform=iOS Simulator,id=$SIMULATOR_UDID"
```

The standalone packages test the shared renderer and live app library.
Root tests cover the runtime, store, script bridge, host, catalog and view.
`DynamicWidgetKitTests` checks the generated library spec, validates examples
in each family and verifies that Core resolves the same press addresses the
renderer emits.

The package excludes `Examples` and `Server`. See [Server](Server) for local
catalog development and release instructions.

# DynamicWidgetKit

DynamicWidgetKit loads a widget that a server describes and shows it as native
WidgetKit content. A downloaded widget is a *program*: a manifest plus three
files (an OpenUI layout, optional JavaScript actions, and default state). The
package has three jobs:

- **Render** the layout in the widget extension with SwiftUI.
- **Run actions** when someone taps a button: built-in state changes, or a
  JavaScript function run with JavaScriptCore.
- **Persist** installed programs and their state in SQLite, shared between the
  app and the widget extension.

The package knows nothing about any particular program. Example programs and
the demo app live outside it.

[Browse the catalog](https://dynamicwidgetkit.winstondu.com) ·
[REST API](https://dynamicwidgetkit.winstondu.com/v1/programs?limit=2) ·
[Program sources](Examples/Programs)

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

This build is kit version 4 (see [Kit version](#kit-version)). The examples are
at counter revision 4, travel revision 3 and subway revision 5, all for kit
version 4, and the demo shows them only once the catalog serves those revisions.

## Targets

| Target | Contents | Link it to |
| --- | --- | --- |
| `DynamicWidgetCore` | Programs, the layout runtime, the typed `WidgetNode` tree, `WidgetStore` (SQLite). No UI. | Comes with `DynamicWidgetKit` |
| `DynamicWidgetScript` | `ProgramScript`, the JavaScriptCore bridge that runs `actions.js` | Comes with `DynamicWidgetKit` |
| `DynamicWidgetKit` | The SwiftUI renderer, `WidgetHost`, the `WidgetCatalog` client. Re-exports Core and Script. | The app and the widget extension |
| `DynamicWidgetKitIntents` | `ExecuteWidgetAction`, the App Intent that runs widget buttons | The widget extension only |

The products are `DynamicWidgetKit` and `DynamicWidgetKitIntents`. The package
uses OpenUILang 1.3.0 to parse and evaluate layouts. Core builds in the Swift 6
language mode; the other targets still use the Swift 5 mode with strict
concurrency checks.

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
   build a `DynamicWidget(document:now:)` for each entry date. It renders the
   layout for every family at that date. Draw it with
   `DynamicWidgetView(widget:)` and apply `.executesWidgetActionsInExtension()`
   so buttons run `ExecuteWidgetAction`. Without an action handler, buttons draw
   as inert content.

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
DynamicWidgetView(widget: widget).executesWidgetActionsInExtension()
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
removes the account's documents, stored revisions and records.

## Download format

Each program is an immutable JSON bundle:

```json
{
  "programKey": "counter",
  "revision": 4,
  "title": "Counter",
  "summary": "Count from 0, even offline.",
  "permissions": [],
  "network": [],
  "families": ["small", "medium", "large"],
  "kitVersion": 4,
  "files": {
    "layout.openui": "$count = 0\n...",
    "actions.js": "",
    "state.json": { "count": 0 }
  }
}
```

- `permissions` names the host capabilities that `actions.js` may call.
- `network` lists the exact lowercase hosts that `fetch` may reach.
- `refresh` (optional) names the `actions.js` function the host runs on a
  timeline reload.
- `kitVersion` must be `4`, the kit version of this build (see below).

The sources are under `Examples/Programs/<key>/` as `program.json`,
`layout.openui`, `actions.js` and `state.json`.

### Kit version

`kitVersion` names the build of DynamicWidgetKit a program is written for: its
component library, its OpenUILang version (the kit pins one), its JavaScript
context and this bundle format. `WidgetProgram.kitVersion` is the version a
build runs, currently `4`; it continues the numbering of the former
`libraryVersion` field, which together with `languageVersion` it replaces. A
program runs only when its `kitVersion` equals the build's; any other value is
rejected as `unsupportedProgram("kit version")`. Programs stored by earlier
builds, which carry `libraryVersion` instead, still decode with that number as
their kit version, so their documents stay listed. Kit version 3 programs and
all `libraryVersion` programs (the last was 3) render the error card until a
revision for kit version 4 replaces them.

The catalog keeps revisions for every kit version. `WidgetCatalog` asks for
`GET /v1/programs?kit=4`, which lists for each program only its newest revision
published for exactly that version and omits programs that have none.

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
default, such as `$count = 0`, and stored without the `$`. `state.json` may
override those defaults but may not add keys. Every statement must be reachable
from `root`; an unused one is an error.

Two read-only variables are injected: `$family` (`"small"`, `"medium"` or
`"large"`) and `$now` (the Unix time in **milliseconds** of the entry being
rendered, as `Date.now()` in JavaScript).

### Components (kit version 4)

Arguments are positional. `style` is the kit's own addition and always comes
after the parameters that OpenUI's components have.

```
Widget(children: any[], gap?: number, align?: Align, style?: Style)   the root, a column filling the widget
Col(children: any[], gap?: number, align?: Align, style?: Style)      a vertical layout
Row(children: any[], gap?: number, align?: Align, style?: Style)      a horizontal layout
Layers(children: any[], align?: Align, style?: Style)                 children layered front to back, the last in front
Text(text: string, style?: Style)
Time(at: number, format?: "relative" | "timer" | "offset" | "time" | "date", style?: Style)
Icon(name: string, style?: Style)                                     an SF Symbol
Progress(value: number, style?: Style)                                0 through 1, clamped
Button(content: any, action: ActionExpression, style?: Style, label?: string, disabled?: boolean)
Spacer(minLength?: number)
Divider(style?: Style)

Align = "start" | "center" | "end" | "baseline"
```

- `gap` counts 4-point steps, as in OpenUI: `gap: 2` is 8 points, and
  fractional steps such as `0.5` are allowed. Negative values count as 0.
  Without `gap`, SwiftUI's default spacing applies.
- `align` places children across the layout's axis. In a `Col` (and
  `Widget`), `start` and `end` are the leading and trailing edges; in a `Row`
  they are the top and bottom, and `baseline` lines up the first text
  baselines; in `Layers` they are the leading and trailing edges. `baseline`
  counts as `center` outside a `Row`.
- `Row` defaults to `center`, as OpenUI's `Row` does. `Widget`, `Col` and
  `Layers` default to `start`. (OpenUI's `Col` defaults to `stretch`, which
  `Align` does not have; `start` is the closest look.)
- `children` may contain nested arrays (from `@Each`) and `null` (from
  ternaries); both are flattened away.
- `Time.at` is Unix milliseconds, like `$now`. The text keeps updating
  without a new timeline entry. `format` defaults to `relative`.
- `Button.content` is one element or a string. `action` is described under
  [Actions](#actions). `label` is the accessibility label. `disabled: true`
  draws the button disabled and makes the host refuse its action.
- `Spacer.minLength` is in points.

### Style

`style` is an object literal or a variable holding one, so a layout defines its
own design tokens: `title = {size: 18, weight: "bold"}`, then
`Text($station, title)`. All keys are optional; an unknown key, a wrong type or
a bad color is a layout error. A key that is not set keeps the inherited or
system value.

Units: `padding`, `paddingX` and `paddingY` count 4-point steps like `gap`
(points = max(0, n) × 4). Every other number is in points.

Text (applies to the node and its descendants):

- `size`: font size in points.
- `weight`: `light`, `normal`, `medium`, `semibold`, `bold` or `heavy`.
- `design`: `default`, `rounded`, `serif` or `monospaced`.
- `color`: the foreground color.
- `maxLines`: the maximum number of lines, a whole number.
- `minScale`: how far text may shrink to fit, from 0 to 1.
- `tabularNums`: `true` for digits of equal width.
- `tracking`: extra space between letters, in points.
- `textAlign`: `start`, `center` or `end` for multiline text.

Box (applied in this order: padding, frame, background, opacity):

- `padding`, `paddingX`, `paddingY`: padding on all sides, left and right, or
  top and bottom, in 4-point steps (`paddingX: 3` is 12 points).
- `width`, `height`: a number of points, or `"100%"` for all the space offered.
  Without them a layout is as large as its content.
- `minWidth`, `minHeight`: minimum size in points.
- `align`: where the content sits in a larger frame: `topStart`, `top`,
  `topEnd`, `start`, `center`, `end`, `bottomStart`, `bottom` or `bottomEnd`.
- `background`: a fill color. On the root it becomes the widget's container
  background.
- `radius`: corner radius in points for the background, or for clipping
  without one; `"full"` makes a capsule (a circle when width and height are
  equal).
- `opacity`: from 0 to 1.

Environment (applies to the node and its descendants):

- `tint`: the tint color, which `"tint"` colors and progress bars use.
- `scheme`: `light` or `dark`, which decides what `ink` and `muted` look like.
  Nothing chooses a scheme for you: a dark background needs `scheme: "dark"`.

Colors are OpenUI's token names, drawn as SwiftUI's hierarchical styles:
`ink` (primary), `muted` (secondary), `faint` (tertiary), `surface`
(quaternary) and `transparent` (clear); and `tint`, `white`, `black`,
`#RRGGBB` or `#RRGGBBAA`.

### Formatting functions

Both have OpenUI's names, parameters and defaults, and format in the device's
locale and time zone (OpenUI's always write en-US). An invalid value or date is
a layout error (`invalidLayout`), so the widget shows the error card.

- `@Format(value, kind?, decimals?, currency?)`: `kind` is `"number"`
  (default), `"currency"`, `"percent"` or `"compact"`. `decimals` caps the
  fraction digits (0 to 10; default 2, or 1 for percent and compact); only
  currency pads to it, so `@Format(600)` is `600` and `@Format(12345.678)` is
  `12,345.68` in en-US. Percent does not multiply: `@Format(45, "percent")` is
  `45%`. `currency` is a three-letter code (default `USD`); compact with a
  currency is a compact amount (`$1.2M`). Halves round away from zero.
- `@FormatDate(date, style?)`: `date` is Unix milliseconds (such as `$now`),
  an ISO 8601 string, or a `"YYYY-MM-DD"` calendar date, which is never shifted
  by the time zone. `style` is `"date"` (default, `Oct 9, 2026` in en-US),
  `"short"` (`Oct 9`), `"long"` (`Friday, October 9, 2026`), `"weekday"`
  (`Fri`), `"month"` (`Oct 2026`), `"time"` (`9:30 PM`), `"datetime"`
  (`Oct 9 at 9:30 PM`) or `"iso"` (`2026-10-09`, the day in the device's time
  zone). An ISO date-time without an offset is read in the device's time zone.
  Like OpenUI, it also reads the English dates JavaScript's `Date` reads, such
  as `"Oct 9, 2026"`, `"10/9/2026"` or `"2026-10-09 21:30"`.

Everything else is OpenUILang's own expression language: arithmetic, string
`+`, ternaries, `@Each`, `@Filter`, `@Ceil`, `@Round`, `@Floor`.

### Example

```
$count = 0

// Design tokens: plain object literals, chosen per family
large = $family == "large"
caption = {size: large ? 15 : 12, weight: "semibold", color: "muted"}
number = {size: large ? 72 : 40, weight: "bold", design: "rounded", tabularNums: true, minScale: 0.5, maxLines: 1}
pill = {size: 14, weight: "semibold", paddingX: 3, paddingY: 1.5, radius: "full", color: "white", background: "tint"}

add = Button(Text("Add one"), @Set($count, $count + 1), pill, "Add one")
reset = Button(Icon("arrow.counterclockwise"), @Reset($count), {}, "Reset", $count == 0)
updated = Text("Opened " + @FormatDate($now, "time"), {size: 11, color: "faint"})
root = Widget([Text("Count", caption), Text(@Format($count), number), Row([add, reset], 2), updated], 1.5, "start", {background: "#101418", scheme: "dark"})
```

### How the language relates to OpenUI

The layout language is aligned with OpenUI's own component library (the
Intelligent UI library; its SwiftUI version is `OpenUIIntelligentUI`), so a
concept that both have is written the same way in both:

- **Names and parameter order.** `Col(children, gap?, align?)` and
  `Row(children, gap?, align?)`, `Text(text, …)`, `Icon(name, …)`, `Spacer`,
  `Divider`, the `disabled` flag of `Button`, and the functions `@Format` and
  `@FormatDate` with OpenUI's signatures and defaults. `Align` uses OpenUI's
  `start`, `center` and `end`.
- **Units.** `gap` and padding count 4-point steps, as in OpenUI's `Spacing`
  rule; other lengths are points; `"100%"` and radius `"full"` are OpenUI
  values; times are Unix milliseconds, as in OpenUI's date functions.
- **Values.** The color tokens `ink`, `muted`, `faint` and `surface`; the
  weights `normal`, `medium` and `semibold`; `maxLines` and `tabularNums`
  (parameters of OpenUI's `Text`, style keys here).

What is widget-specific, and why:

- **`Widget`** is the root instead of OpenUI's `Col`: it fills the widget, and
  its `background` becomes WidgetKit's container background.
- **`Layers`** overlays children (a SwiftUI `ZStack`); OpenUI has no layering
  component. `baseline` alignment and the `Align` default of `Col` differ for
  the same reason: they follow SwiftUI stacks rather than CSS flexbox
  (OpenUI's `stretch`, `justify` and `wrap` do not exist here).
- **`Time`** is SwiftUI's self-updating date text. A widget renders once per
  timeline entry, so a countdown or "5 min ago" cannot be re-evaluated; the
  system updates this text by itself.
- **`Progress`** is a linear progress bar, which OpenUI does not have.
- **`Icon`** names an SF Symbol, which the system draws; OpenUI's names Lucide
  icons that its library bundles.
- **`Button`** takes any element as its face and runs as an App Intent
  (`ExecuteWidgetAction`), the only kind of button a widget has. Its actions
  are the kit's `@Set`, `@Reset` and `@Execute`. OpenUI's `Button` has a text
  label and design variants.
- **The `style` object** carries every visual choice, because the kit makes no
  design decisions and a server must be able to restyle a widget. OpenUI's
  components take a few theme-based props instead (size words, variants).
- **`$family`** is the WidgetKit family being rendered, and **`$now`** the
  timeline entry's date.

OpenUI's SwiftUI components are not used, and cannot be: they draw inside
`OpenUIView`, which owns a live `OpenUISession`, and their buttons run
closures (`openUITrigger`, `onAction`). A widget is rendered once per timeline
entry into an archived view that keeps no session and runs no closures; its
buttons can only start App Intents. The kit therefore resolves a layout into
the typed `WidgetNode` tree in Core and draws that with its own renderer.

## Actions

A button's action is one step or `Action([...])`, a sequence run in order:

- `@Set($key, expression)` sets a declared state variable.
- `@Reset($key)` restores its layout default.
- `@Execute("function", args?)` runs a top-level function from `actions.js`.

Any other step is rejected. `$family` and `$now` cannot be written.

Each button gets an *action ID*: the name of the statement that holds it, such
as `add` for `add = Button(...)`, or else OpenUILang's component ID for its
position, such as `root.0`. When the same ID occurs again in one rendered tree,
later occurrences get `#1`, `#2` and so on, in document order. Buttons may sit
inside `@Each`; each copy keeps its own loop item. A tap sends a
`WidgetActionRequest` with the document, revision, action ID and family. The
host renders the current state again in that family, runs the button's steps,
and saves the result. A request made for another revision is a conflict. Name
buttons as statements so their IDs stay stable across revisions.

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

The kit draws primitives and makes no design decisions. Sizes, weights, colors,
spacing, button shapes, labels such as "16 min", and the color scheme all come
from the layout, so a server can change how a widget looks without an app
update. Anything that looks like a design choice belongs in the layout, not in
Swift. Formatting that needs the device locale or time zone, which a server
cannot know, is a function (`@Format`, `@FormatDate`) or the `Time`
component, not a new component.

## Development

On a Mac, run package checks with `swift build && swift test`. Tests use Swift
Testing: `Tests/DynamicWidgetCoreTests` covers the runtime, the store and the
example programs, and `Tests/DynamicWidgetKitTests` covers the script bridge,
the host, the catalog client and the view. Core has no Apple dependencies
except the system `SQLite3` module, so on Linux it builds only with a manifest
that supplies that module.

Run the catalog tests with `npm --prefix Server test`. The Xcode project is
generated from `Examples/WidgetDemo/project.yml` with XcodeGen:

```sh
xcodegen generate --spec Examples/WidgetDemo/project.yml
```

The package does not include `Examples` or `Server`. See [Server](Server) for local catalog development and release
publishing instructions.

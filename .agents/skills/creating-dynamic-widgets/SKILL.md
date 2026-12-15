---
name: creating-dynamic-widgets
description: Create, validate, preview, and version DynamicWidgetKit program bundles using OpenUI layouts, JSON state, and optional JavaScript actions.
---

# Create a dynamic widget

Start with the closest program in `Examples/Programs/`: `counter` for offline
actions, `travel` for a checklist, or `subway` for location, network and refresh.
Author a bundle, not a new SwiftUI widget. OpenUILang evaluates the layout;
`Sources/DynamicWidgetKit/DynamicWidget.swift` draws the resulting tree.

## 1. Define the program and its state

Create `Examples/Programs/<key>/` with a manifest (`program.json`) and exactly
three payload files: `layout.openui` and `actions.js` as UTF-8 text, and
`state.json` as a JSON object. Keep experiments outside the programs directory:
the seed reads every entry there. `Sources/DynamicWidgetKit/Model.swift`
defines the downloadable `WidgetProgram` envelope; see step 5 for packing it.

For example, Counter revision 3 has this manifest (use a new key and revision 1
for a new program):

```json
{
  "programKey": "counter", "revision": 3,
  "title": "Counter", "summary": "Count from 0, even offline.",
  "permissions": [], "families": ["small", "medium", "large"], "network": [],
  "libraryVersion": 2, "languageVersion": "1.3"
}
```

- Match the directory name to `programKey` (`^[a-z0-9_-]+$`). Use a positive
  integer revision, the exact versions above, and 1–3 distinct supported families.
- Keep `permissions` and `network` even when empty. Only `"location"` is
  supported. List unique lowercase hostnames, not URLs, wildcards or paths.
  Example: `"network": ["realtimerail.nyc"]`.
- Optionally add `"refresh": "refresh"` to name a global JS function.
  `WidgetHost.refresh` skips documents updated less than 300 seconds ago;
  this is not a guaranteed schedule or a requirement for a manual button.
- Respect `WidgetRuntime.init` limits: layout 32 KiB, JS 128 KiB, encoded
  initial state 64 KiB, encoded program 256 KiB. The **actual download** must
  also fit 256 KiB, including whitespace and escaping.

For Counter, `state.json` is `{"count":0}` and `actions.js` can be comment-only.
The corresponding layout:

```text
$count = 0
metric = Metric("Count", $count)
add = Button("Add one", @Set($count, $count + 1), $family == "small" ? "icon" : "primary", "plus")
reset = Button("Reset", @Reset($count), $family == "small" ? "icon" : "secondary", "arrow.counterclockwise")
buttons = Stack([add, reset], "horizontal", $family == "small" ? 4 : 8)
root = Widget([metric, buttons])
```

Declare each persistent variable with `$name = <JSON default>`. Use bare keys
in JSON and JS. Layout defaults are overridden first by `state.json`, then by
saved values. `@Reset` restores the **layout declaration**, so keep both defaults
consistent unless the difference is deliberate. A plain `name = expr` defines
a derived value or element. Connect every statement to `root`; unresolved,
orphaned, incomplete, query and mutation statements fail validation.
Never declare, persist or assign the injected `$family` or `$now` (Unix seconds).

## 2. Design for each family

Use the demo's `App/Library.swift` preview dimensions as outer test frames,
not guaranteed device sizes. WidgetKit supplies system content margins to real
widgets. For previews, passing a `family` to `DynamicWidgetView` applies 16 pt
of padding and paints the container background; the rendered `Widget` root
adds no extra padding. That leaves 126 × 126, 306 × 126 and 306 × 322 pt
inside these outer frames. Recheck the root when switching branches.

| Family | Outer frame (pt) | Preview content after 16 pt padding | Design |
| --- | --- | --- | --- |
| small | 158 × 158 | 126 × 126 | One signal and compact controls |
| medium | 338 × 158 | 306 × 126 | Use the extra width, not more rows |
| large | 338 × 354 | 306 × 322 | Expand detail or let a metric fill the space |

Branch on values, lists or subtrees:
`root = Widget([$family == "small" ? compact : $family == "medium" ? columns : details, add])`.
The current runtime supports Buttons inside `$family` and state ternaries:
their action key is `statementId ?? componentId`, so buttons rebuilt while
evaluating a branch still resolve. For compatibility with runtimes older than
`585bfbd`, keep actionable Buttons outside ternaries, as Subway revision 3
does, and assert non-nil `statementId` in compatibility tests.
Put refresh beside the title when height is tight. Cap and sort lists in JS
before rendering (see Subway's `soon`, `mediumGroups`, `groups`). Provide
useful empty, failure and stale-data states. Don't count on truncation to fit.

`Stack([Text("Next"), @Each($items, "item", Text(item.name))], "vertical", 4)`
works: `Runtime/ElementNode+Children.swift` recursively flattens child arrays
in order. The template uses `item.name`, not `$item.name`. The runtime rejects
Buttons inside `@Each`, even when the initial list is empty. Give each button
its own named statement and include it only once per rendered tree. The runtime
uses its `statementId` as the action key when present and falls back to its
`componentId` for runtime-generated elements.

### Positional component reference

Follow `librarySource` in `Runtime/WidgetRuntime.swift` for argument order
and `DynamicWidgetView` for rendering. `?` marks optional trailing arguments.
All explicit colors, text colors and tints are `#RRGGBB`; only a background
also accepts `"system"`. Check any colors derived from a feed.

| Component | Behavior |
| --- | --- |
| `Widget(children, background?, tint?)` | Required root, vertical, leading, 8 pt gaps (16 on large). Background defaults to `system` (host); hex backgrounds choose a contrasting content scheme. |
| `Stack(children, direction?, spacing?, align?)` | `vertical` (default) or `horizontal`, default 8 pt. `leading`, `center`, `trailing` correspond to top, center, bottom in a row. |
| `Text(text, style?, color?, weight?)` | `body` by default, also `title`, `headline`, `display`, `caption`, `footnote`. `title` and `headline` use one line; `caption` and `footnote` use two; `body` and `display` use three. `regular`, `semibold`, `bold`. |
| `Metric(label, value)` | Numeric value, up to two fractional digits. Budget room for the large family’s centered number. |
| `Progress(value)` | Fraction clamped to 0…1, not a percentage. |
| `Badge(text, color, textColor?)` | Circle for ≤2 characters, otherwise capsule. Default text is white; override for bright fills. |
| `Countdown(at, style?)` | Unix **seconds**. Invalid or out-of-range timestamps show `—`. `timer` shows `Now` at or before the entry date, otherwise counts down. `minutes` shows `Now` when at most 30 seconds remain, then rounded-up whole minutes. Omitted style uses SwiftUI relative formatting. |
| `Icon(name, color?)` | SF Symbol name. |
| `Button(label, action, style?, icon?, selected?, enabled?)` | `secondary` default; `primary` emphasized; `toggle` stacks symbol over label on small/medium; `icon` needs an SF Symbol and a meaningful accessibility label. `selected` defaults false and adds emphasis; `enabled` defaults true. |
| `Spacer()`, `Divider()` | Flexible space with minimum zero, or a native separator. |

Icon buttons are 29 pt on small and 36 pt otherwise. Three small buttons
with two 4 pt gaps need 95 pt. `toggle` is presentation, not automatic state:
use e.g. `pack = Button("Passport", @Set($passport, !$passport), "toggle", "person.text.rectangle", $passport)`.

## 3. Choose the simplest action

Use `@Set($key, expression)` for increments and toggles, `@Reset($key)` to
restore declared defaults. Use `@Execute("functionName", args?)` for JS
logic, external data or refresh. `Action([@Set(...), @Execute(...)])` runs
steps in order. These are the only allowed step types. Built-ins replay on
current state; an Execute result can be rejected if state changed meanwhile.

In `actions.js` define a named global function, not a module export. For a
button using `@Execute("add", {amount: 1})`:

```js
function add(ctx) {
  return { ...ctx.state, count: ctx.state.count + ctx.args.amount };
}
```

- Each invocation has a fresh JSContext. `ctx.state` is the current object,
  `ctx.args` defaults to `{}`, and `ctx.now` is wall time in **milliseconds**.
  Use `Math.floor(ctx.now / 1000)` for timestamps compared with `$now`.
- Return the **whole JSON state object**, directly or via a promise, not a
  patch, `{state: ...}` or `ExecuteResponse`. Alternatively mutate `ctx.state`
  and return nothing (Travel's `clear`). Missing keys fall back to defaults,
  not the prior saved values. Use only declared keys. Keep encoded
  results and saved action state within 64 KiB. Don't rely on globals persisting.
- Keep the top level free of work: function discovery evaluates the script
  with a 2 s wait limit. Execution defaults to a 10 s timeout. Global `eval`,
  `Function`, `setTimeout` and `setInterval` are unavailable during execution.
- **`fetch` and `location` are globals, not methods on `ctx`.** Use
  `const response = await fetch(url)`, check `response.ok` (2xx) or `status`,
  then `await response.json()` or `await response.text()`. The JS bridge
  wraps the host's `ExecuteResponse` (status, headers, body).
- `ProgramExecuteHost` permits bodyless HTTPS GET to exact declared hosts,
  port omitted or 443, no URL credentials, mismatched Host, redirects or
  cookies. Use an 8 s request budget and ≤512 KiB responses. Catch rejection,
  bad status and malformed data; retain useful prior state.
- `await location()` requires `"location"` and a working host provider.
  It yields `{latitude, longitude, accuracy}`. Never store or transmit the
  user's coordinates, including in URLs. Follow Subway: find the nearest
  station locally, request by station ID, and persist only derived results.

Check `Sources/OpenUIExecute/JavaScriptActions.swift` for the bridge and
`Sources/DynamicWidgetKit/Actions.swift` for the host policy.

## 4. Validate and inspect before publishing

1. Use Swift 6.4 on macOS. Run `swift build && swift test`. For a new fixture
   explicitly load its four files as in `Examples/WidgetDemo/Tests/DemoTests.swift`
   (`testProgramLayoutsRenderForEveryFamily`), or decode the seeded envelope
   with `JSONDecoder().decode(WidgetProgram.self, from: bytes)`. The package
   test helper `testProgram` supplies synthetic metadata, not the real manifest.
2. In a temporary `@MainActor` XCTest with `@testable import DynamicWidgetKit`,
   import SwiftUI, WidgetKit and XCTest. Validate defaults, saved state from the
   prior revision, empty/full/long values and every branch. For each state:

   ```swift
   let runtime = try WidgetRuntime(program: program)
   let now = Date.now
   let document = WidgetDocument(id: "preview", title: program.title, program: program,
                                 state: state, stateVersion: 1, updatedAt: now)
   let widget = DynamicWidget(document: document, now: now)
   XCTAssertNil(widget.failureReason)
   let sizes: [(String, WidgetFamily, CGFloat, CGFloat)] = [
       ("small", .systemSmall, 158, 158), ("medium", .systemMedium, 338, 158),
       ("large", .systemLarge, 338, 354)
   ]
   for (key, family, w, h) in sizes where program.families.contains(key) {
       _ = try runtime.render(state: state, family: key, now: now)
       for appearance in [ColorScheme.light, .dark] {
           let view = DynamicWidgetView(widget: widget, date: now, family: family)
               .environment(\.colorScheme, appearance)
               .frame(width: w, height: h, alignment: .topLeading)
           let renderer = ImageRenderer(content: view)
           renderer.scale = 3
           let image = try XCTUnwrap(renderer.cgImage)
           // Save a distinct PNG per family, state and appearance.
       }
   }
   ```

3. `DynamicWidgetView` applies its preview background and padding when given a
   family; do not add another copy in the snapshot harness. Test light and dark.
   On macOS use `NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])`
   with AppKit; on iOS see `IconButtonSnapshotTests.swift`. If a native
   progress bar appears as an unsupported-view marker, verify in WidgetKit
   or use a snapshot-only SwiftUI `ProgressViewStyle` and disclose it.
   Open **each PNG**. Reject blank/error cards, collisions, ellipses on key
   labels, low contrast and wasted space. Adjust the layout and repeat.
4. Exercise each named button via `actionKey(_:in:)` from `TestSupport.swift`
   and `runtime.apply` using the same family. For Execute, run the real
   `JavaScriptActions.run` with a fixture `ExecuteHost` as in the package
   tests; assert the output and render it again across families. Test refresh
   separately with `runRefresh`, including unavailable services.

## 5. Version and publish

Never overwrite published bytes. Increment `revision` for any change to a
published bundle, even formatting that changes its digest. Keep every prior
state key declared with compatible values. `Storage/WidgetStore.swift`
rejects downgrades and conflicting revisions. Upgrades merge saved state over
new defaults and must render in every new family; losing a saved key or
failing validation leaves the installed document on its old revision.
Independent pinned copies are separate from the catalog installation.

From `Server/` (Node ≥22.13), run `npm run seed:sql` for a local artifact.
`scripts/seed.mjs` spreads the manifest into the envelope and adds `files`
with keys `"layout.openui"` and `"actions.js"` (strings) and `"state.json"`
(parsed object). SHA-256 covers the UTF-8 bytes of
`JSON.stringify(bundle, null, 2) + "\n"`. Inspect
`.wrangler/bundles/<key>/<revision>/<digest>.json`; `Catalog.swift` checks
both the digest and metadata against the listing before installation.

Use `npm test` and `npm run seed:local` for local catalog checks with dependencies
installed. Only publish when authorized: follow `Server/README.md` from one
fixed checkout, generate SQL, apply migrations, upload the original bytes
to R2 **before** publishing metadata to D1, then deploy. The demo downloads
the catalog; editing local source alone won't change installed widgets.

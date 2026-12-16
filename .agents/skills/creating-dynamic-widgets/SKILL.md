---
name: creating-dynamic-widgets
description: Author, validate, snapshot, version and publish a DynamicWidgetKit program bundle (layout.openui, actions.js, state.json). Use when adding or changing a downloadable widget under Examples/Programs.
---

# Creating dynamic widgets

OpenUILang evaluates `layout.openui`, `DynamicWidgetView` draws an OpenUI snapshot and each script invocation runs in a fresh JSContext. OpenUI's theme sets the visual design. Change program content and layout in the bundle. Keep program-specific code out of `Sources/`.

Copy the closest example in `Examples/Programs/`. Use `counter` for local actions, `travel` for bound checkboxes and a script, or `subway` for location, network access, refresh and countdowns.

## 1. Bundle

`Examples/Programs/<key>/` holds `program.json` and `layout.openui`, `actions.js`, `state.json`.

- **Manifest:** `programKey` (matches the directory, `^[a-z0-9_-]+$`), `revision`, `title`, `summary`, `families`, `permissions` (capability names such as `"location"`; the host must provide each one or install fails), `network` (exact lowercase hosts), `kitVersion: 5` (`WidgetProgram.kitVersion`: the component library, OpenUILang version, JS context and bundle format the program is written for; the runtime rejects any other value), and an optional `refresh` (a JS function name). There is no `libraryVersion` or `languageVersion`.
- **State:** declare every persisted key in the layout as `$key = <default>` and in `state.json`; keep both defaults equal (`@Reset` uses the layout's). `state.json` cannot add keys. Never declare `$family` or `$now`.
- **Limits:** layout 32 KiB UTF-8, JS 128 KiB UTF-8, encoded state 64 KiB, and encoded program/download bundle 256 KiB.

## 2. Layout

Use kit version 5 positional arguments. Read `Tests/DynamicWidgetCoreTests/Fixtures/kit-library.json` for the exact signatures and choices, and `README.md` for the widget restrictions. Skip an optional argument with `null`.

```text
Widget(children, gap?, align?, background?, scheme?)
Col(children, gap?, align?)
Row(children, gap?, align?, justify?, wrap?)
Box(children?, direction?, gap?, padding?, background?, radius?, border?, width?, height?, flex?, align?, justify?, wrap?)
Card(children, variant?, gap?, padding?)
Divider()
Spacer()
Layers(children, align?)
Title(text, size?, color?)
Text(text, size?, color?, weight?, italic?, lineThrough?, tabularNums?, maxLines?)
Caption(text, color?)
Label(text)
Badge(text, color?, icon?)
Icon(name, size?, color?)
Chart(type, data, x?, series?, format?, stacked?, height?)
Time(at, format?, size?, color?)
Progress(value, color?)
Button(label, action, variant?, color?, size?, icon?, disabled?, block?)
IconButton(icon, action, label?, variant?)
Pressable(children, action, selected?, padding?, background?, radius?)
Checkbox(checked, label, lineThrough?, rules?)
RadioGroup(value, options, label?, variant?, rules?)
SegmentedControl(value, options, block?)
```

- Make `root` a `Widget`. Put a dark scheme on a black background with `Widget([header, body], 2, "start", "#000000", "dark")`. Every statement must be reachable from `root`.
- `gap` and `padding` count 4-point steps. Use `start`, `center`, `end` or `stretch` for `align`. The **seventh** `Box` argument is the boolean border, before the width and height. A 22 × 22 route badge is `Box([Text(line.route, "xs", line.textColor, "semibold")], "row", 0, 0, line.color, "full", false, 22, 22, null, "center", "center")`.
- Use component props and Lucide names such as `Icon("id-card")`. Kit 5 removes style objects, SF Symbols and `minScale` auto-shrink. Pick sizes per family and shorten long labels. Use theme tokens like `ink` or `muted` and hex colors for fixed fills.
- Supply an action on every `Button`, `IconButton` and `Pressable`. Use `IconButton("plus", @Set($count, $count + 1), "Add one", "solid")` for a compact action. Bind `Checkbox($passport, "Passport", true)` to a Boolean and `RadioGroup` or `SegmentedControl` to a string. Use declared state variables for bindings.
- Keep links out of labels and text. Validation rejects inline links. Cap segmented options, chart categories and legends to fit the frame. Scrolling and “Show more” are unavailable.
- `@Format(value, kind?, decimals?, currency?)` and `@FormatDate(date, style?)` use en-US. `Time` follows the device locale and updates between entries. Both `Time.at` and the read-only entry date `$now` use Unix milliseconds. For seconds from a feed, use `Time($updated * 1000, "relative")` and `@Ceil((train.at * 1000 - $now) / 60000)` for minutes until arrival.
- Use `$now` in the layout and do random sampling in the script. The kit excludes `@Now`, `@Today`, `@Random`, `@Pick` and `@Shuffle`. Layouts cannot run queries or mutations.

| Family | Preview frame | Content after 16 pt margin |
| --- | --- | --- |
| small | 158 × 158 | 126 × 126 |
| medium | 338 × 158 | 306 × 126 |
| large | 338 × 354 | 306 × 322 |

Branch on `$family`. Use the extra width in medium and the extra height in large. Shape lists in JavaScript as Subway does with `soon`, `mediumGroups` and `largeColumns`. Include empty, failure and offline states.

- In medium side-by-side columns, keep headings and rows single-line; choose sizes and pre-shorten text so columns align row for row and icons stay aligned.

## 3. Actions

- `@Set($k, expr)` and `@Reset($k)` for local state. `@Execute("fn", args?)` for logic, network, capabilities. `Action([...])` runs steps in order. Put all `@Execute` steps last. Only these steps are supported.
- A press uses a tree address stable for one revision and state shape. Write `@Each($items, "item", ...)` templates with `item.name`. If state changes before a tap on a list position arrives, the host refuses it and reloads the timeline. Other valid taps apply to the newest state.
- `function fn(ctx)` is a top-level global function, possibly async. It gets `ctx.state`, `ctx.args` and `ctx.now` (**milliseconds**), and returns the **whole** state object (or mutates `ctx.state`). Missing keys reset to defaults; undeclared keys fail.
- Each name in `permissions` becomes an awaited global taking one JSON value (`await location()`). `fetch(url)` is always a global. Fetch is a bodyless HTTPS GET to an exact declared host (port omitted or 443), with no URL credentials, mismatched Host header, redirects or cookies; the response must be under 512 KiB and complete within 8 s. A script run times out after 10 s. Handle failures by keeping prior data and setting a failure flag.
- Never persist or send coordinates: resolve the nearest place locally and request it by ID.

## 4. Verify (all sizes, light and dark)

1. Add the program to `Tests/DynamicWidgetKitTests/ExampleProgramTests.swift`. Construct `let runtime = try WidgetRuntime(program: program, language: WidgetLanguage.kit())`. Run `runtime.check(state:family:now:)` in every supported family. Cover default, filled, long-label, empty and failure states. Use a date near the fixture timestamps.
2. Inspect the evaluated tree with `addressedElements()`. Check labels, bindings and press addresses. Pass a `PressRequest` to `runtime.perform(_:state:family:now:frameDigest:execute:)` with the frame's state digest and a script closure. Check saved state and `ranScript`.
3. Exercise `actions.js` with `ProgramScript.run` and fixture capabilities for location and fetch as in `Tests/DynamicWidgetKitTests/ScriptTests.swift`.
4. Add snapshots in `Examples/WidgetDemo/Tests/DemoTests.swift`. Open every PNG. Check the first frame, labels, spacing, contrast, empty states and tap targets.

Run from the repository root on a Mac with Xcode 27 and Swift 6.4. Set `SIMULATOR_UDID` to an installed iOS 18+ simulator's identifier. Regenerate the demo with XcodeGen after changing `project.yml`.

```sh
swift build --package-path OpenUI
(cd OpenUI && xcodebuild -scheme OpenUIIntelligentUI -destination 'generic/platform=iOS' build)
swift test --package-path OpenUI/packages/swift-lang
swift test --package-path OpenUI/packages/libraries/intelligent-ui-swift
swift build && swift test
npm --prefix Server install
npm --prefix Server test
xcodebuild test -project Examples/WidgetDemo/WidgetDemo.xcodeproj -scheme WidgetDemo \
    -destination "platform=iOS Simulator,id=$SIMULATOR_UDID"
```

## 5. Version and publish

- The kit version 5 examples are Counter revision 5, Travel revision 4 and Subway revision 7. Check the catalog filter with `GET /v1/programs?kit=5`.
- Published bytes are immutable. Any change to a published bundle means `revision + 1`, keeping every old state key compatible, or installed widgets stay on the old revision. Revision numbers are unique per program across kit versions.
- The catalog lists, for `GET /v1/programs?kit=N`, each program's newest revision with exactly `kitVersion: N`; apps send their build's kit version. When `WidgetProgram.kitVersion` changes, port each program and publish it as a new revision with the new `kitVersion` (its D1 row carries `kit_version`). Old apps keep receiving the newest revision for their version; publish fixes for them as further revisions with the old `kitVersion`, then republish the newest kit version's program as a higher revision too: an installed document never moves to a lower revision, so an updated app could not replace an old-kit revision numbered above its own. Bundles for older kit versions do not load in a newer build.
- `npm --prefix Server test` runs TypeScript checks and Node tests; update the revisions pinned in `Server/test/catalog.test.mjs`. `npm --prefix Server run seed:sql` writes `.wrangler/seed.sql` and bundle files under `.wrangler/bundles/<key>/<revision>/<sha256>.json`; it computes each digest but does not print it.
- Publish **only the new revision**: upload that one R2 object, then insert its D1 row. Don't run the full remote seed, which re-uploads each current bundle and upserts catalog rows. Then check that the API digest, the download hash, the 304 response and the website source tabs match.

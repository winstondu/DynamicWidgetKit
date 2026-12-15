---
name: creating-dynamic-widgets
description: Author, validate, snapshot, version and publish a DynamicWidgetKit program bundle (layout.openui, actions.js, state.json). Use when adding or changing a downloadable widget under Examples/Programs.
---

# Creating dynamic widgets

A program is data, not Swift. OpenUILang evaluates `layout.openui`; `DynamicWidgetView` draws it; `actions.js` runs per action invocation in a fresh JSContext. The kit only draws primitives: every size, color, spacing, label and color scheme is the layout's choice. Never add program-specific code or design decisions to `Sources/`.

Start by copying the closest example in `Examples/Programs/`: `counter` (built-in actions), `travel` (toggles + JS clear), `subway` (location, network, refresh, `$now` countdowns).

## 1. Bundle

`Examples/Programs/<key>/` holds `program.json` and `layout.openui`, `actions.js`, `state.json`.

- **Manifest:** `programKey` (matches the directory, `^[a-z0-9_-]+$`), `revision`, `title`, `summary`, `families`, `permissions` (capability names such as `"location"`; the host must provide each one or install fails), `network` (exact lowercase hosts), `kitVersion: 4` (`WidgetProgram.kitVersion`: the component library, OpenUILang version, JS context and bundle format the program is written for; the runtime rejects any other value), and an optional `refresh` (a JS function name). There is no `libraryVersion` or `languageVersion`.
- **State:** declare every persisted key in the layout as `$key = <default>` and in `state.json`; keep both defaults equal (`@Reset` uses the layout's). `state.json` cannot add keys. Never declare `$family` or `$now`.
- **Limits:** layout 32 KiB UTF-8, JS 128 KiB UTF-8, encoded state 64 KiB, and encoded program/download bundle 256 KiB.

## 2. Layout

Primitives (kit version 4, positional arguments; names and units follow OpenUI's component library; signatures in `Sources/DynamicWidgetCore/Runtime/ComponentLibrary.swift`):

```
Widget(children, gap?, align?, style?)   root, a column filling the widget
Col(children, gap?, align?, style?)   Row(children, gap?, align?, style?)   Layers(children, align?, style?)
Text(text, style?)   Time(at, format?, style?)   Icon(name, style?)   Progress(value, style?)
Button(content, action, style?, label?, disabled?)   Spacer(minLength?)   Divider(style?)
```

`align` is `start`, `center`, `end` or `baseline` (rows only); `Row` defaults to `center`, everything else to `start`. `Icon` takes an SF Symbol name. `Time.at` is Unix **milliseconds**; formats `relative` (default), `timer`, `offset`, `time`, `date`. Formatting functions, with OpenUI's signatures, in the device locale and time zone: `@Format(value, kind?, decimals?, currency?)` (`number` default, `currency`, `percent` (45 is 45%), `compact`) and `@FormatDate(date, style?)` (milliseconds, ISO or `"YYYY-MM-DD"`; `date` default, `short`, `long`, `weekday`, `month`, `time`, `datetime`, `iso`).

**Units:** `gap`, `padding`, `paddingX` and `paddingY` count 4-point steps (`gap: 2` is 8 pt, `paddingX: 1.5` is 6 pt). Everything else is points: `size`, `tracking`, `width`, `height`, `minWidth`, `minHeight`, `radius`, `Spacer(minLength)`.

**Style objects are the design tokens.** There are no named styles or presets. Define tokens as object literals and pass them as `style`: `title = {size: 16, weight: "semibold", design: "rounded", maxLines: 1, minScale: 0.7}`. Keys: text `size weight design color maxLines minScale tabularNums tracking textAlign`; box `padding paddingX paddingY width height minWidth minHeight align background radius opacity`; environment `tint scheme`. `weight` is `light normal medium semibold bold heavy`; `textAlign` is `start center end`; `width`/`height` are points or `"100%"`; `radius` is points or `"full"` (capsule); frame `align` is `topStart top topEnd start center end bottomStart bottom bottomEnd`. Unknown keys and bad values are layout errors. Colors: `ink muted faint surface transparent tint white black #RRGGBB #RRGGBBAA` (`ink`…`surface` are SwiftUI's primary…quaternary). Vary tokens with `$family` ternaries (`size: large ? 96 : 46`). Full reference, and how the language relates to OpenUI's: `README.md`.

| Family | Preview frame | Content after 16 pt margin |
| --- | --- | --- |
| small | 158 × 158 | 126 × 126 |
| medium | 338 × 158 | 306 × 126 |
| large | 338 × 354 | 306 × 322 |

Branch per size on `$family` (`$now` is Unix **milliseconds** of the entry). Make medium use the width, not more rows, and give large real content rather than empty space.

**Rules learned the hard way:**
- A dark background needs `scheme: "dark"` on the same node (usually the root), or inherited `ink` text stays dark. Nothing picks a scheme from the background.
- Rows and columns hug their content. Add `width: "100%"` (and `align`) to rows that should span the widget, or `Spacer` and trailing content won't move.
- `$now` and `Time` are milliseconds, but state written by `actions.js` may keep seconds; convert in one place. With train times in seconds, minutes-until is `train.at * 1000 - $now <= 30000 ? Text("Now", eta) : Text("" + @Ceil((train.at * 1000 - $now) / 60000) + " min", eta)`, and `Time(train.at * 1000, "relative")`. Use `Time` only for labels that must tick between timeline entries.
- Writing a padding or gap in points by mistake makes it four times too big: `paddingX: 12` is 48 pt.
- Every statement must be reachable from `root`; an unused token is `invalidLayout("unused <name>")`.
- Name each button as a statement (`add = Button(...)`) so its action ID is stable. Buttons may sit in ternaries and inside `@Each`; repeated IDs get `#1`, `#2`. Templates use `item.name`, not `$item.name`.
- Cap and shape lists in JS (`soon`, `mediumGroups`, `largeColumns` in Subway); don't rely on truncation.
- Small icon buttons are 29 pt circles (`width: 29, height: 29, radius: "full"`): three plus two `gap: 1` (4 pt) gaps need 95 pt.
- Provide empty, failure and offline states; never show a blank card.

## 3. Actions

- `@Set($k, expr)` and `@Reset($k)` for local state. `@Execute("fn", args?)` for logic, network, capabilities. `Action([...])` runs steps in order. Nothing else is allowed.
- `function fn(ctx)` is a top-level global function, possibly async. It gets `ctx.state`, `ctx.args` and `ctx.now` (**milliseconds**), and returns the **whole** state object (or mutates `ctx.state`). Missing keys reset to defaults; undeclared keys fail.
- Each name in `permissions` becomes an awaited global taking one JSON value (`await location()`). `fetch(url)` is always a global. Fetch is a bodyless HTTPS GET to an exact declared host (port omitted or 443), with no URL credentials, mismatched Host header, redirects or cookies; the response must be under 512 KiB and complete within 8 s. A script run times out after 10 s. Handle failures by keeping prior data and setting a failure flag.
- Never persist or send coordinates: resolve the nearest place locally and request it by ID.

## 4. Verify (all sizes, light and dark)

1. `swift build && swift test`.
2. Add the program's render and action checks to `Tests/DynamicWidgetCoreTests/ExampleProgramTests.swift` (add its key to `keys`). Render every family with `runtime.render(state:family:now:)` and check texts, button IDs and key styles; cover default, filled, long-text, empty and failure states. Set `now` near fixture timestamps, or minute labels read in millions.
3. Drive each button with `runtime.perform(actionID, state:family:now:execute:)`, passing a closure that stands in for the script, and check `ranScript`.
4. Run `actions.js` itself with `ProgramScript.run(fn, in: source, arguments:, state:, now:, capabilities:)`, giving fixture capabilities: a `location` returning fixed coordinates, and a fixture `__fetch` capability wrapped as `fetch` by a `prelude`, as `capabilityIsAwaitedWithJSON` in `Tests/DynamicWidgetKitTests/ScriptTests.swift` does. These tests need an Apple platform.
5. Add the program to the snapshot tests in `Examples/WidgetDemo/Tests/DemoTests.swift`, run `WidgetDemoTests` on an iOS simulator and **open every PNG**. Reject blank cards, overlap, clipped or ellipsized key labels, low contrast and big empty areas.

## 5. Version and publish

- Published bytes are immutable. Any change to a published bundle means `revision + 1`, keeping every old state key compatible, or installed widgets stay on the old revision. Revision numbers are unique per program across kit versions.
- The catalog lists, for `GET /v1/programs?kit=N`, each program's newest revision with exactly `kitVersion: N`; apps send their build's kit version. When `WidgetProgram.kitVersion` changes, port each program and publish it as a new revision with the new `kitVersion` (its D1 row carries `kit_version`). Old apps keep receiving the newest revision for their version; publish fixes for them as further revisions with the old `kitVersion`, then republish the newest kit version's program as a higher revision too: an installed document never moves to a lower revision, so an updated app could not replace an old-kit revision numbered above its own. Bundles for older kit versions do not load in a newer build.
- `npm --prefix Server test` runs TypeScript checks and Node tests; update the revisions pinned in `Server/test/catalog.test.mjs`. `npm --prefix Server run seed:sql` writes `.wrangler/seed.sql` and bundle files under `.wrangler/bundles/<key>/<revision>/<sha256>.json`; it computes each digest but does not print it.
- Publish **only the new revision**: upload that one R2 object, then insert its D1 row. Don't run the full remote seed, which re-uploads each current bundle and upserts catalog rows. Then check that the API digest, the download hash, the 304 response and the website source tabs match.

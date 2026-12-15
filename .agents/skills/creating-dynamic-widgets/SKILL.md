---
name: creating-dynamic-widgets
description: Author, validate, snapshot, version and publish a DynamicWidgetKit program bundle (layout.openui, actions.js, state.json). Use when adding or changing a downloadable widget under Examples/Programs.
---

# Creating dynamic widgets

A program is data, not Swift. OpenUILang evaluates `layout.openui`; `DynamicWidgetView` draws it; `actions.js` runs per action invocation in a fresh JSContext. Never add program-specific code to `Sources/`.

Start by copying the closest example in `Examples/Programs/`: `counter` (built-in actions), `travel` (toggles + JS clear), `subway` (location, network, refresh).

## 1. Bundle

`Examples/Programs/<key>/` holds `program.json` and `layout.openui`, `actions.js`, `state.json`.

- **Manifest:** `programKey` (matches the directory, `^[a-z0-9_-]+$`), `revision`, `title`, `summary`, `families`, `permissions` (`[]` or `["location"]`), `network` (exact lowercase hosts), `libraryVersion: 2`, `languageVersion: "1.3"`, and an optional `refresh` (a JS function name).
- **State:** declare every persisted key in the layout as `$key = <default>` and in `state.json`; keep both defaults equal (`@Reset` uses the layout's).
- **Limits:** layout 32 KiB UTF-8, JS 128 KiB UTF-8, encoded state 64 KiB, and encoded program/download bundle 256 KiB.

## 2. Layout

Signatures live in `librarySource` (`Sources/DynamicWidgetKit/Runtime/WidgetRuntime.swift`): `Widget`, `Stack`, `Text`, `Metric`, `Progress`, `Badge`, `Countdown`, `Icon`, `Button`, `Spacer`, `Divider`. Explicit colors use `#RRGGBB`; `Widget` also accepts the special `system` background.

| Family | Preview frame | Content after 16 pt margin |
| --- | --- | --- |
| small | 158 × 158 | 126 × 126 |
| medium | 338 × 158 | 306 × 126 |
| large | 338 × 354 | 306 × 322 |

Branch per size on `$family` (`$now` is Unix seconds). Make medium use the width, not more rows, and give large real content rather than empty space.

## 2. Design for each family

**Rules learned the hard way:**
- Put each `Button` in its own statement and use it once per rendered tree. Current runtimes resolve buttons chosen by `$family` or state ternaries using `componentId` when `statementId` is absent. For older runtimes, keep actionable Buttons outside ternaries and assert non-nil `statementId` in tests, as Subway revision 3 does.
- No `Button` inside `@Each`. Nested `@Each` inside `Stack` is fine; templates use `item.name`, not `$item.name`.
- Cap and shape lists in JS (`soon`, `mediumGroups`, `largeColumns` in Subway); don't rely on truncation.
- In medium side-by-side columns, keep headings and rows single-line (single-line `Text` style or pre-shortened text) so columns line up row for row and icons stay aligned.
- A hex `Widget` background selects the color scheme from its luminance so default text contrasts; explicit element colors still override it. Don't hard-code white text.
- Small icon buttons are 29 pt circles: three plus two 4 pt gaps need 95 pt.
- Provide empty, failure and offline states; never show a blank card.

## 3. Actions

- `@Set($k, expr)` and `@Reset($k)` for local state. `@Execute("fn", args?)` for logic, network, location. Nothing else is allowed.
- `function fn(ctx)` is a top-level global function. It gets `ctx.state`, `ctx.args` and `ctx.now` (**milliseconds**), and returns the **whole** state object (or mutates `ctx.state`). Missing keys reset to defaults.
- `fetch(url)` and `location()` are **globals**, awaited. Fetch is a bodyless HTTPS GET to an exact declared host (port omitted or 443), with no URL credentials, mismatched Host header, redirects or cookies; the response must be under 512 KiB and complete within 8 s. Handle failures by keeping prior data and setting a failure flag.
- Never persist or send coordinates: resolve the nearest place locally and request it by ID.

## 4. Verify (all sizes, light and dark)

1. `swift build && swift test`.
2. Add the program to `testProgramLayoutsRenderForEveryFamily` and `testWidgetVisualSnapshots` in `Examples/WidgetDemo/Tests/DemoTests.swift`. Cover default, filled, long-text, empty and failure states, and assert every `Button` has a non-nil `statementId` when supporting runtimes older than the `componentId` fallback.
3. Run `WidgetDemoTests` on an iOS simulator and **open every PNG**. Reject blank cards, overlap, clipped or ellipsized key labels, low contrast and big empty areas.
4. Drive each button with `runtime.apply`; run `@Execute` through `JavaScriptActions.run` with a fixture host. Set the snapshot date near fixture timestamps, or countdowns read in millions of minutes.

## 5. Version and publish

- Published bytes are immutable. Any change to a published bundle means `revision + 1`, keeping every old state key compatible, or installed widgets stay on the old revision.
- `npm --prefix Server test` runs TypeScript checks and Node tests. `npm --prefix Server run seed:sql` writes `.wrangler/seed.sql` and bundle files under `.wrangler/bundles/<key>/<revision>/<sha256>.json`; it computes each digest but does not print it.
- Publish **only the new revision**: upload that one R2 object, then insert its D1 row. Don't run the full remote seed, which re-uploads each current bundle and upserts catalog rows. Then check that the API digest, the download hash, the 304 response and the website source tabs match.

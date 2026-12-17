---
name: creating-dynamic-widgets
description: Design, author, validate and snapshot a DynamicWidgetKit program bundle (program.json, layout.openui, actions.js). Use this whenever a task touches a downloadable widget program - creating one, changing its layout, copy, actions or refresh, reviewing one, or debugging why it looks wrong on the Home Screen - even if the request only says "make a widget for X" or "the small size looks cramped". It covers what to show in each size, truncation, balanced columns, refresh and stale data, and the scripts that check a program in every size before it ships.
---

# Creating dynamic widgets

A program is three files that the app downloads and runs: a manifest, an OpenUILang layout that also declares the initial state, and optional JavaScript. OpenUILang evaluates `layout.openui`, `DynamicWidgetView` draws the result, and each script call runs in a fresh JavaScript context. OpenUI's theme sets the visual style, so a program decides content and arrangement. Keep program-specific code out of `Sources/`.

`Examples/Programs/` shows the mechanics: `counter` (local actions), `travel` (bound checkboxes and a script), `subway` (location, network, refresh, countdowns). Copy their structure, not their look: colors, copy and density belong to each widget's own subject.

## Workflow

1. Decide what each family shows before writing layout ("Design for the frame"), and what changes over time ("Refresh and time").
2. Write the bundle in a scratch directory. Open `references/layout.md` for component signatures, functions, tokens and sizes, and `references/actions.md` before writing actions or JavaScript.
3. Write fixtures for the hard cases, then run `scripts/widget-dev.sh validate`, `run` and `snapshot` ("Verify"). Open every image; most layout problems only show there.
4. Fix and repeat until the report is clean and the images read well, then load it on the Home Screen.

## Bundle

A program directory `<key>/` holds `program.json`, `layout.openui` (the layout and the initial state) and `actions.js`. The catalog seed publishes every directory in `Examples/Programs/`, so draft anywhere else and move the directory there only when it is ready to ship.

- **Manifest:** `programKey` (matches the directory, `^[a-z0-9_-]+$`), `revision`, `title`, `summary`, `families`, `permissions` (capability names such as `"location"`; the host must provide each one or install fails), `network` (exact lowercase hosts), `kitVersion: 6` (`WidgetProgram.kitVersion`: the component library, OpenUILang version, JS context and bundle format the program is written for; the runtime rejects any other value), and an optional `refresh` (a JS function name). There is no `libraryVersion` or `languageVersion`.
- **State:** declare every persisted key in the layout as `$key = <default>`; that is its only default (and what `@Reset` restores). Do not declare `$family` or `$now`: the host injects them, and a declaration is rejected. A program has one document: every placed widget of it, in any size, shows the same state.
- **Limits:** layout 32 KiB UTF-8, JS 128 KiB UTF-8, encoded state 64 KiB, and encoded program/download bundle 256 KiB.

## Design for the frame

A widget is glanced at, cannot scroll and clips what does not fit. Decide the content per family before writing layout.

**Budget each family.** Branch on `$family`.

- Small has room for one idea: one value with a short label, or two to three short rows. Remove information rather than shrink it: drop secondary labels, captions, timestamps and explanations. For a list, small can show the aggregate (a count, a bar, the next item) and one icon per item instead of names. Replace labelled buttons with `IconButton` (its `label` is still read aloud) and words with an `Icon` or `Badge`. An icon may replace text only when it carries the same information by itself; check the cases where it would not.
- Medium is wide and short: use side-by-side columns, not more rows. Its height is the same as small.
- Large has height: add rows or a secondary section, and keep the same hierarchy. Do not just stretch medium.
- A read-only small is fine when its controls would not fit; medium and large can carry them.

**Fit every string.** Nothing shrinks to fit, and text that wraps takes height from its neighbours.

- Test with the longest realistic value: long names, large numbers, the widest time ("12:58 PM", "1 hr, 0 min").
- Add up each row before trusting it: cells plus gaps against 126 pt in small, about 145 pt in each half of medium, 306 pt across medium and large (rough sizes in `references/layout.md`). Bare text gets about 20 characters per line at `sm` in small; a row with an icon, a label and a value leaves the label under ten.
- In a row, let exactly one text give way: wrap it in a `Box` with `flex` 1 and give it `maxLines` 1. Keep the other cells short enough to show whole. When the fixed cells alone are too wide, every text in the row is cut to a letter or two, not only the last.
- `maxLines` exists on `Text` only. `Title`, `Caption`, `Badge` and button labels wrap, so cap or abbreviate their strings (a small `Title` breaks "123,456,789" across two lines).
- Prefer shortening the data to an ellipsis mid-word: have the script supply a full, a short and a coded form (or cut with `@Slice(text, 0, n)`), drop suffixes, cap numbers ("99+"), and pick the form per family.

**Keep parallel parts equal.** Columns or rows that sit side by side must have the same structure and height.

- Give each the same number of lines. If one side's label can wrap to two lines and the other's cannot, cap both to one line with the same budget; one tall column pushes its neighbours out of alignment.
- Give each the same number of rows. Pad a short list with placeholders or cap the longer one.
- Give repeated cells equal `flex`, or a fixed width sized for the widest value, so values line up across rows; use `tabularNums` for changing numbers. A fixed cell that is too narrow truncates its value.
- When the number of columns varies, choose the string form and text size from the count and apply it to every column, so all columns change together.

**Lists of varying length.** Cap the list per family in `actions.js` or with `@Take`, and design for the maximum count first. Then check the minimum: a short list leaves white space, which is better than stretched rows. Make any optional section depend on the count so the fullest list still fits.

**Keep structure stable across entries and states.** Content animates between timeline entries only when the tree keeps its shape, and a press is addressed by tree position. So between entries, refreshes and taps, change values and not structure: keep the same rows in first-run, empty, filled and failure states where possible, reserve a slot (fixed width, possibly empty text) for anything that comes and goes, and put status in a slot that always exists. A mode the user switches on purpose, such as an edit view, may replace the body.

**Cover every state.**

- First run is the defaults, and it lasts: a refresh does not run until five minutes after install. Make the defaults a useful widget, not a spinner or a row of dashes.
- Filled, empty result, failure with earlier data, failure with none, and permission denied when the program uses one. In small the message is an icon and a word or two in the status slot.
- A program without network still has a failure case: stale state, saved before a boundary (midnight, a deadline) that the layout must handle from `$now` alone.

**Controls.** Every `Button`, `IconButton` and `Pressable` needs an action. There is no scrolling, text input or "Show more".

- A control needs about 32 pt of height, and 44 pt is comfortable to hit. That is at most three control rows in small or medium, and one row costs a quarter of the height, so keep at most two or three controls in small and leave space between them.
- Rows the user taps in quick succession (checklists, per-item counters) should be fixed slots, not `@Each` items: a tap on a list position is refused if state changed after the entry was drawn (`references/actions.md`).
- For settings, add a mode flag in state: the normal view carries one small entry point, and the edit view replaces the body with a few controls and a way back. In small, edit one item at a time or leave editing to the larger sizes.

**Appearance.** Use theme tokens (`ink`, `muted`, `faint`, status colors; list in `references/layout.md`): they adapt to light and dark. Hex colors do not, so pair a fixed background with a fixed `scheme` and check the contrast of every fixed color in both. The Home Screen can also draw widgets tinted or clear over the wallpaper, so do not let color alone carry meaning: pair it with an icon, a word or a shape.

## Refresh and time

- `"refresh": "<function>"` in the manifest names a function in `actions.js`. The host calls it when it builds a timeline, if the document was last saved at least five minutes ago (`WidgetHost.refresh`), and saves the returned state. Install, refresh and every tap count as a save, so a tap postpones the next refresh. The system decides when timelines reload; do not promise an exact interval. Programs without `refresh` only change on a tap.
- The Display widget builds five entries one minute apart and asks for a new timeline after five minutes. Each entry evaluates the layout again with its own `$now`, with the same state. So anything that must change between refreshes has to be computed in the layout from `$now`, or drawn with `Time`, which ticks by itself.
- Store absolute times in state (Unix milliseconds, or convert seconds with `* 1000`), not "in 4 min" strings: stored text is stale by the next entry. Use `Time(at, "relative" | "timer" | "offset" | "time" | "date")` or arithmetic on `$now`.
- Expect stale state: entries are shown up to several minutes after the refresh, longer when offline. Filter in the layout what `$now` has passed (a departed train, a finished event), and show the data's age (`Time($updatedAt, "relative")`) when freshness matters.
- For a boundary such as a daily reset, the script stores the next boundary as an absolute time; the layout compares `$now` with it and draws what the script will store. `refresh` and every `@Execute` function apply the same roll-over first, because a tap can arrive on stale state. `@Set` and bound controls cannot roll over, so change such data through a script.
- A script sees the device's time zone (`new Date(ctx.now)`, `getTimezoneOffset()`), the layout does not: store offsets or boundaries in state. Do not read the user's locale or 12/24-hour setting from `Intl`; in the widget it did not match the device. `Time` follows the device's settings, so use it for times in the device's zone, and write other times in a form that reads the same everywhere ("3:48 PM").
- On failure, keep the previous data and set a flag or message in state; clear it on success. Only show an empty or error body when there is nothing earlier to show. A script that throws leaves state unchanged and the host shows its own message.
- A refresh has 8 s per fetch and 10 s per run, and can reach declared hosts only (`references/actions.md`), so fetch little and fail fast.

## Verify in every size, light and dark

`scripts/widget-dev.sh` (next to this file) runs only on a Mac with Xcode: every command goes through `swift test` or `xcodebuild` and the iOS Simulator. Elsewhere, write the bundle and fixtures and leave this section to a Mac. It checks any directory of programs without publishing: pass the directory or set `DWK_PROGRAMS`. `DWK_ONLY=key1,key2` limits a run.

**Fixtures.** Add `fixtures/<name>.json` beside `program.json`: a partial state merged over the defaults. The default state is always checked too. Write at least:

- `filled`, and `long` with the longest realistic strings and numbers and the fullest lists;
- `empty` and `failure` (for a program without network: stale state past a boundary);
- the fewest and the most items when a count can vary, and one fixture per mode (editing, all done).

A top-level `"$now": <Unix ms>` key sets the entry date (default: the present). The string values `"$now"`, `"$now+60000"`, `"$nowSec-30"` anywhere in a fixture become times relative to it, so countdowns and ages stay realistic. The seed ignores `fixtures/`.

```sh
S=.agents/skills/creating-dynamic-widgets/scripts/widget-dev.sh
$S validate <programs-dir>              # Mac only, seconds
DWK_ONLY=<key> DWK_FIXTURE=filled DWK_ARGS='{"id":2}' $S run <function> <programs-dir>
export SIMULATOR_UDID=<booted iOS 18+ simulator>
$S snapshot <programs-dir> <out-dir>    # PNGs and report.txt per program
```

1. `validate` builds each bundle as the seed does, constructs `WidgetRuntime(program:language:)`, adopts each fixture as a script result would be, and evaluates every fixture in every family. It fails on a missing script function, a key mismatch or an oversized bundle, warns about icon names that are not in the catalog, and prints every string each family shows. Read that list to see what small still carries. It shows whole strings, so it says nothing about truncation.
2. `run` calls one `actions.js` function in the real script host, as a refresh or `@Execute` would, and prints the adopted state and each family's strings. It starts from `DWK_FIXTURE`, passes `DWK_ARGS` as `ctx.args`, and `DWK_AFTER=<ms>` runs it that long after the fixture's date (a day later, past a deadline). `fetch` reaches the declared hosts; permissions fail as if denied. Run `refresh` and every action on the first-run, filled and stale fixtures.
3. `snapshot` renders each fixture in each family, light and dark, through `DynamicWidgetView`. Per program it writes `<fixture>.png` (a contact sheet: light row, dark row; small, medium, large), `<fixture>-<family>-<light|dark>.png` and `report.txt`. The report gives the height the content needs against the whole frame, margins included, and fails on overflow ("OVERFLOWS by N pt"), which on a device means clipped or squeezed content. A `Spacer` in the root column makes "needs" equal the frame, which hides how much room is left. Truncated text is not an error and the report's note about it is vague, so the images are the only check.
4. Open every contact sheet. Check: nothing clipped or touching the edge; no value cut to an ellipsis or broken across lines; side-by-side parts the same height and line count; small shows less, not smaller; first-run, empty and failure states read well; both appearances have contrast; every icon is the one intended; controls are separate and large enough.
5. On the Home Screen (simulator): `$S build` installs WidgetDemo; `$S install <programs-dir>` writes the programs into the simulator's Display store as a download would (`DWK_FIXTURE=<name>` also saves that fixture as state) and reloads widgets. Add a Display widget, or touch and hold one, Edit Widget, and choose the program. A stored revision is immutable: raise `revision` before installing changed files.
   - Look at the first-run state, then `$S age <key>` to make the document due and reload: the `refresh` function runs and the widget should fill in. Without `age`, a refresh waits until five minutes after the last save.
   - Tap each control and confirm the values change in place. A `Pressable` is found by its children's text, so its accessibility label changes with state.
   - Compare with the snapshot: the frame is a little larger on most phones, and the background may be tinted or clear.

The Home Screen step is worth doing for any widget that uses `Time`, because snapshots are drawn off screen and can differ from WidgetKit there. Observed once: a `Caption` followed by a relative `Time` in one `Row` passed the snapshot, but on the Home Screen the `Time` took the row's whole width, the caption wrapped one character per line, and the top of the widget was pushed out of the frame. Until you have seen it on the Home Screen, give a live `Time` its own line or fold the label into it.

The simulator commands take a lock (`/tmp/dwk-sim.lock`) so parallel agents do not collide, and wait for it; `$S lock` and `$S unlock` hold it across a manual session (pass `DWK_SIM_LOCK_HELD=1` to commands run inside).

When the program joins `Examples/Programs`, `swift test` validates it through `ProgramDirectoryTests`; also test its script with `ProgramScript.run` as in `Tests/DynamicWidgetKitTests/ScriptTests.swift` and its presses with `runtime.perform` as in `HostTests.swift`, and add it to `ExampleProgramTests` and the snapshots in `Examples/WidgetDemo/Tests/DemoTests.swift`. Run from the repository root on a Mac with Xcode 27 and Swift 6.4. Regenerate the demo with XcodeGen after changing `project.yml`.

```sh
swift build && swift test
xcodebuild test -project Examples/WidgetDemo/WidgetDemo.xcodeproj -scheme WidgetDemo -skipMacroValidation \
    -destination "platform=iOS Simulator,id=$SIMULATOR_UDID"
```


# Dynamic widgets for iPhone
## Product and engineering handoff

**Goal** — Let people browse a server catalog on their Home Screen, download an OpenUI program, and use it as an interactive widget without reopening the app for routine actions.

**Two gallery entries, one extension.** The **Console** is a paged catalog with a Download button on each row. The **Display** is a configurable host for one downloaded program per placement. A downloaded widget is a *program*: a manifest, an OpenUI layout that also declares the initial state, and an optional JavaScript file of actions. The app ships the native component library and the operations those programs may use; the package knows nothing about any particular program.

**Reference milestone** — Counter is on Console's second page. Download it, choose it in a Display, tap **Add one** twice offline and read **2**, terminate the app, and confirm the next render still shows 2. A second Display showing Travel must be unchanged. Counter starts at 0.

## 1. Required behavior

### Console

| Behavior | Requirement |
|---|---|
| First render | Show the cached page, or a **Load catalog** button. Rendering never fetches; every network call happens inside a button's intent. |
| Paging | Two items per page in every size. Previous and Next are native buttons, disabled when there is no page in that direction. Medium and large show a page indicator; small omits it. |
| Row actions | Each row shows **Download**, **Downloading…**, **Downloaded**, **Update** or **Retry** (symbols in small). A tap installs the exact program key and revision the button captured, never a row index. Console never edits or executes programs. |
| Failure | Keep the last successful page visible, show **Offline · Retry** as a tappable row, and keep cached pages browsable without connectivity. Do not advance the page until the target page is available. |
| After install | Show **Downloaded** with “Choose in Display”. Downloading never changes a Display selection. A newer catalog revision shows **Update**; removing a program from the server leaves the installed copy usable. |
| Refresh and races | **Refresh catalog** revalidates the current page. A late response from an earlier navigation must not move the user. Repeated downloads of one revision converge on a single installation. |

### Display

| Behavior | Requirement |
|---|---|
| Before selection | One “Choose a widget” surface with guidance text: point to Console when nothing is installed, otherwise “Touch and hold → Edit Widget → Choose”. No link or button intercepts it. The placement prompt asks for a selection when the widget is added. |
| After selection | The program fills the frame, restores saved state, and handles its buttons in place. Selection changes through Edit Widget. |
| Identity | Selection belongs to the placement and is stored in its configuration. State belongs to the document, or to a per-placement instance of it. Two placements showing different documents are independent. Two placements on the same shared document converge after a tap. A new placement defaults to its own instance, so two Counters count separately unless both choose **Shared**. |
| Rename, delete | Renaming keeps the key; the picker shows the new title on its next query, and WidgetKit may keep the old label on an already-configured row. A deleted document shows “Widget removed. Choose another in Edit Widget.” Nothing ever substitutes another program. |
| Errors | A locked device or unopenable store shows a short recovery message. An incompatible or broken program shows an error card with the reason, never a blank tile. |
| Refresh | Programs that declare a refresh function are refreshed when the timeline is built, at most every five minutes, and get several timed entries so time-based text advances. Others get one entry that never expires. |

### Containing app

Setup and management only: a location permission checklist, App Group directions, the same catalog browser Console uses, a gallery that previews each installed program at small, medium and large with working taps, and rename, duplicate and remove. The app and the extension read and write the same database; every edit is committed before the widgets are asked to reload.

## 2. Core package requirements

These are the guarantees the package must hold regardless of UI. Each is implemented and tested in the repository.

- **Programs are data.** A bundle is JSON: manifest fields plus two text files. No downloaded Swift, scripts outside the sandboxed JavaScript context, arbitrary calls, or server-chosen network destinations. The manifest declares the capabilities (`permissions`) and the exact HTTPS hosts (`network`) its script may use, and the kit version it was written for.
- **One kit version per build.** A build runs only programs with its exact kit version (currently 6). The catalog lists, per program, the newest revision for the requesting build's version. Incompatible installed programs stay listed and show an error card until a compatible revision replaces them.
- **Validation before publish.** Installing checks manifest shape, size limits (layout 32 KiB, script 128 KiB, state 64 KiB, bundle 256 KiB), parses the layout, renders the defaults in every declared size, verifies every button has an action and every bound control binds declared state, rejects links, queries, mutations and unsupported steps, and confirms the host provides every requested capability and the script defines every referenced function. Any failure leaves the previous installation untouched.
- **State comes from the layout.** `$name = default` declarations are the only defaults. Saved values are merged over defaults on every render and on every upgrade. Numbers, booleans, strings, arrays, objects and null are kept distinct. `$family` and `$now` (milliseconds) are injected read-only.
- **Immutable revisions, forward-only documents.** A revision's bytes never change once stored. A document never moves to a lower revision. An upgrade migrates every instance's state in the same transaction as the revision switch, and rolls back entirely if any instance cannot adopt the new layout.
- **Presses survive process death.** A button tap is a serializable request: document, revision, encoded press with its element address, size, entry time, and a digest of the state that was drawn. The intent rebuilds the request in a fresh process; it never carries executable source.
- **Replay against current state.** The host re-evaluates the layout at the entry time with the newest saved state and finds the control again. A revision mismatch, a missing or disabled control, or a changed list position is refused and the widget reloads. Everything else applies to the newest state, so two quick taps on Counter both count and two quick taps on a checkbox toggle it twice.
- **All-or-nothing actions.** `@Set`, `@Reset` and `@Execute` steps run in order, each seeing earlier results; script steps come last. One compare-and-swap save commits the whole sequence or nothing. A lost save race retries built-in steps and refuses script steps, so a slow script never overwrites a newer save.
- **Sandboxed scripts.** Each run gets a fresh JavaScriptCore context with `eval` and `Function` removed, a 10-second budget, the declared capabilities as async globals, and a `fetch` that allows only body-less HTTPS GET to a declared host on port 443, without credentials, cookies or redirects, capped at 512 KiB and 8 seconds. Results must be objects with declared keys only.
- **Cross-process consistency.** One SQLite database in WAL mode, every write in an immediate transaction, saves guarded by a state version, each process on its own connection. Catalog paging state uses the same store so the app and Console agree.
- **Privacy.** Everything is scoped to an account and can be cleared in one transaction. Programs that declare permissions render as privacy-sensitive. Coordinates stay on device; Subway sends only a station id.

## 3. Implementation

### Architecture

```mermaid
flowchart TD
    S["Catalog server"] -->|Listing or immutable bundle| N["Catalog client\nverify digest and manifest"]
    C["Console buttons"] --> I["Browse and Download intents"]
    I --> B["Catalog browser\nhistory, cached pages, transfers"]
    B --> N
    N --> H["Host install\nvalidate, migrate"]
    H --> DB[("Shared SQLite\nApp Group")]
    B --> DB
    A["Containing app"] <--> DB
    DB --> C
    DB --> Q["Entity queries\nwidget and instance pickers"]
    Q -->|Document address| P["Display timeline provider\nrefresh if due"]
    DB --> P
    P --> R["Snapshot renderer"]
    R -->|Serializable press| X["Execute action intent"]
    X --> E["Host perform\nreplay, save, reload"]
    E --> DB
    E -.->|reload Display| P
```

| Layer | What it does |
|---|---|
| Widget extension | One bundle with the Console (static configuration) and the Display (intent configuration). Registers the host factory at launch so a fresh process can find it. Supports small, medium and large. |
| Shared store | Account-scoped SQLite with four tables: revisions, documents, instances and records. Migrates its own schema in place. Install, save, rename, duplicate, remove and clear are single transactions. |
| Catalog client and browser | The client lists one page or downloads one bundle and verifies it; it holds no state. The browser owns the cursor history, up to 32 cached pages with ETags, download status and a request token, persisted as one record in the store. |
| Runtime | Parses the layout with the OpenUI language, validates per size, derives defaults, evaluates state, and resolves a press by element address. Shares its component spec with the renderer so validation and rendering agree. |
| Script bridge | Runs one function per call in an isolated context with the host's capabilities and the policed `fetch`. |
| Host | Installs, refreshes and performs. Refresh never reloads timelines; perform always does, including after a refusal. |
| Renderer | Prepares per-size state, draws a synchronous snapshot, caches it by source, state, size and entry time, disables text selection so WidgetKit can archive it, and animates changed values between entries. Turns taps into press requests and routes them to the intent in the extension or straight to the host in the app. |
| Intents | The action intent that replays presses, and the instance picker that offers Shared, existing instances and New. Linked to the extension only. |
| Server | A read-only Cloudflare Worker: metadata in D1, bundles in R2, a static catalog website, a seed script that publishes the example directories. |

**Dependency.** The renderer and language come from a fork of OpenUI (`winstondu/openui`, branch `winston/widgetkit-simplify`) that adds a headless evaluator with element addresses, serializable presses and a synchronous snapshot view. The pin in `Package.resolved` is the contract; upgrading means moving the pin, running the package tests and repeating the Home Screen checks. iOS 18 is the deployment target. The demo builds without an App Group by default; in that mode Console downloads reach Display but the app cannot see them.

### Program format

```json
{
  "programKey": "counter",
  "revision": 6,
  "title": "Counter",
  "summary": "Count from 0, even offline.",
  "permissions": [],
  "families": ["small", "medium", "large"],
  "network": [],
  "kitVersion": 6,
  "files": {
    "layout.openui": "$count = 0\n…",
    "actions.js": "// Counter uses OpenUI's built-in @Set and @Reset.\n"
  }
}
```

An optional `refresh` names the script function to run on timeline reloads. The layout's root must be a `Widget`; its components are a fixed library of 23 (layout, text, badges, icons, charts, time, progress, buttons, bound checkbox, radio group and segmented control). Buttons take `@Set`, `@Reset`, `@Execute` or an ordered list of them. Published programs today: Counter 6, Travel 5, Subway 9.

### From download to Home Screen

1. **Browse.** A Console button runs an intent that updates the shared browsing record under a transaction, serves the page from cache when it has one, otherwise fetches with the cached ETag, and commits only if its request token is still current. Failures set the error text and leave the cached pages alone. Console reloads itself; a transfer in flight schedules another reload after two minutes so a killed download falls back to Retry.
2. **Install.** The download intent refuses to start while a transfer for that program is active, fetches the bundle, verifies the SHA-256 against the listing and the manifest against the item, and hands it to the host. The host validates as in section 2 and installs in one transaction, migrating every instance on an upgrade. Both widget kinds reload.
3. **Select.** The Display's configuration intent holds an optional widget entity and an optional instance entity. The widget query lists installed documents; the instance query depends on the chosen widget and offers Shared, each existing instance by title, and New, defaulting to New when per-widget state is on. On systems before iOS 27 a string-valued picker is used because older systems may drop a selected entity.
4. **Render.** The timeline provider resolves the document address, runs the refresh if due, and builds entries from the program and state together. The renderer validates each declared size, injects `$family` and `$now`, and draws the complete snapshot in one pass. Missing documents and store errors become guidance text on the onboarding surface; program failures become an error card.
5. **Tap.** The renderer emits a press request. The intent rebuilds it, the host checks the revision, replays the press against the newest state at the original entry time, runs the steps, saves with compare-and-swap, and reloads the Display kind. Bound controls write their declared variable directly, with a stale-toggle rule so a quick double tap counts twice.
6. **Refresh.** Script refreshes run only when the provider asks and only after five minutes since the last save, so a new instance refreshes at once and a busy one does not loop.

### Server contract

Two read-only endpoints over HTTPS, no authentication: a listing (`/v1/programs` with `kit`, `limit` 1–50 default 2, and an opaque cursor; returns items, next and previous cursors, and a total; revalidates with ETags) and an immutable bundle per program key and revision (served with a one-year immutable cache header and its digest as the ETag). The listing filtered by kit version returns each program's newest compatible revision; the website calls it unfiltered. Publishing assembles each example directory into a bundle, uploads the bytes, and upserts metadata; a changed digest for an already published revision is rejected, so fixes always take a new revision number. Earlier revisions stay downloadable.

## 4. Release boundaries

- **First-tap behavior is a release decision.** The unconfigured surface has no link or button; what a tap does is up to the system. No recording of a newly added Display, a dismissed prompt, or a later unconfigured tap exists. Measure on the minimum and latest systems and ship one-tap claims only where reproduced. The fallback is the placement prompt plus the Edit Widget path already shown as text.
- **Redraw timing.** On the iOS 27 simulator, Counter reset and Subway refresh sometimes saved while the tile kept the previous frame. Track as a redraw issue even when the intent replay test passes.
- **Distribution review.** Check the declarative language, the sandboxed JavaScript bridge and the catalog against App Review Guidelines §2.5.2 and §4.7 before widening capabilities. Not yet recorded.
- **Network model.** Downloads are bounded, in-intent requests with 6-second request and 8-second resource timeouts and a 256 KiB cap. There is no background transfer or completion recovery; the two-minute transfer window covers an intent that dies mid-download. Revisit before publishing larger programs.
- **Upgrade constraint.** Removing a declared state variable in a new revision fails the upgrade for existing installs, which then stay on the old revision. Keep variables or ship a kit version bump.
- **Scope not built.** Accounts, sign-in, Keychain, account switching, recovery of a removed document beyond reselection, and per-instance management in the app.

## 5. Acceptance matrix

| Test | Passing result | Coverage today |
|---|---|---|
| Fresh install, empty account | Console offers **Load catalog** and loads page one. Display points to Console. | Manual (README default-build check) |
| Page two, duplicate Download taps, late page-one response | One installation; the second tap finds an active transfer and exits. Page stays on the latest requested cursor. | Browser logic; manual |
| Offline, timed-out or interrupted transfer | Cached pages and installed widgets keep working; row shows Offline · Retry or Retry; no partial picker entry. | Store rollback test; manual |
| Malformed, oversized or unsupported program | Rejected at verification or install; prior revision and state retained; Console shows an actionable message. | Catalog, host and runtime tests |
| Two Display copies, different documents | Independent selection and content through process death and relaunch. | Manual |
| Same document selected twice | Both on Shared: one tap updates both after reload. Each on New: independent counts. | Store and host instance tests; manual |
| Counter at 0, two quick taps | Stored value 2 even from one snapshot; next timeline shows 2 offline. | Host concurrency tests; demo replay test |
| Stale button after a program update | Old press carries the old revision and is refused; widget reloads safely. | Host test |
| Reset, ordered actions, failure halfway | Defaults restore, steps run in order, a thrown step saves nothing. | Runtime tests |
| Catalog upgrade keeps state | Counter, Travel and Subway upgraded from older revisions keep id, compatible state and instances. | Demo and store upgrade tests |
| Rename, duplicate, remove | Key preserved; duplicate is an independent pinned copy; removal prompts reselection on the affected Display. | Store test; manual |
| Script boundaries | Forbidden hosts, schemes, ports, methods and bodies are refused; `eval` is gone; runaway scripts time out. | Host and script tests |
| Native first-tap behavior | Measured path documented per supported system. | **Not recorded** |

**Handoff status** — Behavior, storage, catalog, action replay and per-widget state are implemented and tested. Device runs on the minimum and latest systems, the first-tap recording, the redraw issue, performance figures and the distribution review remain open. Start qualification from the README's regression checks and this matrix.

[README](../README.md) · [Server](../Server/README.md) · [Authoring skill](../.agents/skills/creating-dynamic-widgets/SKILL.md) · [OpenUI fork](https://github.com/winstondu/openui/tree/winston/widgetkit-simplify) · [Configurable widgets](https://developer.apple.com/documentation/widgetkit/making-a-configurable-widget) · [Widget interactivity](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities) · [Placement prompt](https://developer.apple.com/documentation/swiftui/widgetconfiguration/promptsforuserconfiguration()) · [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)

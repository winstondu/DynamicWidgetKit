# Dynamic widgets for iPhone
## Product and engineering handoff · Revised against the repository

**Goal** — Let people browse a server catalog on their Home Screen, download an OpenUI program, and use it as an interactive widget without reopening the app for routine actions.

**Two gallery entries, one extension.** The **Console** is a paged catalog with a Download button on each row. The **Display** is a configurable host for one downloaded program per placement. OpenUI Lang is the declarative language describing the layout, state variables and actions. DynamicWidgetKit ships the native component library and the operations those programs can use.

**Status** — The earlier handoff described an architecture to build. The repository now implements it: a Swift package (`DynamicWidgetKit`), a demo app with both widgets (`Examples/WidgetDemo`), a Cloudflare Worker catalog (`Server`), three published programs (`Examples/Programs`) and an authoring skill (`.agents/skills/creating-dynamic-widgets`). This document records what is built, the contracts it fixes, and what is still a release decision. It supersedes the first-release handoff; the README remains the user-facing reference.

**First milestone, as shipped** — Counter is the third catalog item, so with two rows per page it sits on page two. Download it from Console, choose it in a Display, tap **Add one** twice offline and read **2**, then terminate the app and confirm the next render still shows 2. A second Display configured for Travel must remain unchanged. Counter declares `$count = 0`, so the stored value after two taps is 2 (the old 41 → 42 figure was a test fixture, not the program).

## 1. Product contract

| Surface | User experience | Required behavior (as implemented) |
|---|---|---|
| Console | Page of titles, summaries, permissions, a row action, Previous, Next, Refresh and a page indicator | Browses cached pages and fetches missing pages through `BrowseIntent`; downloads one program through `DownloadIntent(key, revision)`. Controls are native WidgetKit buttons and identical for every program. Two items per page in every family. |
| Display before selection | A single “Choose a widget” surface | Text only: “Download in Console, then choose here.” when nothing is installed, otherwise “Touch and hold → Edit Widget → Choose”. No link or button intercepts the surface. `.promptsForUserConfiguration()` asks for a selection when the widget is added. |
| Display after selection | Selected program fills the available space | Restores saved state, renders locally, handles supported buttons in place. Change the selection through Edit Widget. With per-widget state on, a second parameter chooses **Shared**, an existing instance, or **New**. |
| Containing app | Setup and management | Location permission checklist, App Group directions, the same catalog browser as Console, installed gallery at small, medium and large with live taps, rename, duplicate and remove. The app and the extension open the same SQLite file. |

**Defaults in the code** — iOS 18 is the deployment target and iOS 27 selects the entity-based configuration intent. Console shows two items in every family (`CatalogBrowser.pageSize`). Display supports small, medium and large. One shared browsing position per store record, keyed by origin and kit version. Downloads and state stay on the device under the fixed account `"local"`. No sign-in, Keychain or account switching exists.

### Console flow

1. On first render, Console shows the cached page or a **Load catalog** button. The timeline provider never fetches; every network call runs inside a button's intent (`BrowseIntent` with `previous`, `next` or `reload`; `DownloadIntent`). Previous is available only when the cursor history has more than one entry, Next only when the page has `nextCursor`. Medium and large show `n / total pages`, computed from the server's `total` and the page size of 2; small hides the counter.
2. Each row shows **Download**, **Downloading…**, **Downloaded**, **Update** or **Retry**. Small uses symbols instead of words. A Download tap installs the exact `programKey` and `revision` captured by the button, never a row index. Console does no source editing or program execution.
3. The last successful page stays visible during failure. The error row reads **Offline · Retry** and is itself a `BrowseIntent(.reload)` button. Cached pages remain browsable without connectivity. The cursor history advances only when the target page is cached or freshly fetched.
4. After installation the row shows **Downloaded** with “Choose in Display” beneath it on medium and large. Downloading never changes a Display selection; the intent reloads both kinds so Display's empty-state guidance updates. A newer revision in the catalog shows **Update** for an installed program with a lower revision. Removing a program from the remote catalog leaves the installed copy usable.
5. **Refresh catalog** re-fetches the current page with `If-None-Match`; a 304 keeps the cached page. Every navigation stores a request token in the shared record, and an older response that finishes later is dropped. A `nextCursor` already in the history is rejected as an invalid page. Installing the same bundle twice is a no-op in the store, so a lost download race only repeats the install.

### Display flow and identity

The native configuration parameter is an optional **AppEntity** (`WidgetEntity`), whose identifier is the stable local document key and whose title is the document's current title. `WidgetQuery.suggestedEntities()` lists every document in the store; `entities(for:)` resolves saved keys. A missing selection shows the onboarding surface. On systems before iOS 27 the demo falls back to `SelectDocumentIntent`, a `String` parameter with a `DynamicOptionsProvider`, because older systems may deserialize a selected entity as nil.

| Situation | Result in the current build |
|---|---|
| Two placements select different documents | Layout and state are independent. Each timeline provider reads its own selected key. |
| Two placements select the same document | With `Demo.perWidgetState` **on** (the default), each new placement defaults to a **New** instance and counts on its own. Choosing **Shared** on both makes them share state; `host.perform` reloads the Display kind so siblings converge. With the flag off, every placement shares the document's state. |
| User needs two independent counters | Place two Displays and keep the default **New** instance for each. Duplicating in the app still works and creates a pinned copy with its own key and revision. |
| App renames a document | The key is preserved; `store.rename(id:title:)` stores an override and a blank title restores the program title. The picker shows the new title on its next query. WidgetKit may keep the old title on an already-configured row. |
| Selected document is deleted | Display shows “Widget removed. Choose another in Edit Widget.” on the onboarding surface. If the system drops the parameter, the unconfigured flow applies. Nothing substitutes another program. |
| Store cannot be opened (device locked, missing group) | Display shows “Unlock iPhone and open the app to check this widget.” |
| Installed revision is from another kit version | `DynamicWidget` fails validation and `DynamicWidgetView` shows an error card with the reason instead of a blank widget. Console offers **Update** once the catalog has a compatible revision. |

A widget **kind** identifies a gallery entry (`"WidgetConsole"`, `"WidgetDisplay"`), a **placement** is one copy on the Home Screen, a **document** is an installed program plus its state, and an **instance** is one document's per-placement copy, addressed as `"<document>#<instance>"`. Selection belongs to the placement and is stored in its configuration intent. State belongs to the instance. Neither the server nor Console knows a placement identifier; WidgetKit tells a provider nothing about which placement it is drawing, which is why the instance lives in the configuration.

## 2. Architecture

```mermaid
flowchart TD
    S["Catalog Worker · D1 + R2"] -->|Page or bundle| N["WidgetCatalog"]
    C["Console buttons"] --> I["BrowseIntent · DownloadIntent"]
    I --> B["CatalogBrowser"]
    B --> N
    N -->|Verified bundle| H["WidgetHost.install"]
    H -->|Validate · migrate| DB[("Widgets-v2.sqlite · App Group")]
    B -->|Pages · transfers · history| DB
    A["Containing app"] <--> DB
    DB -->|Cached record| C
    DB -->|Documents · instances| Q["WidgetQuery · WidgetInstanceQuery"]
    Q -->|Document address| P["DisplayProvider"]
    DB -->|Program · state| P
    P -->|refresh if due| H2["WidgetHost.refresh"]
    P --> R["DynamicWidget · DynamicWidgetView · OpenUISnapshotView"]
    R -->|Encoded press + address| X["ExecuteWidgetAction"]
    X --> H3["WidgetHost.perform"]
    H3 -->|Compare-and-swap save| DB
    H3 -.->|reloadTimelines(Display)| P
```

WidgetKit schedules rendering. App processes can stop between any two interactions, so every arrow into the database is a transaction and every press is replayed from stored data.

| Module | Responsibility | Location |
|---|---|---|
| Widget extension | `@main struct DemoWidgets: WidgetBundle` with `ConsoleWidget` (`StaticConfiguration`) and `DisplayWidget` (`AppIntentConfiguration`). Registers the host in its initializer. Links `DynamicWidgetKitIntents`. | `Examples/WidgetDemo/Widgets` |
| Shared store | `WidgetStore`: SQLite in WAL mode, `BEGIN IMMEDIATE` transactions, 5 s busy timeout, `user_version` 3 with in-place migration. Every row is scoped by `account`. Each process opens its own connection. | `Sources/DynamicWidgetCore/Store` |
| Catalog client | `WidgetCatalog`: lists `GET /v1/programs?kit=6`, downloads immutable bundles, verifies SHA-256 and manifest, refuses redirects, caps responses at 256 KiB, 6 s request and 8 s resource timeouts. Holds no browsing state. | `Sources/DynamicWidgetKit/WidgetCatalog.swift` |
| Catalog browser | `CatalogBrowser`: cursor history, up to 32 cached pages with ETags, transfer status, request token. Persisted as one JSON record in the store's `records` table so the app and Console see the same page. | `Examples/WidgetDemo/Shared/CatalogBrowser.swift` |
| Program runtime | `WidgetRuntime` (Core): parses `layout.openui` with OpenUILang, validates manifest and tree per family, derives defaults from `$name = default`, re-evaluates presses by element address. Shares the generated library spec with the renderer. | `Sources/DynamicWidgetCore/Runtime` |
| Script bridge | `ProgramScript`: one fresh JavaScriptCore context per run, `eval` and `Function` removed, 10 s timeout, host capabilities and `fetch` as async globals. | `Sources/DynamicWidgetScript` |
| Host | `WidgetHost`: install, refresh and perform. Ties runtime, script bridge, network policy and store together; reloads the Display kind after every perform. | `Sources/DynamicWidgetKit/WidgetHost.swift` |
| Renderer | `DynamicWidget` prepares per-family state; `DynamicWidgetView` draws a synchronous `OpenUISnapshot`, caches it by source, digest, family and entry time, and turns presses into `WidgetActionRequest`s. | `Sources/DynamicWidgetKit` |
| Intents | `ExecuteWidgetAction` (hidden from Shortcuts) and `WidgetInstancePicker` for the instance parameter. Linked to the extension only; the app disables App Intents metadata generation. | `Sources/DynamicWidgetKitIntents` |
| Containing app | Permissions checklist, App Group directions, library with gallery and document management, catalog browsing. Links `DynamicWidgetKit`. | `Examples/WidgetDemo/App` |
| Catalog server | Cloudflare Worker with D1 metadata and R2 bundles, a static website and a seed script. Read-only, no authentication. | `Server` |

**Dependency** — `Package.swift` depends on OpenUI from the `winston/widgetkit-simplify` branch of `winstondu/openui`, pinned in `Package.resolved` (commit `35e22c0…`). Core builds in Swift 6 language mode; the Apple-framework targets use Swift 5 mode with `StrictConcurrency` as warnings. Platforms are iOS 18 and macOS 15. The demo project targets iOS 18.0, iPhone only, and builds without an App Group (`DEMO_APP_GROUP` is empty by default).

## 3. Server and storage contract

**Endpoints (implemented)** — HTTPS only; `WidgetCatalog` refuses a non-HTTPS origin. The Worker accepts `GET` and `HEAD`; anything else is `405`. There is no authentication and no write endpoint.

| Request | Response |
|---|---|
| `GET /v1/programs?kit=6&limit=2&cursor=…` | `{ items, nextCursor, previousCursor, total }`. Each item: `programKey`, `revision`, `digest` (64 hex), `title`, `summary`, `permissions`, `network`, `families`, optional `refresh`, `kitVersion`. With `kit`, each program's newest revision for exactly that version; without it, the newest revision of every program (the website uses that). `limit` is 1–50, default 2. Cursors are unpadded base64 of `v1:<offset>`, validated strictly. `ETag` is the SHA-256 of the body; `If-None-Match` yields `304`. `Cache-Control: public, no-cache`. |
| `GET /v1/programs/{key}/revisions/{revision}` | The exact published bytes. `ETag` is the digest; `Cache-Control: public, max-age=31536000, immutable`. `404 Unknown revision.`; `503` if the R2 object is missing or fails its integrity check. |

**Bundle** — The published wire format. `WidgetCatalog.verify` requires the SHA-256 of the raw bytes to equal the listing's `digest`, the bytes to decode as `WidgetProgram`, and every manifest field to match the listing item.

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

`summary`, `permissions`, `network`, `families` and both `files` keys are required by the decoder; `refresh` is optional. Initial state comes only from `$name = default` declarations in the layout; there is no `stateSchema` or `state.json`. A legacy `libraryVersion` decodes as `kitVersion` and is then rejected by the runtime. Actions are identified by the element's address in the evaluated tree, not by statement names, so there is no `inc.action` key to agree on.

| Logical record | Where it lives and its rules |
|---|---|
| Catalog page | `CatalogBrowser` record in `records (account, key, value)`, key `catalog-kit6-<origin>`: history, pages with ETag and date (oldest evicted beyond 32), request token, error, transfers. A record from another kit version is never read. Evictable. |
| Transfer | `transfers[programKey]` inside the same record: id, started, item, failed. Active for 120 s unless failed. A second download of an active transfer returns without work. Not a separate table. |
| Program revision | `revisions (account, program_key, revision, digest, program, defaults)`. Immutable: a second install of a revision must carry the same digest, program and defaults or it conflicts, even after the document was removed. Rows are never deleted by `remove`. |
| Document | `documents (account, id, program_key, revision, pinned, title)`. `id` is a UUID. One non-pinned document per program key (`installation` unique index). Duplicates are `pinned = 1`, keep their revision and are never migrated. Durable. |
| Instance | `instances (account, document_id, instance_id, state, state_version, created_at, updated_at)`, `ON DELETE CASCADE`. Instance `''` is the shared state. A per-widget copy is stored on its first save; until then it reads as the current revision's defaults. |
| Console session | Not a table. It is the cursor history and request token in the catalog record above. |

**Install and update** — `WidgetHost.install(program, digest:)` validates the manifest (kit version 6, revision > 0, unique families, identifier permissions, lowercase hostnames, size limits), parses and renders the defaults in every family, rejects any permission the host does not provide and any script function `actions.js` does not define (listed with a 2 s timeout), then calls `store.install` in one `BEGIN IMMEDIATE` transaction: a newer installed revision conflicts, the same revision is a no-op, an older one migrates **every** instance by merging saved values over the new defaults and re-validating (a saved key the new layout no longer declares fails the install and rolls everything back), and a new program inserts a document with its defaults. The digest is stored and compared, not recomputed; integrity is `WidgetCatalog`'s job. A document never moves to a lower revision.

**Network execution** — All catalog traffic runs inside `BrowseIntent.perform` or `DownloadIntent.perform` on an ephemeral `URLSession` with 6 s request and 8 s resource timeouts; bundles are capped at 256 KiB. There is no background `URLSession`, no transfer recovery after the intent returns, and no queued download. The 120 s transfer window plus Console's `.after(120 s)` policy while a transfer is pending covers an intent that was killed mid-download: its row returns to **Download** or **Retry**. Keep this in mind before adding larger programs. [Apple networking guidance](https://developer.apple.com/documentation/widgetkit/making-network-requests-in-a-widget-extension)

**Publishing** — `Server/scripts/seed.mjs` assembles each `Examples/Programs/<key>/` directory (name must equal `programKey`, `kitVersion` ≥ 1, no legacy keys) into pretty-printed JSON, writes `.wrangler/bundles/<key>/<revision>/<digest>.json`, uploads the bytes to R2 under that key, and emits an upsert whose `ON CONFLICT (program_key, revision, digest)` makes a re-run safe while a changed digest for a published revision violates the primary key. Current revisions: Counter 6, Travel 5, Subway 9, all kit version 6. Sort order is travel, subway, counter.

## 4. Native selection and refresh

1. Console uses `StaticConfiguration`; Display uses `AppIntentConfiguration`. On iOS 27 and later the intent is `SelectWidgetIntent: WidgetConfigurationIntent` with `@Parameter(title: "Widget") var widget: WidgetEntity?` and `@Parameter(title: "Widget Instance") var instance: WidgetInstanceEntity?`; its `parameterSummary` shows the instance row only when it has a value. Earlier systems use `SelectDocumentIntent` with a `String` parameter. Nothing defaults to the first installed document.
2. `WidgetQuery: EntityQuery` reads the store for `suggestedEntities()` and `entities(for:)` and returns ids and titles only. `WidgetInstanceQuery` depends on the widget parameter through `@IntentParameterDependency` and offers **Shared**, each existing instance (“Counter 1”, “Counter 2”) and **New**; `defaultResult()` is a fresh **New** instance with per-widget state and nil without it, which hides the row. Full source and state stay in the store.
3. Display applies `.promptsForUserConfiguration()`. Apple describes the timing as “automatically presented after the widget is added.” [Apple placement prompt](https://developer.apple.com/documentation/swiftui/widgetconfiguration/promptsforuserconfiguration())
4. `DisplayProvider.timeline(for:in:)` resolves the document address (`widget.id` plus `#instance`), calls `host.refresh(documentID:)` (a no-op without a `refresh` function or within 5 minutes of the last save), then reads program and state together. Programs with `refresh` get five entries one minute apart and `.after(+300 s)`; others get one entry with `.never`. `context.displaySize` travels in the entry to `DynamicWidgetView`. The placeholder is a hard-coded Counter mock; the gallery snapshot never refreshes.
5. A refresh error leaves the document rendered and shows the message as a bottom overlay.

**First-tap verification is still a release decision.** The implemented unconfigured surface is text with no `widgetURL`, `Link` or `Button`, so what a tap does is whatever the system does. The repository has no recording of a newly added Display, a dismissed prompt, or a later unconfigured tap. Record the number of taps on the minimum and latest supported systems and ship one-tap claims only where reproduced. If direct tap cannot be reproduced, the supported path is the placement prompt plus “Touch and hold → Edit Widget → Choose”, which is the text already shown. Do not implement a global “last chosen widget” preference.

| Event | Refresh behavior |
|---|---|
| Console button completes | `BrowseIntent` reloads the Console kind after `navigate`. `DownloadIntent` reloads both kinds in a `defer`. The record is committed before either reload. |
| Display button completes | `WidgetHost.perform` reloads the Display kind in a `defer`, so the reload also follows a refused press. The interacted copy is reloaded by WidgetKit regardless. |
| App edits a document, downloads or navigates | `Demo.reload()` reloads both kinds after the store write. The in-app gallery routes taps through `host.perform`, which reloads Display. |
| Refresh program is due | The Display provider runs it on timeline construction; `refresh` itself never reloads, so no loop forms. |

Apple says “Interactions with a toggle or button always guarantee a timeline reload.” [Widget interactivity](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities) The system controls timing. On the iOS 27 simulator the README records Counter reset and Subway refresh sometimes saving while the tile kept the previous frame; track that as a redraw issue even when the intent replay test passes. A timeline refresh does not rewrite the native selection or the selected row's label. [WidgetCenter](https://developer.apple.com/documentation/widgetkit/widgetcenter)

## 5. OpenUI integration and WidgetKit button translation

**Dependency choice (made)** — The kit does not use the upstream `OpenUIView` runtime in the extension. It depends on a fork, `winstondu/openui` branch `winston/widgetkit-simplify`, which adds a headless `OpenUILang` evaluator that assigns element addresses, serializable `PressRequest` values, and `OpenUI`'s synchronous `OpenUISnapshot` / `OpenUISnapshotView` renderer. Upgrading means moving the branch pin, running `swift test`, and re-recording the Home Screen checks. The branch is not a tagged release; treat the pin in `Package.resolved` as the contract.

**Main app** — The demo previews installed programs with the same `DynamicWidgetView(widget:family:)` the extension uses, adding the 16 pt WidgetKit margin and the root or theme canvas background, and handles taps with `.widgetActionHandler(.perform { try? await host.perform($0) })`. It does not link `OpenUIApp` or `OpenUIIntelligentUIApp`; those are for live streaming UI, which widgets do not need.

**Widget extension** — The renderer works on a complete, non-streaming document. `DynamicWidget(document:now:)` validates each declared family and prepares an evaluation state with `$family` and `$now` (Unix milliseconds) injected. `DynamicWidgetView` builds one `OpenUISnapshot` from `KitLibrary.library`, the layout source and sorted-keys JSON state, caches it by source, state digest, family and entry time, disables text selection so WidgetKit can archive labels, applies `.contentTransition(.numericText())` so values animate between entries, and marks the view `.privacySensitive` when the program declares any permission. No regular expressions touch the source.

### Required adapter behavior (as implemented)

| OpenUI construct | Widget implementation |
|---|---|
| `Widget`, `Col`, `Row`, `Box`, `Card`, `Layers`, `Spacer`, `Divider`, `Title`, `Text`, `Caption`, `Label`, `Badge`, `Icon`, `Chart`, `Time`, `Progress` | `KitLibrary` selects 19 Intelligent UI components and adds `Widget`, `Time`, `Progress` and `Layers`. `Widget` must be the root; its background becomes the container background and its fifth argument fixes the scheme. `Progress` is a capsule with an invertible sub-pixel scale at zero so WidgetKit animates to and from empty. |
| Variable declaration `$key = default` | The declaration is the only default. Saved values are merged over defaults on every render; numbers, booleans, strings, arrays, objects and null are preserved distinctly. Declaring `$family` or `$now` with a value is rejected. |
| `Button`, `IconButton`, `Pressable` with an action | Rendered through `WidgetActionHandler`: in the extension `.intent { ExecuteWidgetAction($0) }` produces `Button(intent:)`; in the app `.perform` runs the host directly; with no handler the control keeps its style but `allowsHitTesting(false)`. Every button carries its label. |
| `Checkbox`, `RadioGroup`, `SegmentedControl` bound to declared state | A `.write` press. The host writes the decoded value; a stale toggle whose shown value is already out of date flips the current value instead, so two quick taps from one frame toggle twice. |
| `@Set`, `@Reset`, `@Execute("fn", args?)`, ordered `Action([...])` | Executed locally against the newest state. Later steps see earlier mutations. `@Set` and `@Reset` must precede any `@Execute` or the program does not install. One compare-and-swap save at the end commits all steps or none. A script result replaces the state wholesale: omitted keys revert to defaults, undeclared keys fail. |
| Inline links, `@OpenUrl`, `@ToAssistant`, queries, mutations, forms, scrolling, `@Now`, `@Today`, `@Random`, `@Pick`, `@Shuffle` | Rejected at validation or omitted from the library. Console and app networking is app-owned; program networking goes only through script `fetch`. |

**Why an adapter is needed** — A SwiftUI closure cannot survive the gap between snapshot creation and a Home Screen tap, so the renderer emits a serializable press. `WidgetActionRequest` carries the encoded OpenUI press (including the element address), `documentID`, `revision`, `family`, `now` (entry time in milliseconds) and `stateDigest`. `ExecuteWidgetAction` spreads those six values across its `@Parameter`s and rebuilds the request in a fresh process.

```swift
// Sources/DynamicWidgetKitIntents/ExecuteWidgetAction.swift
public struct ExecuteWidgetAction: AppIntent {
    public static let title: LocalizedStringResource = "Run widget action"
    public static let isDiscoverable = false

    @Parameter(title: "Document") public var documentID: String
    @Parameter(title: "Revision") public var revision: Int
    @Parameter(title: "Press") public var press: String
    @Parameter(title: "Family") public var family: String
    @Parameter(title: "Entry time") public var now: Double
    @Parameter(title: "State digest") public var stateDigest: String

    public func perform() async throws -> some IntentResult {
        guard let family = WidgetProgram.Family(rawValue: family) else { throw WidgetError.unknownAction }
        let request = WidgetActionRequest(documentID: documentID, revision: revision, press: press,
                                          family: family, now: now, stateDigest: stateDigest)
        try await WidgetHost.current().perform(request)
        return .result()
    }
}
```

1. On tap, `ExecuteWidgetAction.perform()` finds the host through `WidgetHost.current()`, which calls the factory the widget bundle registered at launch.
2. `WidgetHost.perform` defers a Display reload, decodes the press (a non-finite `now` or undecodable press is `unknownAction`), loads the document (`missingDocument` if gone) and refuses a revision mismatch with `conflict`. Executable source is never accepted in an intent parameter.
3. Core re-evaluates the layout at the request's entry time with the **current** saved state and finds the control by address. A missing or disabled control is `unknownAction`. A positional address (an `@Each` item) whose state digest changed is `conflict`. Fixed-address presses apply to the newest state, so two legitimate taps on one snapshot both count.
4. The steps run in memory, the result is validated against the declared keys and the 64 KiB limit, and one compare-and-swap `save` increments `state_version`. A lost race retries up to three attempts for built-in steps; a press that ran a script throws `conflict` instead so a script result never overwrites state saved while it awaited. An invalid action leaves the previous state intact.
5. The deferred reload re-renders from the next timeline entry. A revision change invalidates old presses; a state-only change does not.

One evaluator (`WidgetRuntime`) serves install validation, app previews and widget actions, and `ExampleProgramTests` asserts that Core resolves the same addresses the renderer emits for every control in the three examples. [Reactive state](https://www.openui.com/docs/openui-lang/reactive-state) · [Actions](https://www.openui.com/docs/openui-lang/actions)

### Scripts and capabilities

`@Execute` and `refresh` call `function name(ctx)` in a fresh JavaScriptCore context with `eval` and `Function` undefined and `console.log` a no-op. `ctx.state`, `ctx.args` and `ctx.now` (milliseconds) are supplied; the function may be async and either returns a new state object or mutates `ctx.state`. Each permission the manifest lists and the host provides is a global async function (the demo registers `location`, returning latitude, longitude and accuracy from CoreLocation with a 5 s deadline and a 15-minute fallback fix). `fetch` is always defined and sends only body-less HTTPS GET requests to an exact host in `network`, on port 443, without credentials, cookies, redirects or a foreign `Host` header; responses are capped at 512 KiB and 8 s. A run times out after 10 s and is abandoned, not killed. Capability rejections reach the script as errors with `code === "denied"`, which Subway uses to show its **Location off** state.

## 6. Reliability and release boundaries

- **Untrusted input.** Programs are declarative data plus JavaScript in a hardened context. Limits are fixed in `WidgetProgram.Limit`: layout 32 KiB, `actions.js` 128 KiB, encoded state 64 KiB, encoded bundle 256 KiB. The runtime rejects unknown kit versions, non-identifier permissions, malformed hosts, undeclared bindings, unsupported steps, inline links, queries and mutations, and a `Time` outside the representable range. Server-specified network destinations are limited to the manifest's `network` list and HTTPS GET. Note that the bundle limit is checked on the re-encoded program and the catalog separately caps the downloaded bytes at 256 KiB.
- **Distribution review.** Check the shipped language, the JavaScript bridge and the catalog against [App Review Guidelines §2.5.2 and §4.7](https://developer.apple.com/app-store/review/guidelines/) before broadening capabilities. Downloaded JavaScript runs in JavaScriptCore with no access beyond declared capabilities and `fetch`; document that boundary, the limits above and the three example programs. This review has not been recorded in the repository.
- **Consistency.** App and extension are separate processes on one WAL database. Every write is `BEGIN IMMEDIATE`; saves are compare-and-swap on `state_version` and revision; the catalog record is updated inside a transaction. Tests cover eight concurrent first opens and eight concurrent saves across connections. Documents survive page-cache eviction, relaunch and interrupted updates because installs roll back on any failure, including a throwing migration.
- **Privacy.** Everything is scoped to the fixed account `"local"`; `WidgetStore.clearAccount()` removes that account's documents, instances, revisions and records in one transaction, and callers must reload both kinds afterwards. Programs with permissions render `.privacySensitive`, and Display paints them on black. Subway resolves the nearest station on device and sends only the station id to `realtimerail.nyc`; `DemoTests` asserts the coordinates appear in neither the URL nor the saved state. There is no sign-out or account switching to test.
- **Usability.** The README's regression checks cover small, medium and large in light and dark, first-frame readability without clipping or placeholder artifacts, VoiceOver labels on every control, and animated transitions for Counter digits, Travel checkmarks and progress, and Subway ETAs. Failure states are concise and carry a recovery action (Retry, Refresh, Edit Widget).
- **Known gaps.** No background transfers; a download killed mid-flight shows Retry after 120 s. No recovery of a removed document other than reselecting. Removing a declared state key in a new revision fails the upgrade for existing installs. `WidgetHost.current()` rebuilds the host (and opens a store) on each call. The demo signs without an App Group, so by default Console downloads reach Display but the app cannot see them.

## 7. Implementation order and acceptance

| Phase | Status | Evidence in the repository |
|---|---|---|
| 0 · Prove the uncertain paths | Done, with one exception | Renderer choice is settled (synchronous `OpenUISnapshotView` on the fork). A cold-start Counter renders and executes through a real `Button(intent:)` (`DemoTests.testIntentReplayUsesTheInstalledProgram`, README recordings on the iOS 26.5 simulator). **First-tap behavior of the unconfigured surface is not recorded.** |
| 1 · Local vertical slice | Done | Two kinds in `Bundle.swift`, shared `Widgets-v2.sqlite`, native picker with entity and instance queries, independent timelines, `Demo.reload()` after app edits. |
| 2 · Remote delivery | Done | Cloudflare Worker with D1 and R2, kit-filtered paging, ETags, digest and manifest verification, atomic install, three published programs. Background recovery was replaced by bounded in-intent downloads with a 120 s transfer window. |
| 3 · Dynamic interaction | Done | Address-based press replay, durable `WidgetActionRequest`, hydration over defaults, ordered steps with script-last enforcement, revision conflicts, instance migration on update, app preview through the same host. Per-widget state landed in the latest merge. |
| 4 · Release qualification | Open | README regression checks and recordings exist for the simulator. Still needed: device runs on iOS 18 and the latest system, the first-tap recording, the iOS 27 redraw issue, a performance measurement of cold render and script runs, and the distribution review. |

### Acceptance matrix

| Test | Passing result | Coverage today |
|---|---|---|
| Fresh install, empty account | Console shows **Load catalog** and loads page one. Display reads “Download in Console, then choose here.” | Manual (README “Default build”) |
| Page two, duplicate Download taps, late page-one response | One installation; the second tap finds an active transfer and returns. The page stays on the latest requested cursor because older responses are dropped by the request token. | Logic in `CatalogBrowser`; manual on device |
| Offline, timed-out or interrupted transfer | Cached pages and installed widgets keep working; the row shows **Offline · Retry** or **Retry**; no partial picker entry because install is one transaction. | `StoreTests.throwingMigrationRollsBack`; manual |
| Malformed, oversized or unsupported program | `WidgetCatalog.verify` or `WidgetHost.install` rejects it; prior revision and state retained. Console shows “Update the app to use this widget.” or “Couldn’t verify this download.” | `CatalogTests`, `HostTests`, `RuntimeTests` |
| Two Display copies, different documents | Independent selection and content persist through process death and relaunch. | Manual (README “Per-widget state”) |
| Same document selected twice | Both on **Shared**: a tap updates shared state and both copies converge after reload. Each on **New**: they count independently. | `StoreTests` instance tests, `HostTests` per-widget copies; manual |
| Counter at 0, two quick taps | Stored value is 2 even when both taps used the same snapshot; the next timeline shows 2 offline. | `HostTests.concurrentBuiltInTapsBothCount`, `twoQuickTapsFromOneFrameUseCurrentStateAndTheEntryTime`, `DemoTests` replay |
| Stale button after a program update | The old press carries the old revision and is refused with `conflict`; the widget reloads. | `HostTests.staleRevisionIsAConflict` |
| Reset, ordered actions and failure halfway through | `@Reset` restores layout defaults, steps run in order, a thrown step saves nothing. | `RuntimeTests.stepsAndScriptsRunInOrder`, `setAndResetAndRepeatedTapsOnAFixedSlot`, `invalidScriptResultsAreRejected` |
| Catalog upgrade keeps state | Counter, Travel and Subway upgraded from an older revision keep document id, compatible state and instances. | `DemoTests.testExampleUpgradesKeepInstalledState`, `StoreTests.upgradeMigratesEveryInstanceAndStaleSavesConflict` |
| Rename, duplicate, remove | Key preserved on rename; duplicate is a pinned copy; removal prompts reselection on the affected Display. No stale native title determines rendering. | `StoreTests.renameAndImmutableRevisions`; manual |
| Native first-tap behavior | Document the measured path on each supported system. Ship one-tap claims only where reproduced. | **Not yet recorded** |
| Script boundaries | `fetch` refuses http, other hosts, port 8443, credentials, POST, bodies and foreign `Host`; `eval` and `Function` are undefined; runs and never-settling capabilities time out. | `HostTests`, `ScriptTests` |

**Handoff status** — Architecture, storage, server contract, action replay and per-widget state are implemented and tested. Device behavior on the minimum and latest systems, the first-tap path, the iOS 27 redraw issue, performance figures and the distribution review remain open. Start release qualification from the README's regression checks and this matrix.

### References

[README](../README.md) · [Server README](../Server/README.md) · [Widget authoring skill](../.agents/skills/creating-dynamic-widgets/SKILL.md) · [OpenUI fork](https://github.com/winstondu/openui/tree/winston/widgetkit-simplify) · [WidgetBundle](https://developer.apple.com/documentation/swiftui/widgetbundle) · [Configurable widgets](https://developer.apple.com/documentation/widgetkit/making-a-configurable-widget) · [App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups) · [Timeline refresh policies](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date)

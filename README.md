# DynamicWidgetKit

Build interactive WidgetKit displays from downloaded OpenUI documents. The example includes an iPhone app, a Console for browsing the catalog and a configurable Display for each Home Screen placement.

[Browse the catalog](https://dynamicwidgetkit.winstondu.com) · [REST API](https://dynamicwidgetkit.winstondu.com/v1/programs?limit=2) · [Program sources](Programs)

## Try it

Use Xcode 27 with Swift 6.4 and an iOS 18+ simulator. Open `Example/WidgetDemo.xcodeproj`, select the **WidgetDemo** scheme and run. The project references the package in this checkout. For a device, select your development team and provision both bundle IDs with the same App Group. If using a different identifier, update `Example/Group.entitlements` and `Demo.group` together.

1. In the app, grant location for NYC subway or continue without it. The checklist button in the library reopens permissions.
2. Download a program in the app or add **Console** to the Home Screen and tap **Load catalog**. Both use the same two-item pages. Counter is on page two.
3. Add **Display**. In the configuration card, tap **Widget** and choose a download. If the card is closed, touch and hold Display and select **Edit Widget**. Each placement keeps its own selection.
4. Tap **Add one** to advance Counter from 41. Two placements selecting that document share every change. Swipe an installed row in the app to rename, remove or duplicate it. Choose the duplicate for an independent count.
5. Try Travel checklist in a medium or large Display. Check items, then tap **Clear**. App previews hold edits until **Save**. Saving a preview based on an older state version asks you to reopen it.
6. Set a simulated location near Times Square (40.7553, -73.9867) and refresh NYC subway. Permit widget location access when iOS asks. With one extension, the system may ask on placement of either widget.

The app uses a local account for the public catalog. Nearest-station lookup uses bundled [MTA station data](https://data.ny.gov/d/39hk-dx4f). The station ID goes to [Realtime Rail](https://realtimerail.nyc) for MTA arrivals. Coordinates stay on device. Beyond 25 miles from a station the board switches to vacation mode. WidgetKit schedules the actual update time for five-minute refresh requests.

## Use in another app

Add this repository as a local or remote Swift package. Link **DynamicWidgetKit** to the app and extension and **DynamicWidgetPreview** to the app. The core links SQLite and the official OpenUILang 1.3.0 parser. The preview product adds the OpenUI SwiftUI renderer and macro dependency.

- Open a `WidgetStore(url:account:)` at the same App Group file URL in each process. Resolve the account locally. Call `WidgetHost.register` in the app and WidgetBundle initializers. See [Services](Example/Shared/Services.swift) and [Bundle](Example/Widgets/Bundle.swift).
- Compile the [example intents and entity query](Example/Shared/WidgetIntents.swift) into both targets. Xcode merges the static package’s `ExecuteWidgetAction` metadata into each bundle. Explicitly including `DynamicWidgetIntents.self` in the host’s `AppIntentsPackage` makes iOS 26.5 look for a dynamic import and reject the entire intent catalog.
- Display uses an optional `WidgetEntity` on iOS 27+. On iOS 26.5 the editor saved the entity but the timeline received nil. Earlier than iOS 27 the native picker uses the same query and passes the document ID as a string with a display title. If a placement retains an old configuration intent after an upgrade, remove and re-add Display.
- Use `WidgetCatalog` with a fixed HTTPS origin. A page supplies a SHA-256 digest for each immutable revision. Verified downloads install with their defaults in one SQLite transaction. A timed-out download can continue via `WidgetTransfers`. Each process needs a distinct background session identifier and an event handler.
- Store only the document ID in the configuration entity. Build a `WidgetFace(document:)` in the timeline provider and pass it to `WidgetFaceView(face:date:)`. A tap sends the document ID, revision and action key to `ExecuteWidgetAction`. The interpreter rechecks availability against current state inside a write transaction. A revision change rejects earlier buttons.
- Reload affected kinds after writes or account switches. `clearAccount()` deletes the scoped library, revisions and cached pages. Removing an installation and downloading it again creates a new document ID.

## Program contract

Each UTF-8 JSON bundle has a program key, integer revision, metadata, supported families, permissions, versions, state schema and OpenUI source. See [Counter](Programs/counter.json) for a minimal example.

```text
$count = 41
value = Metric("Count", $count)
inc = Button("Add one", @Set($count, $count + 1))
reset = Button("Reset", @Reset($count))
root = Stack([value, inc, reset])
```

The allowlist includes Stack, Text, Metric, Progress, If, named Button and the Subway and Refresh components. State supports exact integers, strings, booleans and null. Expressions include addition, string concatenation, negation and conditional selection. Ordered Action lists execute Set and Reset against the results of earlier steps. Refresh invokes the host's location capability. Programs cannot supply network destinations.

OpenUILang's public AST hides expressions needed to replay a tap after process death. The package validates the bounded grammar and checks the official parser's result. It renders a synchronous native tree in the extension. The app uses OpenUIView with isolated OpenUIState. Limits include 64 KiB per download, 32 KiB of source, 96 expanded components, 16 steps per action and 16 KiB of encoded state.

## Verification

Run `swift test` at the root. Use **Product → Test** in the example for app-hosted App Intent replay, App Group and station tests. Regenerate the checked-in project after changing file membership with `xcodegen generate --spec Example/project.yml`.

On the iOS 26.5 simulator a new medium Display opened configuration automatically. After dismissal, tapping the unconfigured surface opened the app. On the iOS 27 simulator we used **Edit Widget** after placement. Both simulators ran **Add one** with the app terminated and showed the updated value on a cold launch.

Before device distribution, verify the placement prompt, dismissal and subsequent taps on hardware. Check locked-device redaction, timeline budgets, tinted appearance and VoiceOver on the supported OS range. Review the shipped capabilities against [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/).

See [Server](Server) for Cloudflare deployment.

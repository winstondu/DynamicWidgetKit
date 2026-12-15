# DynamicWidgetKit

DynamicWidgetKit renders downloaded OpenUI layouts as native WidgetKit content.
The Swift package is program-agnostic: it contains the OpenUILang runtime,
state storage, a compact SwiftUI renderer, and the `OpenUIExecute` JavaScript
action extension. Example programs and the demo app live outside the package.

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
Worker in [Server](Server). It lists programs at `GET /v1/programs` and serves
each immutable bundle at `/v1/programs/{programKey}/revisions/{revision}`.
`WidgetCatalog` checks each download's digest before installing it.

The bundles are built from the sources in [Examples/Programs](Examples/Programs)
when the catalog is published, so a change to a program shows up in the demo
only after the catalog is republished with a new revision. `WidgetCatalog`
accepts only HTTPS origins. To test against your own catalog, deploy the Worker
(see [Server](Server)) and point `Demo.origin` at its HTTPS URL.

## Use the package

Add this repository as a local or remote Swift package and link **DynamicWidgetKit**
to the app and widget extension. Link **DynamicWidgetKitIntents** to the widget
extension only, so `ExecuteWidgetAction` runs there. Link **OpenUIExecute** only when a host or
test needs its JavaScript APIs directly. The package uses OpenUILang 1.3.0 for
parsing and evaluation, JavaScriptCore for `@Execute`, and SQLite for
installation and state. It does not depend on the example programs or the
OpenUI SwiftUI renderer.

- Open a `WidgetStore` at the same App Group file URL in each process. Register
  a `WidgetHost` in the app and widget bundle initializers. The host injects
  location access; Core Location remains in the demo app.
- Use `WidgetCatalog` with a fixed HTTPS origin to browse and install
  digest-verified bundles. Keep the account identifier local to your app.
- Resolve a configured document in the timeline and create a
  `DynamicWidget(document:)`. Render it with `DynamicWidgetView(widget:date:)`
  and apply `.executesWidgetActionsInExtension()` so buttons run
  `ExecuteWidgetAction` against the current installed revision. Without an
  action handler, buttons render as inert labels. In-app previews can instead use
  `.widgetActionHandler(.perform { try? await WidgetHost.perform($0) })`.
- Reload the affected WidgetKit kind after changing documents or switching
  accounts. `clearAccount()` removes the account's documents, revisions, and
  cached catalog pages.

## Download format

Each program is an immutable version-2 JSON bundle. Its manifest includes
`programKey`, `revision`, `title`, `summary`, `permissions`, `network`,
`families`, `libraryVersion: 2`, and `languageVersion: "1.3"`. The bundle
contains three files:

```json
{
  "programKey": "counter",
  "revision": 3,
  "files": {
    "layout.openui": "$count = 0\n...",
    "actions.js": "",
    "state.json": { "count": 0 }
  }
}
```

The source files are under `Examples/Programs/<key>/`. The layout is parsed
and evaluated by OpenUILang. `$family` (`small`, `medium`, or `large`) and
`$now` (the timeline entry's Unix timestamp) are injected read-only variables.
State keys are stored without the `$` prefix. The generic component library
includes `Widget`, `Stack`, `Text`, `Metric`, `Progress`, `Badge`, `Countdown`,
`Icon`, `Button`, `Spacer`, and `Divider`.

Buttons must be named layout statements, and their statement IDs identify
actions. `@Set` and `@Reset` are evaluated by OpenUILang. `@Execute(function,
args)` invokes a top-level function from `actions.js` with `ctx.state`,
`ctx.args`, `ctx.now`, and asynchronous host capabilities. Every invocation
uses a fresh JavaScript context. Host fetches are restricted to HTTPS GET
requests to exact manifest-listed hosts; location is available only to
programs declaring the `location` permission. Fetched source is never
evaluated as code.

Install validation limits layout source to 32 KiB, actions to 128 KiB, state
to 64 KiB, and the complete bundle to 256 KiB. Network responses are limited
to 512 KiB. Unsupported actions, undeclared state, invalid component values,
or a layout/evaluation error are rejected; render failures show a designed
error card rather than a blank widget.

## Development

Run package checks with `swift build && swift test`. Run the catalog tests with
`npm --prefix Server test`. The Xcode project is generated from
`Examples/WidgetDemo/project.yml` with XcodeGen:

```sh
xcodegen generate --spec Examples/WidgetDemo/project.yml
```

The package targets use explicit source paths and do not include `Examples` or
`Server`. See [Server](Server) for local catalog development and release
publishing instructions.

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
and run. The project references the package in this checkout. For a device,
select your development team and provision both bundle identifiers with the
same App Group; update `Examples/WidgetDemo/Group.entitlements` and the
`Demo.group` value together if needed.

The app keeps the permissions checklist on its first screen. Download Counter,
Travel, or Subway from the catalog, then browse the installed widget gallery at
small, medium, and large widget sizes. Add **Display** to the Home Screen and
select an installed program in its configuration.

## Use the package

Add this repository as a local or remote Swift package and link **DynamicWidgetKit**
to the app and widget extension. Link **OpenUIExecute** only when a host or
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
  `DynamicWidget(document:)`. Render it with `DynamicWidgetView(widget:date:)`.
  Buttons run `ExecuteWidgetAction` against the current installed revision.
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
  "revision": 2,
  "files": {
    "layout.openui": "$count = 41\n...",
    "actions.js": "",
    "state.json": { "count": 41 }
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

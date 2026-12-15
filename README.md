# DynamicWidgetKit

![Version: unreleased](https://img.shields.io/badge/version-unreleased-lightgrey)
![Platforms: iOS 18+ and macOS 15+](https://img.shields.io/badge/platform-iOS%2018%2B%20%7C%20macOS%2015%2B-blue)
![Swift tools: 6.4](https://img.shields.io/badge/Swift%20tools-6.4-orange)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

Build interactive Home Screen widgets from downloadable [OpenUI](https://github.com/thesysdev/openui) programs. DynamicWidgetKit renders layouts with native SwiftUI and WidgetKit, so you can publish new layouts and actions through a catalog without rebuilding the host app for every program update.

[Browse the catalog](https://dynamicwidgetkit.winstondu.com) · [Example programs](Examples/Programs) · [WidgetDemo app](Examples/WidgetDemo)

## Demo

[![Travel checklist on the iPhone Home Screen in small, medium, and large sizes](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/travel-sizes.jpg?v=8f4fcb5)](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/display-sizes.mp4?v=8f4fcb5)

Small, medium, and large Display widgets, left to right. [Watch the size showcase](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/display-sizes.mp4?v=8f4fcb5) or see the [Counter](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/counter-sizes.jpg?v=8f4fcb5) and [NYC Subway](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/subway-sizes.jpg?v=8f4fcb5) size comparisons.

| Console: browse and download | Travel: check items and clear |
| --- | --- |
| [<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/console.jpg?v=8f4fcb5" alt="Console widget showing catalog downloads and permission labels" width="230">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/console.mp4?v=8f4fcb5) | [<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/travel.jpg?v=8f4fcb5" alt="Travel checklist with Passport and Wallet checked" width="230">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/travel.mp4?v=8f4fcb5) |
| [Watch Console page through the catalog and download the examples](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/console.mp4?v=8f4fcb5) | [Watch Passport and Wallet toggle, then Clear reset the list](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/travel.mp4?v=8f4fcb5) |
| **Counter: add and reset** | **NYC Subway: refresh arrivals** |
| [<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/counter.jpg?v=8f4fcb5" alt="Counter at two with Add one and Reset buttons" width="230">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/counter.mp4?v=8f4fcb5) | [<img src="https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/subway.jpg?v=8f4fcb5" alt="Nearby NYC Subway widget showing Kingston-Throop Avs and arrivals" width="230">](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/subway.mp4?v=8f4fcb5) |
| [Watch the count go from 0 to 1 to 2, then reset](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/counter.mp4?v=8f4fcb5) | [Watch Refresh load live arrivals for Kingston–Throop Avs in Brooklyn](https://assets.winstondu.com/readme-assets/dynamicwidgetkit/8f4fcb5/subway.mp4?v=8f4fcb5) |

Recorded on an iOS 26.5 simulator using [WidgetDemo 1.0 at `8f4fcb5`](https://github.com/winstondu/DynamicWidgetKit/tree/8f4fcb5), with Travel rev 2, Counter rev 3, and Subway rev 3. The Subway layout in these recordings predates rev 4 in this repository.

## Features

- **Native rendering:** small, medium, and large widgets with SwiftUI components, including buttons, progress bars, and countdowns.
- **Interactive, persistent state:** OpenUI set/reset actions and optional JavaScript actions, with per-account SQLite storage.
- **Remote catalogs:** install digest-verified, revisioned programs from a fixed HTTPS origin.
- **Host-controlled capabilities:** program fetches are limited to HTTPS GET requests to manifest-listed hosts. Location is available only to programs that declare it and through a provider supplied by the host.
- **Separate action routing:** Home Screen actions run in the widget extension. The host app can supply a different handler for gallery previews.

## Installation

In Xcode, choose **File → Add Package Dependencies** and enter `https://github.com/winstondu/DynamicWidgetKit.git`. There is no tagged library release yet; use a revision rather than a semantic version. For `Package.swift`:

```swift
.package(
    url: "https://github.com/winstondu/DynamicWidgetKit.git",
    revision: "50e8680cb360474da00ba79130754cc399215eb8"
)
```

Link **DynamicWidgetKit** to the app and widget extension, and **DynamicWidgetKitIntents** to the widget extension only. Link **OpenUIExecute** only if you use its JavaScript APIs directly.

## Quick start

### Try WidgetDemo

1. Open `Examples/WidgetDemo/WidgetDemo.xcodeproj` in Xcode 27, select the **WidgetDemo** scheme, and run on an iOS simulator.
2. Complete the permissions checklist. Allow location if you want to try nearby subway arrivals.
3. Add the **Console** widget to the Home Screen. Page through the catalog and download a program.
4. Add the **Display** widget. Touch and hold it, then choose **Edit Widget → Widget** and select the downloaded program. If an existing Display does not pick up the selection on iOS 26.5, remove it and add a fresh one.

`DEMO_APP_GROUP` is empty by default. Console and Display share the extension's library, but the app cannot see that library. For the in-app catalog and preview gallery, enable **App Groups** on both **WidgetDemo** and **WidgetExtension**, then set `DEMO_APP_GROUP` to the shared identifier. Set it in [`project.yml`](Examples/WidgetDemo/project.yml) too if you regenerate the project.

### Integrate into your app

1. Open a `WidgetStore` at the same App Group file URL in both processes. Register a `WidgetHost` in the app and widget bundle initializers.
2. Browse and install programs with `WidgetCatalog`. Resolve the selected document in your timeline provider, then create a `DynamicWidget(document:)`.
3. Render the widget and attach the extension action handler:

   ```swift
   DynamicWidgetView(widget: widget, date: entry.date)
       .executesWidgetActionsInExtension()
   ```

   Without an action handler, buttons are inert. For in-app previews, use `.widgetActionHandler(.perform { try? await WidgetHost.perform($0) })` instead.
4. Reload the affected WidgetKit kind after changing documents or switching accounts. Use `clearAccount()` to remove that account's installed documents, revisions, and cached catalog pages.

## Example widgets

| Program | What it demonstrates |
| --- | --- |
| [Travel checklist](Examples/Programs/travel) | Toggle packing items, show progress, and clear the list. No network or location needed. |
| [Counter](Examples/Programs/counter) | Increment and reset a persisted count. Works offline after download. |
| [NYC Subway](Examples/Programs/subway) | Find a nearby station with location and refresh live train arrivals. |

## Architecture

The host downloads programs through `WidgetCatalog` and stores installed revisions and state in `WidgetStore`. `DynamicWidgetView` evaluates OpenUI with the widget family and timeline date, then renders the resulting components as SwiftUI views. App Intents route Home Screen taps to `ExecuteWidgetAction` in the extension; `OpenUIExecute` uses a fresh JavaScriptCore context for each `@Execute` action.

Each program is an immutable version-2 JSON bundle containing a manifest plus three files: `layout.openui`, `actions.js`, and `state.json`. Named button statements identify actions. Layouts can use `$family` (`small`, `medium`, or `large`) and `$now` (the timeline entry's Unix timestamp). Fetched responses are never evaluated as code.

## Server and catalog

The [catalog backend](Server) runs on Cloudflare Workers, with D1 for catalog metadata and R2 for immutable program bundles. The [live API](https://dynamicwidgetkit.winstondu.com/v1/programs?limit=2) lists programs at `GET /v1/programs` and serves bundles at `GET /v1/programs/{programKey}/revisions/{revision}`.

WidgetDemo downloads the examples at runtime; it does not bundle them. To use your own catalog, follow the [server setup guide](Server/README.md) and change `Demo.origin` in [`Services.swift`](Examples/WidgetDemo/Shared/Services.swift) to your HTTPS origin. Program source changes reach installed demos only after a new revision is published and downloaded.

## Requirements and development

- Xcode 27 with Swift 6.4. The package declares iOS 18+ and macOS 15+; the Home Screen example is an iOS app.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) if regenerating the demo Xcode project.
- Node.js 22.13+ for local catalog development and tests.

```sh
swift test
npm --prefix Server ci
npm --prefix Server test
xcodegen generate --spec Examples/WidgetDemo/project.yml
```

## Special Thanks

- [OpenUI](https://github.com/thesysdev/openui) for the OpenUILang parser and evaluator.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) for generating the demo project.
- [Realtime Rail NYC](https://realtimerail.nyc/) for the live NYC Subway arrivals API.

## License

[MIT](LICENSE).

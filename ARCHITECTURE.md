# Where the code of each feature lives

You opened the repo to change one thing: the lock screen, the start near a station, a train time.
This map shows which folder holds that code, which types to open first, and what must stay true there.
It tells you where to look, not how to do a task: the guides that it links hold the steps.
Reading it takes about ten minutes.

## The parts of the repo

Each part has its own folder, and the root holds only the files of the whole repo.

| Folder | What it holds | Start with |
|---|---|---|
| `ios/` | The iPhone app, its Live Activity, the `TROMECore` package and their tests, with their build settings (`Config/`), scripts and checks (`checks/`, one file for each check of `make check`), and the note of each change that a rider will notice (`changes/`) | [ios/README.md](ios/README.md) |
| `server/` | The server between the Release app and PRIM, the train data service: a Cloudflare Worker, in TypeScript | [server/README.md](server/README.md) |
| `contracts/` | The files that the app and the server both test against: the recorded PRIM answers, the examples of the server API, the content of the Live Activity, and what each build in the field sends and reads | [server/README.md](server/README.md#find-your-way-in-the-code) |
| `docs/` | The docs site | [docs/README.md](docs/README.md) |
| `video/` | The source of the film of the app | [video/README.md](video/README.md) |
| `.claude/` | The rules of Claude Code by topic, which also state the rules of the code, and the hook that brings each rule to the work that needs it | [CONTRIBUTING.md](CONTRIBUTING.md) |
| `.github/` | The workflows (the checks, the docs site, the release, the deploy of the server) and the templates of issues and pull requests | The workflow files |

The root `Makefile` runs each command in the folder of its part and holds no build logic.
`make check` runs the checks of the app, and those of each other part that your change touches.
`.nvmrc` pins Node 24 for `docs/`, `server/` and `video/`.

## One path, from a train to the lock screen

The rest of this page names types, so here is the path that a train time follows through the app.

1. Core Location gives positions to `LocationService`.
2. PRIM, or the server of the app, gives trains to `NextTrainsModel`.
3. `AutoLiveActivityModel` reads both, asks `AutoLiveActivityRules` what to do near a station, and keeps the Live Activity fed.
4. `StationLiveActivityModel` turns a station and its trains into the content of the Live Activity, and gives it to ActivityKit.
5. iOS keeps that content, and the widget draws it.

## One direction of imports

The app, the widget and the badge all lean on `TROMECore`, and an arrow points to what a module imports:

```
 ios/App          ios/Widget
   │ ╲              ╱ │
   │  v            v  │
   │   TROMEBadge     │
   │        │         │
   v        v         v
        TROMECore
```

- **`TROMECore`** (`ios/Packages/TROMECore/`) holds the rules, the state (`@Observable` models), the value types, the PRIM client, and the protocols of the iOS services.
  It imports no `SwiftUI`, `UIKit`, `WidgetKit` or `MapKit`, so that it builds and passes its tests on the Mac with no Simulator.
  The exceptions are the Live Activity types that iOS needs in both the app and the widget (`StationActivityAttributes` as an `ActivityAttributes`, and the two intents), inside `#if os(iOS)`.
- **`TROMEBadge`**, in the same package, draws the badge of a metro or RER line with SwiftUI.
  The app and the widget both draw it, so that one test, which draws every badge on the Mac, keeps all of them true.
- **The app** (`ios/App/`) holds the screens, and the adapters that connect `TROMECore` to iOS.
- **The widget** (`ios/Widget/`) holds the views of the Live Activity.

`TROMECore` never imports the app or the widget.
When a rule would need an iOS framework, it stays in the core behind a protocol, and the app implements the protocol.

## How the core meets iOS

For each Apple service that the core needs, `TROMECore` declares a small protocol, and the app implements it in a file that carries the name of the framework.
Unit tests use a fake of the protocol, so a rule never needs the real service.

| The core declares | The app implements it with |
|---|---|
| `LocationProvider` | `CoreLocationProvider` |
| `LocationPermission` | `CoreLocationPermission` |
| `LocationAccessReader` | `CoreLocationPermission` |
| `StationLiveActivityClient` | `ActivityKitStationLiveActivityClient` |
| `LiveActivityWatcher` | `ActivityKitStationLiveActivityClient` |
| `NotificationPermission` | `UserNotificationPermission` |
| `NotificationAccessReader` | `UserNotificationPermission` |
| `StationRegionWatcher` | `CoreLocationStationRegionWatcher` |
| `BackgroundLocationKeeper` | `CoreLocationBackgroundLocationKeeper` |
| `RegionMonitor` | `CoreLocationRegionMonitor` |
| `WakeTriggerWatcher` | `CoreLocationWakeTriggers` |
| `HeldLocationSession` | `CoreLocationHeldSession` |

Types of Foundation that run on the Mac conform inside the core: `URLSession` is an `HTTPClient`, and `UserDefaults` is a `KeyValueStore`.

`ios/App/TROMEApp.swift` is the one composition root.
It makes each model and each adapter, hands the adapters to the models, and puts the models in the SwiftUI environment.
The app defines no singleton and no global state: a model that a view needs comes from the environment.

## The widget is a pure view

The widget holds no model, no provider and no network call.
It reads a `StationActivityAttributes` and its value types from `TROMECore`, and draws them.
The buttons of the Live Activity are the one exception: they run `SnoozeLiveActivityIntent` and `ShowNextLinesIntent`, which live in the core, and iOS runs them in the app, not in the widget.

`TROMEBadge` draws the badge.
Two files of the widget wrap it with the name that VoiceOver reads, `LineBadge.swift` and `TransitLine+LocalizedName.swift`, and the app compiles them too.
`ios/project.yml` lists them one by one, so that the main screen and the Live Activity draw the same badge.

## The feature folders

`ios/App/`, `ios/Packages/TROMECore/Sources/TROMECore/` and `ios/Packages/TROMECore/Tests/TROMECoreTests/` use the same folder for the same feature.
A feature's code is never in a layer folder such as `Views/` or `Services/`, so one folder name gets you from a feature to its screens, its rules and its tests.
A new feature gets a folder of the same name in each module where it has code, a guide in `ios/guide/` and a line on this page.
The main features below have guides that list, for each change, the type to open and its tests.
A type is in the core unless the text says that it is in the app.

### Stations

What it gives: the metro and RER stations with their lines, and the nearest station to a position, with no network.
Guide: [stations.md](ios/guide/stations.md).

- `Station`, `TransitLine` and `TransitMode` are the value types that every other feature uses.
- `StationCatalog` loads `Resources/stations.json`, the one file of stations that ships in the app, and finds a station by id, by name or by position.
  `hubStations(of:)` gives the other stations of the same place, where a rider changes between lines on foot.
- `NearestStationModel` gives the main screen its nearest station.
- In the app, `StationCatalogEnvironment` puts the catalog in the environment, and `StationDataSourceNotice` shows the licence of the data.

### Location

What it gives: where the phone is, and the order of the permission questions.
Guide: [auto-live-activity.md](ios/guide/auto-live-activity.md#the-questions-ios-asks-in-order), for the permissions.

- `LocationService` is the one source of the position for every feature.
  Read the position there, never from Core Location: then the fake position of the Testing tools reaches every feature, also the ones that come later.
  The position stream runs only while a `PositionNeed` holds (a reason to follow the position, such as the main screen), since each position costs battery.
- `LocationProvider` is the protocol of the position, with `CoreLocationProvider` (in the app) for the real one and `FakeLocationProvider` for a fake one.
- `LocationSource` says if the app reads the real GPS or a `FakePosition`, and `LocationSourceStore` saves the choice, which the Testing tools make.
  A Release build has no `LocationSourceStore`, so it always reads the real position.
- `LocationQuestionsRules` decides when to ask for While Using and for Always.

### Trains

What it gives: the next trains of a station, in the rows that a rider reads.
Guide: [trains.md](ios/guide/trains.md).

- `DeparturesProvider` is the protocol of a source of trains.
  `PRIMDeparturesProvider` implements it for both sources, which `TrainDataSource` names: PRIM itself with a key (Debug builds), or the server of the app (Release builds).
  A Release build never holds the PRIM key.
- `PRIMDeparturesProvider` asks once for each stop area, the group of all the platforms of a station, of the station and of its place, and no more, since each call costs quota.
  A metro line with no stop area is the one exception: the provider asks for each of its platforms.
- `NextTrainsModel` holds the trains of one station and asks again every 30 seconds.
  The app has two, one for the screen and one for the Live Activity, and `updatingStationId` lets them share a station, so that the app never asks twice for the same one.
  Once the server refuses the app token, the token that is part of each Release build, the model makes no call until it is told to ask again.
- `DepartureBoard`, `LineDirections` and `PlatformStatus` turn the answer into trains by line and direction, and say if a train is approaching or at the platform.
- `CurrentStationModel` keeps the station that a tester picked by hand in the Testing tools.
- In the app, `ServerOutSection`, `UpdateTheAppSection` and `TrainDataSourceNotice` show the states that the model reports.

### LiveActivity

What it gives: what the lock screen and the Dynamic Island show, and the calls that start, update and end it.
Guide: [live-activity.md](ios/guide/live-activity.md).

- `StationActivityAttributes` and its `ContentState` are what iOS keeps and the widget draws.
  The server builds the same content for the Live Activity that it starts, so a change to its fields is a change of a contract.
  `contracts/live-activity/` holds the content that the app builds from recorded answers, and `LiveActivityContentContractTests` checks it.
  [The promise to the builds in the field](server/guide/how-it-works.md#the-promise-to-the-builds-in-the-field) says how the server keeps older builds working.
- `LinesPage` is one metro or RER line with its rows: each page of the Live Activity is one.
  `DynamicIslandWait` holds the rules of the compact and minimal views.
- `StationLiveActivityModel` is the only type that starts, updates and ends the Live Activity.
  It talks to iOS through `StationLiveActivityClient`, which `ActivityKitStationLiveActivityClient` implements in the app.
- `ShowNextLinesIntent` is the tap on the header, which shows the next line.
- The line badge is `LineBadgeView` of `TROMEBadge`, which draws it at the size of each surface (`LineBadgeSurface`).
- The views are in `ios/Widget/`: `StationLiveActivity.swift` holds the entry views, the `Panam...` views draw the metro strips, like the PANAM screens of the metro platforms, and the `Siel...` views draw the RER rows, like the SIEL screens.

### AutoLiveActivity

What it gives: the start, the switch and the end of the Live Activity by itself near a station, the snooze and the pause, and what wakes the app in the background.
Guide: [auto-live-activity.md](ios/guide/auto-live-activity.md), which maps each change to its type and its tests.

- `AutoLiveActivityRules` decides.
  Its functions take a state, a position and a clock, and give an action.
  They use no iOS service, so `make test` checks each rule with no Simulator.
- `AutoLiveActivityModel` applies the answer of the rules to a `StationLiveActivityModel` and keeps it fed with trains.
  Its many `AutoLiveActivityModel+Topic.swift` files each hold one topic, such as the pause or the resume.
  `AutoLiveActivityStore` saves its state, so that a launch knows what was shown.
- `AutoLiveActivityServices.swift` declares the protocols of the iOS services that it needs, and `ios/App/AutoLiveActivity/` implements them: the areas that iOS watches around each station, and the keeper that holds the app awake while a Live Activity shows.
- `AutomaticModeModel` and `StationPause` hold the snooze and the pause, and `SnoozeLiveActivityIntent` is the snooze button of the Live Activity, drawn by `SnoozeButtons` in the widget.
- The distances and the times of the rules are constants of `AutoLiveActivityRules`, which the guide lists.
- `SilentStart` asks the server to start the Live Activity with a push-to-start token, and `PushedStart` follows the Live Activity that the server started.
- `WakeLog` records each wake and each decision on the phone, so that you can read afterwards what iOS did during a test walk.

### The small features

| Folder | What it gives | Look at | Where |
|---|---|---|---|
| `Example` | The row "See an example": a Live Activity at Châtelet with a made-up timetable, for anyone far from a station ([example.md](ios/guide/example.md)) | `ExampleTimetable`, `ExampleRow` | core, app |
| `About` | The links to the privacy policy and the support page of the docs site, in the language of the app | `DocsSitePage`, `AboutSection` | core, app |
| `AppName` | The name of the app, written once, in `APP_NAME` of `ios/Config/Base.xcconfig`, and read with `@Environment(\.appName)` | `AppNameEnvironment` | app |
| `Permissions` | What the main screen says about the location and notification permissions, and the fix of each state | `PermissionsModel`, `PermissionCheck`, `PermissionsSection` | core, app |
| `NightLook` | The look of the main screen: its palette, cards, pills and buttons | `NightLook`, `NightCard`, `StatePill` | app |
| `Logging` | The one name of the log of the app, `Logger.subsystem` | `Logger+Subsystem.swift` | core |
| `TestingTools` | The tools to try the app at any station, with a fake position and fake trains ([testing-tools.md](ios/guide/testing-tools.md)) | `TestingToolsView`, `StationPickerView` | app |

The Testing tools are for Debug builds: each of their files is inside `#if DEBUG`.
The Wake log screen and its few files are the one exception: a build for a test walk needs them in Release, and a Release build gets them only when its settings ask for them ([how](ios/guide/testing-tools.md#record-a-walk-with-a-testflight-build)).
`make release-archive-check` proves that the build for the App Store does not have them.

## Where a file goes, and what it is called

These facts help you find a file or place a new one.
[`.claude/rules/ios-code.md`](.claude/rules/ios-code.md) is the one home of the rules of the code structure, with their reasons and their exceptions: read it before you add a file.

- A view reads a model and calls it, and the rule that it needs is in `TROMECore`, with a unit test.
- In `TROMECore`, only what the app or the widget uses is `public`, and tests reach the rest with `@testable import TROMECore`.
- A file holds one main type and has its name, and an extension that adds a topic is `Type+Topic.swift`.
  A name ends with its role (`...View`, `...Section`, `...Screen`, `...Model`, `...Rules`, `...Store`), and an adapter starts with the name of its framework.
- A module has no loose file at its top, apart from a few that the rule file lists, such as `TROMEApp.swift`, `ContentView.swift` and the String Catalogs.
- Each text that a rider sees is in English in the code and in French in the String Catalog of its target, and `TROMECore` holds none ([languages.md](ios/guide/languages.md)).

## Where each kind of test goes

| Test | Where | Run it with |
|---|---|---|
| Unit tests of the core | `ios/Packages/TROMECore/Tests/TROMECoreTests/<Feature>/<Type>Tests.swift` | `make test`, on the Mac |
| The badges, drawn on the Mac | `ios/Packages/TROMECore/Tests/TROMEBadgeTests/LineBadge/` | `make test` |
| End-to-end tests, one file for each place where the app meets iOS | `ios/UITests/` | `make e2e ONLY=<class>` |
| The render check of the Live Activity views | `ios/RenderCheck/` | `make live-activity-render` |
| The run of the app as the store ships it | `ios/ReleaseRun/` | `make release-run-check` |
| The screenshots of the docs | `ios/DocsScreenshots/` | `make docs-screenshots` |
| The scripts of the app | `ios/scripts/tests/<name>-test.sh` | `make test-scripts` |
| The server | `server/test/core/` and `server/test/cloudflare/` | `make server-check` |

The recorded PRIM answers that the tests read are in `contracts/prim/`, shared by the app and the server (`Fixture.data(_:)` reads them in the unit tests).
Code that needs a unit test goes in `TROMECore`.
[Test a change to the iPhone app](ios/guide/tests.md) says which test a change needs.

## The server has the same shape

The server follows the same idea as the app, in TypeScript.
`server/src/core/` holds the logic and runs on Node, and `server/src/cloudflare/` holds the entry of the Worker (`worker.ts`, its composition root), the Durable Object and the adapters to Cloudflare.
`cloudflare/` depends on `core/`, never the reverse.
[`.claude/rules/server.md`](.claude/rules/server.md) has its rules, and [How the server works](server/guide/how-it-works.md) explains its API and its quota.

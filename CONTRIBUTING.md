# Contributing

Bug fixes and changes discussed in an issue are welcome. For a new feature, please open an issue first so we can
agree on it before you start.

## Setup

You need macOS 15 or later, Xcode 26 or later (Swift 6, strict concurrency) and
[XcodeGen](https://github.com/yonaskolb/XcodeGen): `GlobalpingMac.xcodeproj` is generated from `project.yml` and isn't
committed.

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
xcodebuild -project GlobalpingMac.xcodeproj -scheme Globalping -configuration Debug build
```

Local builds are signed ad hoc. A Release build needs `ENABLE_HARDENED_RUNTIME=NO` to launch that way: the hardened
runtime refuses the ad-hoc signed Sparkle framework.

GlobalpingKit tests (fixture-based, no network):

```bash
swift test --package-path Packages/GlobalpingKit
```

App tests (Swift Testing, in the app, which starts without its history, keychain, notifications and schedules when it
hosts them; the API answers from GlobalpingKit's fixtures through a fake, `AppTests/Support/FakeAPI.swift`):

```bash
xcodebuild -project GlobalpingMac.xcodeproj -scheme Globalping -configuration Debug -only-testing:GlobalpingTests test
```

Live check against `api.globalping.io` (anonymous; 6 tests from the hourly allowance):

```bash
swift run --package-path Packages/GlobalpingKit globalping-smoke
```

Set `GLOBALPING_TOKEN` to run it signed in.

## Conventions

- Edit `project.yml`, never the generated project, and run `xcodegen generate` after adding or moving files.
- Indent with tabs (`.editorconfig`).
- `GlobalpingKit` stays UI-free. Avoid type names that clash with Foundation, AppKit or SwiftUI (`Measurement`,
  `RGBColor`, …): the app imports them all.
- Decode API responses with `JSONDecoder.globalping()`. Model results after the
  [API spec](https://api.globalping.io/v1/spec.yaml) and the probes' actual output, and add a fixture for any new shape.
- Logic ported from the [globalping.io website](https://github.com/jsdelivr/globalping.io) is tested with expected
  values produced by running the website's function in Node on the same fixture.
- Colours come from `App/Resources/Assets.xcassets` through `App/DesignSystem/Palette.swift` only. Content sits on
  solid cards over a flat page; floating panels such as the dropdowns and the location suggestions are cards with a
  stronger outline and a shadow (`gpFloatingPanel` in `Surfaces.swift`); the details of what the pointer is over,
  such as a map's dot or a chart's point, show on a smaller card beside it (`gpHoverCard`). Every select and button
  menu opens the app's own dropdown (`gpDropdown` in `Components/Dropdown.swift`), never a system `Menu`, `Picker` or
  popover; right-click context menus stay the system's.
- Every third-party work that ships in the app gets an `Acknowledgement` (the About window) and its licence text in
  `App/Resources/Licenses/`.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org) (`feat:`, `fix:`, `chore:`, …).
  Add user-visible changes to `CHANGELOG.md`.

## Layout

| Path | Contents |
|---|---|
| `project.yml` | XcodeGen spec for `GlobalpingMac.xcodeproj` (generated, not committed). |
| `CHANGELOG.md` | What each release changed; `Scripts/release.sh` turns a version's section into its Sparkle release notes. |
| `App/` | The `Globalping` app target: SwiftUI entry point, main window, menu bar panel and design system. |
| `App/Lifecycle/` | `AppDelegate`, the composition root (account, service, history, session, the status item, the global shortcut), and `DockIconPolicy`. |
| `App/Lifecycle/Updater.swift` | Sparkle's updater behind Check for Updates (CONTRIBUTING › Release › Sparkle). |
| `App/DesignSystem/` | Colours (`Palette.swift`, backed by `Resources/Assets.xcassets`), typography, surfaces (`Surfaces.swift`: cards, insets, floating panels and hover cards), motion (`Motion.swift`), hover feedback and list-row parts (`Hover.swift`), expanding and collapsing (`Reveal.swift`), components. |
| `App/Resources/AppIcon.icon` | The app icon; edit it in Icon Composer. It is light in every appearance: the dark appearance repeats the light fill, so macOS 26 doesn't generate a dark icon. Xcode builds the icon for macOS 15–25 from it too. |
| `App/Navigation/` | The main window: the sidebar with its screens, the sidebar's selection style, `MainWindowRouter`, which other windows use to open a screen in it, and the opening animation the window plays when it first appears after a launch by the user (`OpeningAnimation.swift`). |
| `App/MenuBar/` | The menu bar: the status item and its panel window (`MenuBarStatusItem.swift`), the panel with the quick measure, its results and the recent runs, and the quick measure's remembered type, location and probe count (`QuickMeasureDefaults.swift`). |
| `App/Measurement/` | The New Measurement screen: `MeasurementSession` (the run and its polling), the composer, the results views with their Share menu (`Results/ResultShareMenu.swift`), and the recent runs below the composer. |
| `App/History/` | The history kept on this Mac: the SwiftData store (`HistorySchema.swift`, a `VersionedSchema` with its migration plan), `MeasurementHistory` (recording runs, resuming unfinished ones at launch, retention, undoable deletion), and the History screen. |
| `App/History/Tags/` | The user's tags: their colours (`TagColor`), the chip, the tags and note of a run or a schedule under its header (`AnnotationLine`), the tag picker, and the sheet that renames, recolours and deletes tags. |
| `App/Schedules/` | Scheduled measurements: `ScheduleRunner` (the timer that runs them), `ScheduleNotifier` (alerts through `UserNotifications`), the Schedules screen, a schedule's page with its trend, and the editor sheet. |
| `App/Account/` | The Account screen and `Account`: signing in with a dashboard token or through the browser, who is signed in. |
| `App/Settings/` | The Settings window: opening at login, the quick measure shortcut, and how long the history is kept. |
| `App/About/` | The About window, with the acknowledgements (`Acknowledgement`) and their licences: `Resources/Licenses/*.txt` and Lexend's `Resources/Fonts/OFL.txt`. |
| `AppTests/` | Tests of the app's own logic: the schedule runner, the history, the measurement session, the service and the app's wording; `Support/` has the fake API, measurement bodies, a test clock and the app's state put together as `AppDelegate` does. |
| `Packages/GlobalpingKit/` | UI-free Swift package: API models, client, poller, sign-in (`Auth/`), the composer's draft, location matching, result summaries, the breakdown and sharing. |
| `Packages/GlobalpingKit/Sources/globalping-smoke/` | CLI that runs one live measurement of each type. |
| `Scripts/extract-spec-fixtures.cjs` | Regenerates the spec fixtures from the API repository. |
| `Scripts/generate-world-map.cjs` | Regenerates the result map's land outlines (`App/Resources/WorldMap.bin`). |
| `Scripts/generate-share-expectations.cjs` | Runs the website's share code on the share fixtures and writes the expected outputs. |
| `Scripts/generate-http-size-expectations.cjs` | Runs the website's HTTP size and IPv6 line-split code on their fixtures and writes the expected outputs. |
| `Scripts/release.sh` | Builds, signs, notarizes and packages a release and updates the appcast (CONTRIBUTING › Release). |
| `docs/assets/banner.png` | The README banner. |
| `Scripts/dmg-layout.swift`, `Scripts/dmg/` | The disk image's window: its background (rendered by the script, committed) and Finder layout. |

## Menu bar

The app lives in the menu bar; its Dock icon shows only while the main window (or Settings) is open
(`DockIconPolicy`), and closing the last window keeps it running. Opened at login it starts without its window;
opening it again from the Finder brings the window back. Quit is in the panel and the app menu.

- **Status item and panel.** `MenuBarStatusItem` is an `NSStatusItem` with a borderless, non-activating `NSPanel`
  that floats on every Space and over full-screen apps and closes when it loses key. SwiftUI's `MenuBarExtra` was
  dropped: its window can't be opened from code, which the global shortcut needs. The window follows the height the
  SwiftUI content reports, keeping its top edge under the menu bar, rather than the hosting controller's sizing, which
  would resize it to the end of each animation at its start.
- **Quick measure.** The panel runs measurements through the same `MeasurementSession` as the composer, with its own
  draft and failures (`RunOrigin`): runs are polled, recorded in the history and shown in New Measurement the same
  way. Type, location and probe count (3 by default) are remembered between launches (`QuickMeasureDefaults`).
  The menu bar icon shows a dot while a quick measurement runs.
- **Open at login** uses `SMAppService.mainApp`; when macOS wants approval, Settings links to Login Items.
- **Global shortcut.** Unset by default; recorded in Settings with
  [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) 3.1.0 (pinned in `project.yml`). It registers
  through Carbon's `RegisterEventHotKey`, which works in the sandbox and needs no Accessibility permission; the
  package was chosen over a hand-written wrapper for its recorder (keyboard layouts, conflicts with system and menu
  shortcuts, storage).

## History

Every run from the composer and the menu bar is saved in a SwiftData store (`History.store` in the app container's
Application Support): the requests, measurement IDs, the list's figures and the full JSON of each measurement. Runs
the app stopped following, such as when it quit, are polled again at launch; once the API no longer has them they are
marked incomplete. A run the user stopped, or whose polling failed, keeps the results it had, and Finish in its
results fetches the rest, which the API went on measuring, into the same record (`MeasurementHistory.finish`, which
shares the polling with resuming and only reads, so it uses no tests); it is offered once the app no longer follows
the run and waits while the history polls it, and when the API no longer has it, the record stays as it was. When the
store can't be opened, such as one a newer build migrated, the app runs on an empty store in memory, leaves the file
as it is and says so at the top of History and Schedules (`MeasurementHistory.couldNotOpenStore`). Change the schema
by adding a `VersionedSchema` and a stage to `HistoryMigrationPlan`; never edit a shipped version. Version 2 added
schedules (lightweight stage); version 3 added `isScheduled` and indexes, with a custom stage that marks existing
schedule runs, so runs kept after their schedule is deleted stay out of the Recent lists; version 4 added `RecordTag`,
with a custom stage that makes one for every tag name the records carry; version 5 added a schedule's note and tags
(lightweight stage). Settings keep the history forever or 30, 90 or 365 days; pinned runs are always kept. History
shows runs by hand and schedule runs, with a Source filter; the Recent lists below the composer and in the menu bar
show only runs by hand.

The History screen filters and searches in the store (`HistoryFilter.descriptor(limit:now:)`) and loads 100 rows at a
time as the list scrolls; a schedule's trend merges its runs into at most 360 points. With 100,000 records a page
takes a few milliseconds. The list takes ↑/↓ (Shift extends the selection), Return to open, Escape to clear and Delete.

Deleting runs is undoable through the window's undo manager (`MeasurementHistory.delete(_:undoManager:)` inserts
copies again). The main context has no undo manager: SwiftData's own undo does not restore a deletion once it was
saved, and stops the app when the record has results.

## Schedules

Schedules run a measurement every 5 minutes to 24 hours while the app runs and the Mac is awake; there is no helper
or launch agent, so Open at Login keeps them going. Each run is an ordinary history record linked to its schedule.

- **Timing** (`ScheduleTiming`, unit-tested with explicit times). Due times stay on the schedule's grid, so runs do not
  drift. After sleep, a late launch or a long run, each overdue schedule runs once and the missed times are skipped,
  never made up; the trend breaks its line across such gaps (`ScheduleTrendPoint.segmented`). A clock set back is
  clamped to one interval. Run Now starts the interval over. New and resumed schedules run right away when due.
  `ScheduleRunner` waits for the earliest due time with one timer, runs due schedules one after another, and
  recomputes after every edit, on `NSWorkspace.didWakeNotification` (then waits 10 s for the network) and on clock
  changes. Nothing runs while offline (`GlobalpingService.isOnline`, from `NWPathMonitor`) or while the account needs
  signing in again, which includes a saved sign-in the keychain would not give (one notification); the schedules show
  Offline or Waiting for sign-in meanwhile.
  Runs are created through `GlobalpingService.createRun`, as in `MeasurementSession`.
- **App Nap.** While any schedule is enabled the app holds a `ProcessInfo` activity
  (`.userInitiatedAllowingIdleSystemSleep`), so timers and polling are not throttled but the Mac still sleeps.
  `NSBackgroundActivityScheduler` was not used: it is meant for deferrable work and may run far later than asked.
- **Probes.** "Run on the same probes each time" sends later runs with the anchor measurement's ID as `locations`. When
  the API no longer has it, or found none of its probes, the run falls back to fresh probes, which become the new
  anchor; a run in which probes were offline drops the anchor. The run's page says which happened.
- **Refusals.** The hourly limit, running out of credits, or settings that stopped being valid (such as a probe count
  over the anonymous limit after signing out) pause the schedule with the reason and a notification; editing a
  schedule the app paused resumes it. When the API can't be reached the run is tried again a minute later, and the
  other schedules wait with it; a server error retries only that schedule a minute later. Neither alerts, nor does
  either on a compared second target. Other failures are recorded on the schedule and count as a failed run; a run that measured nothing keeps
  the other alerts as they were, so it never reads as back to normal. A schedule edited while it runs ignores that
  run's verdict.
- **Alerts.** Packet loss above X % (ping, MTR), latency above Y ms at the median or on any probe, HTTP status outside
  200–299, DNS answers changed and failed runs or offline probes. Loss, latency and HTTP status are decided only when
  every target has a sample of them; a run in which a target has none (every probe failed, a ping lost every packet, or
  the compared second target could not be created) keeps that rule's previous verdict unless another target breaches it.
  DNS answers (all probes' answers together, without TTLs) are compared only between runs on the same probes that
  measured every target and in which every probe answered, so the rule needs "Run on the same probes each time". A run
  on new probes (the first, or after the anchor expired or probes were offline) starts a new baseline without alerting;
  a run on the same probes that missed a target or an answer keeps the previous verdict and baseline. A
  notification goes out only when a schedule starts or stops alerting; clicking it opens that run. Permission is asked
  when a schedule is first saved, not at launch.
- **Cost.** The editor shows the tests a schedule uses per run, hour and day next to the other enabled schedules and the
  hourly allowance, and warns when they would spend credits or hit the limit on average, or when one run alone needs
  more tests than the hourly allowance, however rarely it runs.
- **Retention.** Schedule runs follow the history's retention setting, which the runner also applies daily. After 7
  days a schedule run keeps only its figures (`isSummaryOnly`; the measurements' JSON is dropped), so long-running
  schedules keep their trend without growing the store; pinned runs keep everything. Deleting a schedule asks whether
  to keep its runs.
- **Debug.** Debug builds have Debug › Simulate Wake, which runs the wake path.

## Account

Signing in raises the hourly allowance from 250 to 500 tests, the probes per measurement from 50 to 500, and lets
measurements spend credits (one per test) once the hour's tests are used up. Two ways in, on the Account screen:

- **API token.** Created on the dashboard's [Tokens page](https://dash.globalping.io/tokens). The app checks it with
  `GET /v1/limits` (it must count as a `user`) before storing it. The API answers 401 alike for unknown, expired and
  origin-restricted tokens; globalping-auth's introspection, which ignores expiry and origins, tells unknown tokens apart,
  so the app can say when a token exists but expired or lists allowed origins (apps send no `Origin`). Signing out only
  forgets the token; it stays on the dashboard.
- **Browser (OAuth).** Authorization code with PKCE S256 against `https://auth.globalping.io`, as a public client with
  scope `measurements`, through `ASWebAuthenticationSession` with the shared browser session. Access tokens last 24 hours
  and are refreshed a minute before they expire; refresh tokens last 14 days, and each refresh replaces both. Signing out
  revokes the refresh token, which revokes its access token too. Shown only when the build has a client ID.

The credential is a generic password in the login keychain (service `io.globalping.mac`, account `credential`), as JSON.
Ad-hoc signed builds change their code signature on every build, so macOS may ask once per build to let Globalping read
it. `TokenStore` gives the client its token. A credential that stops working (a 401 from the API, or a refresh token
that expired) is never dropped for anonymous requests: every request fails, the window asks to sign in again, and the
Account screen offers signing in again or signing out. When the keychain does not give the saved credential at launch
(such as when the user denies access after an update), the app starts signed out and measurements run without an
account, but schedules wait as for an expired credential until the user signs in again or signs out; the next launch
reads it again.

### OAuth client registration

The app's client is registered in globalping-auth's `gp_apps` table, and its ID is `GLOBALPING_OAUTH_CLIENT_ID` in
`project.yml`. The row was requested with these values (globalping-auth reads `id`, `name`, `secrets`,
`redirect_urls`, `grants`, `owner_name`, `owner_url`):

| Column | Value |
|---|---|
| `name` | `Globalping for Mac` (shown on the dashboard's approval page and token list) |
| `secrets` | `[]` — a public client: no secret, PKCE instead |
| `redirect_urls` | `["io.globalping.mac:/oauth/callback"]` — matched exactly |
| `grants` | `["authorization_code", "refresh_token"]` |
| `owner_name`, `owner_url` | `jsDelivr`, `https://www.jsdelivr.com` (or as the team prefers) |
| `access_token_lifetime`, `refresh_token_lifetime` | empty, for the defaults (24 hours, 14 days) |

Scopes are not per client: `measurements` is the only one globalping-auth offers. A public client sees the approval
page on every sign-in, as globalping-auth remembers approvals only for clients with a secret.

A build with `GLOBALPING_OAUTH_CLIENT_ID=` on the `xcodebuild` command line hides browser sign-in.
`GLOBALPING_OAUTH_REDIRECT_URI` must match `redirect_urls`; it reaches the app through `Info.plist`
(`GlobalpingOAuthClientID`, `GlobalpingOAuthRedirectURI`). The scheme isn't registered in `Info.plist`: the web
authentication session catches the redirect itself.

## Accessibility

- Rows that open something use `gpOpensOnActivation` (click, Return or Space, and VoiceOver's default action); their
  other actions are named accessibility actions matching the context menu.
- Animations go through `gpAnimation` or `Motion.reduced`, which drop them with Reduce Motion, and pointer feedback
  through `gpHover` (`Motion.hover`); symbol effects check `accessibilityReduceMotion` themselves.
- Colour sets have Increase Contrast variants, and status never relies on colour alone: chips and notes say it in words,
  and figures marked with a red dot say "problem" to VoiceOver.
- Charts provide `AXChartDescriptor`s for audio graphs; what they show under the pointer (`ChartHover` in
  `ResultCharts.swift`) is for the pointer only. Failures that answer an action (`gpAnnouncesFailure(_:)`),
  finished runs (`gpAnnouncesRun`) and the highlighted location suggestion are announced. A form refused by a field
  announces the first field's message after the field's name (`RunFailure.formAnnouncement`), and each control labels
  itself with its message (`gpFieldLabel(_:message:)`, which `FormField` applies, and `NumberField` to its text field).

## GlobalpingKit

- `GlobalpingClient`: `createMeasurement`, `measurement(id:ifNoneMatch:)`, `probes()`, `limits()`. Sends
  `User-Agent: Globalping-macOS/<version>` and an optional Bearer token from an `AccessTokenProvider`, which hears about
  each 401 (`accessTokenRejected`). Errors are `GlobalpingAPIError`; rate limit headers are parsed into `RateLimitInfo`.
  Every Globalping client defaults to `URLSession.globalping`, which has no URL cache: the API marks finished
  measurements and the probe list cacheable, and a cached response would keep its request, token included, on disk.
- `Auth/`: `PKCE`, `OAuthConfiguration` and `AuthorizationRequest` (the authorize URL and the redirect's code),
  `AuthorizationClient` (token exchange, refresh, revocation and introspection at globalping-auth), `TokenStore` (the
  signed-in credential, refresh and rejection), `KeychainCredentialStorage`, and `AccountVerifier` (checking a token
  before signing in with it). Tested with a stubbed `URLProtocol` and the response shapes in `Fixtures/auth/`.
- `MeasurementPoller`: an `AsyncThrowingStream` of `MeasurementSnapshot`s (decoded measurement, raw JSON and
  ETag). It waits 500 ms after each response, honours `Retry-After` on 429, retries transient failures (no
  connection, 5xx; `GlobalpingClient.isTransient`) three times after 1, 2 and 4 s, and stops once the measurement is
  no longer in progress.
- `MeasurementDraft`: the composer's fields, turned into `MeasurementRequest`s (a second comma-separated target
  is measured on the first one's probes) and mapped back from `validation_error` parameters.
- `MeasurementRun`: the targets of one run, their snapshots, figures and the requests to run it again.
- `LocationQuery`, `LocationSuggestions` and `LocationMatching` port the website's magic location field: parsing,
  suggestions from the probe list, and the labels and probe matching of the results.
- `Schedules/`: `ScheduleTiming` (when schedules are due, with the time passed in), `ScheduleCost` (tests per hour and
  day against the hourly allowance) and `ScheduleAlerts` (the alert rules, the conditions a run meets and the
  transitions that notify). `MeasurementDraft(repeating:)` turns a result back into the draft a schedule runs.
- `MeasurementBreakdown` ports the website's location breakdown: per-location or inferred groups with min / avg /
  max figures, range bars and counted categories.
- `ResultSummary`, `LatencyScale`, `ResultSorting` and `PingRawOutput` port the result logic of the
  globalping.io website (`src/assets/js/_.js`). These and the ports above are tested with values produced by
  running the website's functions on the same fixtures.
- `MeasurementShare` ports the website's share menu (`src/views/components/results-share.html`): the share link, the
  CLI command and Markdown, from the measurements' JSON as the API sent it (`JSONValue` keeps its key order). It fixes
  three website bugs and keeps the targets of a comparison apart, as listed in `Scripts/generate-share-expectations.cjs`.

## Fixtures

`Packages/GlobalpingKit/Tests/GlobalpingKitTests/Fixtures/`:

- `spec/`: the examples from the API spec (`public/v1/components/examples.yaml` and `responses.yaml` in the
  globalping repository). Regenerate with
  `node Scripts/extract-spec-fixtures.cjs <path to globalping repo> Packages/GlobalpingKit/Tests/GlobalpingKitTests/Fixtures/spec`.
- `live/`: real responses fetched once from `api.globalping.io`.
- `auth/`: globalping-auth's token, error and introspection responses, written from its source
  (`src/oauth/server.ts`, `model.ts`) with made-up tokens; no live sign-in has been recorded.
- `share/`: more live responses for the share tests (options, failures, IPv6 and IP targets), and in `share/expected/`
  the website's CLI command and Markdown for each case. Regenerate the expectations with
  `node Scripts/generate-share-expectations.cjs <path to globalping.io repo> Packages/GlobalpingKit/Tests/GlobalpingKitTests/Fixtures Packages/GlobalpingKit/Tests/GlobalpingKitTests/Fixtures/share/expected`.

## World map

The result map draws land from `App/Resources/WorldMap.bin`: Natural Earth 1:50m country outlines (public domain),
packed from the globalping.io website's `app/assets/images/rankings/world.json`. Regenerate with
`node Scripts/generate-world-map.cjs <path to globalping.io repo>`; the format is described in the script.

## Release

Globalping for Mac is a direct download from GitHub Releases, updated with [Sparkle](https://sparkle-project.org) 2.
Releases are signed ad hoc for now, as there is no Apple Developer account; the Developer ID path (signed and
notarized) is ready for when there is one. The app stays sandboxed, so a Mac App Store build remains possible.

### Version scheme

- `MARKETING_VERSION` in `project.yml` is the version people see (`CFBundleShortVersionString`, Sparkle's
  `sparkle:shortVersionString`): semver, raised by hand for each release, with a section for it in `CHANGELOG.md`.
- `CURRENT_PROJECT_VERSION` is the build number (`CFBundleVersion`, Sparkle's `sparkle:version`), the one Sparkle
  compares: a positive integer that grows with every release. `Scripts/release.sh` sets it: `--build N`, or by default
  the number of commits on `HEAD` (which grows as long as releases are cut from `main`), or 1 in a repository without
  commits. It refuses a number not above the highest one in the appcast. Local builds keep 1.

### Building a release

```bash
Scripts/release.sh --team <team ID>
```

The script generates the project, checks the credentials below (listing everything missing, then stopping), archives
the Release configuration signed with Developer ID (manual signing, `--timestamp`, hardened runtime), exports it with
the `developer-id` method, verifies the signature, version and entitlements, notarizes and staples the app, builds the
disk image, signs, notarizes and staples that, signs it for Sparkle and adds it to the appcast. Output goes to
`build/release/<version>-<build>/`; `--help` lists the options. The archive (keep it: its dSYMs symbolicate crash
reports) and the exported app sit in its `products.noindex/` folder, which Spotlight skips, so neither shows up as one
more Globalping.

### Without an Apple Developer account

```bash
Scripts/release.sh --ad-hoc
```

This needs only the Sparkle key (One-time setup, step 4). It signs ad hoc, without the hardened runtime (whose library
validation refuses the ad-hoc signed Sparkle framework; only notarization requires the runtime), skips notarization,
and otherwise works as above, with its output in `build/release/ad-hoc/<version>-<build>/`. What people get differs
from a Developer ID release:

- macOS blocks the first launch of an app that isn't notarized. On macOS 15 and later, Control-clicking Open no longer
  gets past it: people try to open the app once, then click Open Anyway in System Settings › Privacy & Security (or run
  `xattr -dr com.apple.quarantine /Applications/Globalping.app`). The release notes should say so.
- Every version has a different ad-hoc signature, so after an update macOS asks once to let Globalping read its saved
  sign-in from the keychain.

Sparkle updates work the same either way: they are verified with the EdDSA key, not the code signature.

The disk image holds the app, an Applications link and a background in the app's colours, laid out by a `.DS_Store`
that `Scripts/dmg-layout.swift` writes itself: no Finder scripting, so it needs no Automation permission and works
over SSH and on CI. The background is rendered by the same script, from the same layout, and committed
(`xcrun swift Scripts/dmg-layout.swift background` after changing it); Finder draws icon names black or white with the
system appearance, so they sit on plates that read in both. The image is HFS+ (Finder shows background pictures on
it), compressed with LZFSE.

### Entitlements

| Entitlement | Why |
|---|---|
| `com.apple.security.app-sandbox` | Sandboxed, as the Mac App Store requires. |
| `com.apple.security.network.client` | The Globalping API and sign-in; Sparkle downloads updates in the app with it, so its Downloader XPC service stays off. |
| `com.apple.security.files.user-selected.read-write` | Save JSON and other save panels. |
| `com.apple.security.temporary-exception.mach-lookup.global-name`: `$(PRODUCT_BUNDLE_IDENTIFIER)-spks`, `-spki` | Sparkle's sandboxed installer: talking to the installer that its Installer XPC service (`SUEnableInstallerLauncherService`) launches outside the sandbox. |

The hardened runtime needs no exceptions. Don't add `--deep` to `OTHER_CODE_SIGN_FLAGS`: Sparkle's XPC services are
signed separately, and exporting the archive re-signs them with Developer ID.

A Mac App Store build would leave Sparkle out: App Review rejects the mach-lookup temporary exception, and the store
updates the app itself. That means without the Sparkle package, its Info.plist keys and the exception;
`Updater` already hides Check for Updates when the keys are empty. Nothing is set up for it yet.

### Sparkle

Sparkle is pinned in `project.yml`. Its Info.plist keys come from build settings there:

- `SUFeedURL` from `SPARKLE_FEED_URL`, the appcast's URL. It is empty in `project.yml`; `Scripts/release.sh` sets it to
  the latest GitHub release's appcast,
  `https://github.com/PavelKopecky/globalping-macos/releases/latest/download/appcast.xml` (or `$SPARKLE_FEED_URL`), so
  only release builds have an updater. A local build, whose build number stays 1, would otherwise offer to replace
  itself with the latest release. Every released copy keeps asking this URL, so it can't change.
- `SUPublicEDKey` from `SPARKLE_PUBLIC_ED_KEY`, the public half of the EdDSA key updates are signed with.
- `SUEnableInstallerLauncherService`, which the sandbox needs.
- `SUEnableAutomaticChecks` is not set, so Sparkle asks on the second launch whether to check automatically (then
  daily), rather than checking without asking, since Settings has no switch for it.

`Updater` starts Sparkle only when both the feed URL and the key are set; otherwise, as in every local build, there is
no updater and no Check for Updates in the app menu. An update a scheduled check
finds while the app sits in the menu bar alone waits until the app is next brought forward (Sparkle's gentle
reminders), instead of opening behind other apps. The update archive is the release's disk image; its release notes
are the version's `CHANGELOG.md` section, embedded in the appcast.

### One-time setup

The Sparkle key and the hosting (steps 4 and 5) are set up. Steps 1 to 3 are needed only for Developer ID releases.

1. **Team and bundle ID.** Find the team ID with `security find-identity -v -p codesigning` (the 10 characters in
   brackets) and pass it as `--team` or `DEVELOPMENT_TEAM`. Confirm the bundle ID `io.globalping.mac`
   (`PRODUCT_BUNDLE_IDENTIFIER`): updates, the keychain item and the OAuth redirect depend on it, so it can't change
   after the first release.
2. **Developer ID Application certificate.** As the team's Account Holder: Xcode › Settings › Accounts › Manage
   Certificates › + › Developer ID Application (or on developer.apple.com with a signing request from Keychain
   Access). `security find-identity -v -p codesigning` then lists `Developer ID Application: <name> (<team ID>)`.
3. **Notarization credentials.** Create an app-specific password at account.apple.com › Sign-In and Security, then
   store it in the login keychain:

   ```bash
   xcrun notarytool store-credentials globalping-notary --apple-id <Apple ID> --team-id <team ID>
   ```

   It asks for the password. Another profile name goes in `NOTARY_PROFILE` or `--notary-profile`.
4. **Sparkle key.** `generate_keys` comes with the Sparkle package, in
   `build/release/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/` once `Scripts/release.sh --ad-hoc` (or
   `xcodebuild -resolvePackageDependencies -project GlobalpingMac.xcodeproj -scheme Globalping -derivedDataPath build/release/DerivedData`)
   has run. Run it with the account the script uses:

   ```bash
   build/release/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account globalping
   ```

   The private key goes into the login keychain; put the public key it prints into `SPARKLE_PUBLIC_ED_KEY` in
   `project.yml` (it is public). Back the private key up with `generate_keys --account globalping -x <file>`, keep the
   file in a password manager and delete it: installed copies accept only updates signed with this key, so losing it
   strands them, and anyone who has it can sign updates they would install. Never commit it. On another Mac, import
   it with `-f <file>`. Another account name goes in `SPARKLE_KEY_ACCOUNT` or `--sparkle-account`.
5. **Hosting.** Each GitHub release carries its disk image, any `.delta` files and `appcast.xml` as assets. The feed is
   `releases/latest/download/appcast.xml`, and the download prefix defaults to the same folder, so the appcast's
   newest entry and its deltas resolve to the newest release. Links of older entries stop working once a newer release
   is out, which doesn't matter: Sparkle offers the newest. The repository must be public, as Sparkle downloads
   without signing in. For another host, set `SPARKLE_FEED_URL` and pass `--download-url-prefix` or set
   `SPARKLE_DOWNLOAD_URL_PREFIX`.

### Publishing an update

1. Raise `MARKETING_VERSION`, add the version's section to `CHANGELOG.md` (or drop "(unreleased)" from its heading)
   and commit.
2. Run `Scripts/release.sh --ad-hoc` (or `--team <team ID>` with Developer ID).
3. Create a draft GitHub release tagged `v<version>` on that commit, with the version's `CHANGELOG.md` section and the
   install steps from the README as its notes. Attach the new disk image, any new `.delta` files and `appcast.xml` from
   `build/release/updates/`, then publish it: it becomes the latest release, so the appcast and the image it points
   at appear together.
4. Check with an older copy: Globalping › Check for Updates.

`build/release/updates/` keeps every published image and the appcast between releases: `generate_appcast` keeps the
earlier entries and makes delta updates from the older images. It is under the ignored `build/`, so back it up, or
recreate it from the published appcast and images before the next release.

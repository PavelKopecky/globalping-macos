<p align="center">
  <img src="docs/assets/banner.png" alt="Globalping for Mac" width="100%">
</p>

A native macOS app for [Globalping](https://globalping.io): run ping, traceroute, DNS, MTR and HTTP measurements from
probes around the world, from the menu bar or a full window.

[Download the latest version](https://github.com/PavelKopecky/globalping-macos/releases/latest) and follow
[Install](#install), or [build it from source](#building-from-source).

## Features

- **New Measurement.** Run any of the five measurement types with the website's location field (continents, countries,
  cities, networks, tags) and follow the results live: a map of the probes, a per-location breakdown, a searchable probe
  table and each probe's details and raw output. Compare two targets on the same probes, or run again on the latest
  run's probes.
- **Menu bar.** A quick measure in the menu bar, opened from any app with a global shortcut.
- **History.** Every run is kept on your Mac, with search, filters, pinning and export.
- **Schedules.** Run a measurement every 5 minutes to 24 hours, with alerts for packet loss, latency, HTTP status,
  changed DNS answers and failed runs, and a trend of each schedule's results.
- **Sharing.** Share a result as a globalping.io link, a CLI command or Markdown, or save its JSON.
- **Account.** Sign in with your Globalping account in the browser, or with a
  [dashboard API token](https://dash.globalping.io/tokens), for a higher hourly allowance, more probes per measurement
  and credits.
- **Made for the Mac.** Light and dark appearance, VoiceOver, full keyboard navigation, Reduce Motion and Increase
  Contrast.

## Requirements

macOS 15 or later. Measurements run anonymously within Globalping's free hourly allowance; signing in raises it.

## Install

1. Download `Globalping-<version>.dmg` from the
   [latest release](https://github.com/PavelKopecky/globalping-macos/releases/latest), open it and drag Globalping to
   Applications.
2. Open Globalping. The app isn't notarized by Apple, so the first time macOS says it can't verify it. Click Done.
3. Open System Settings › Privacy & Security, scroll down to Security and click Open Anyway next to "Globalping was
   blocked to protect your Mac". Confirm with your password, and Globalping opens. From then on it opens normally.

Instead of steps 2 and 3, you can run this in Terminal after copying the app:

```bash
xattr -dr com.apple.quarantine /Applications/Globalping.app
```

Globalping updates itself: on its second launch it asks whether to check for updates automatically, and Globalping ›
Check for Updates looks right away. After an update, macOS asks once whether Globalping may use its saved sign-in;
click Always Allow.

## Building from source

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
open GlobalpingMac.xcodeproj
```

Then run the Globalping scheme. [CONTRIBUTING.md](CONTRIBUTING.md) covers command-line builds, tests and how the app is
put together.

## Licence

Globalping for Mac is released under the [MIT License](LICENSE).

It ships third-party work under its own licences, which the About window shows in full:

- [Lexend](https://www.lexend.com) font: SIL Open Font License 1.1 (`App/Resources/Fonts/OFL.txt`)
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts): MIT License
- [Sparkle](https://sparkle-project.org): MIT License and others
- [Natural Earth](https://www.naturalearthdata.com) map data: public domain

The licence texts are in `App/Resources/Licenses/`.

<p align="center">
  <img src="docs/assets/banner.png" alt="Globalping for Mac" width="100%">
</p>

A native macOS app for [Globalping](https://globalping.io): run ping, traceroute, DNS, MTR and HTTP measurements from
probes around the world, from the menu bar or a full window.

Globalping for Mac hasn't been released yet. Until it is, [build it from source](#building-from-source).

## Features

- **New Measurement.** Run any of the five measurement types with the website's location field (continents, countries,
  cities, networks, tags) and follow the results live: a map of the probes, a per-location breakdown, a probe table and
  each probe's details and raw output. Compare two targets on the same probes, or run again on the latest run's probes.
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

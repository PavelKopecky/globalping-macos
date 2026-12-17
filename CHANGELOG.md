# Changelog

## Unreleased

- **Schedules.** A run whose probes could not measure packet loss, latency or HTTP status (for example every probe
  failed, or a ping lost every packet so there is no latency), or whose compared second target could not be measured,
  no longer announces that the schedule is back to normal: those alerts stay as they were.
- **Schedules.** "DNS answers changed" no longer alerts when a schedule moves to new probes after some were offline,
  or when the compared second target could not be measured: new probes start a new baseline, and a run that missed a
  target keeps the previous verdict.

## 1.0.0

The first release of Globalping for Mac.

- **New Measurement.** Run ping, traceroute, DNS, MTR and HTTP measurements from probes worldwide, with the
  website's location field, and follow the results live: a map whose probes show their result on hover, a per-location
  breakdown and a probe table laid out as on the website, with each probe's resolved address and, for HTTP, the
  response size, and each probe's details and raw output. Stop a run from the Run button, or run the form again on the
  latest run's probes. Share a result as a link, its measurement ID, a CLI command or Markdown, or save its JSON.
- **History.** Every run is kept on this Mac, with search, a source filter, pinning, undoable deletion, export and
  sharing; choose how long runs are kept in Settings. Tag a run or a schedule with coloured tags picked from those in
  use, and add a note, right under its header, while it runs or later. Run a kept measurement again from the same
  locations or on the same probes.
- **Account.** Sign in with your Globalping account in the browser, or with a dashboard API token, for a higher
  hourly allowance, more probes per measurement and credits.
- **Menu bar.** A quick measure in the menu bar, opened from any app with a global shortcut, and an option to open
  Globalping at login.
- **Schedules.** Run a measurement every 5 minutes to 24 hours, with alerts for packet loss, latency, HTTP status,
  changed DNS answers and failed runs, and a trend of each schedule's results.
- **Appearance.** Follow the system's light or dark appearance, or keep one, in Settings.
- **Welcome.** Opening Globalping brings its window in with a brief animation: the logo turns into place and the
  screen settles in, or simply fades in with Reduce Motion.
- **Updates.** Globalping checks for updates and installs them with Sparkle.
- **Accessibility.** VoiceOver labels, actions and audio graphs, full keyboard navigation, and support for Reduce
  Motion and Increase Contrast.

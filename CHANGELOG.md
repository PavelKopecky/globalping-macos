# Changelog

## Unreleased

- **Results.** The Probes card has a search field, which ⌘F focuses: it narrows the table and the raw output to the
  probes whose place, network, ASN, country, continent or output contains every word you type, shows how many of them
  match, and marks the words it found.
- **Results.** An HTTP probe that could not resolve the target's name now says "Could not resolve" with the name, as
  ping, traceroute and MTR probes do, instead of Node's "queryA ENOTFOUND" message.
- **Results.** A comparison's figures that read the same, such as 12 ms for both targets, no longer show a difference
  of 1 ms between them when one of them was exactly halfway, such as 12.5 ms.
- **Menu bar.** When this hour's tests are used up, the panel no longer grows wider than its window and cuts off its
  edges: the Tests line leaves the credits to their own row and wraps when it is long.
- **Settings.** The Settings window now uses Globalping's own page, cards and colours, like its other windows, instead
  of the system's grey sections, which its dropdowns didn't match.
- **Results.** The probe map's sea is deep navy again in dark mode, so the continents stand out from it instead of
  blending into a grey sea, and both appearances have a stronger land colour with Increase Contrast.
- **Appearance.** Dropdowns, such as the Appearance setting itself, now draw their choices in the app's appearance when
  it differs from the Mac's, instead of light text on a light panel or dark text on a dark one.
- **Schedules and tags.** Clicking outside a field in the schedule editor or the Tags sheet now ends editing, as it
  does on every page.
- **Schedules.** Pointing at a schedule's trend now marks the run under the pointer on both charts and shows a card
  with its time, median, fastest to slowest, packet loss and whether it had problems; where the trend merges runs, it
  shows the time they cover and how many runs had problems. Over a time the schedule didn't run, it shows nothing.
- **Results.** Pointing at a bar of the latency distribution now shows its range and how many probes it counts, and
  pointing at a line of the latency by hop chart brings it forward with its probe, the hop and its latency. The HTTP
  phase bar in the probe table now shows the time of each phase in its tooltip, which it never did.
- **History.** Opening another run from "Runs of this measurement" now keeps the page where it was scrolled and
  fades only the results to the other run's, instead of jumping to the top and briefly emptying the page. The open run
  is checked, without separator lines around it, and the list sits evenly in its card.
- **Results.** Probes at the same place on the map, such as several in one city, now share a card that lists each
  probe's network and result, worst first, instead of showing only one of them, and clicking their dot pins a card
  that scrolls through all of them. Their dot takes the colour of the worst result.
- **Results.** A comparison's headline now gives the median of the per-probe differences between the targets, such as
  "faster on 2 of 3 probes · median 12 ms faster", instead of the difference between each target's own median, which
  could make the faster target look slower or far faster than it was at most probes.
- **Schedules.** A schedule's trend now breaks its line, band and packet loss where the schedule didn't run, such as
  while the Mac slept or Globalping was closed, instead of drawing a straight line across the gap as if it had data.
- **Schedules.** A schedule's trend now draws only runs of its current measurement type, so after changing a ping
  schedule to HTTP its earlier ping figures no longer appear under HTTP labels. For a comparison, the trend's captions
  and VoiceOver now name the first target, whose figures are the ones it shows.
- **Locations.** Location suggestions now load again when they are more than three hours old, so they follow the
  probes that come and go while Globalping stays open, and a failed load keeps the current suggestions instead of
  removing them.
- **Results.** You can now finish a measurement that stopped early, because you stopped it or its results stopped
  updating: Finish gets the rest of the results Globalping went on measuring, without running it again or using tests,
  and saves them with the run in History. When Globalping no longer has them, it says so and keeps what was saved.
- **Run Again.** "From the Same Locations" is now unavailable for a run on the same probes as an earlier one that was
  stopped or failed before any results came in, whose locations aren't known, instead of doing nothing.
- **Sharing.** Save JSON of a comparison now always writes an array with each target in order and `null` for a target
  without results, instead of only the first target's measurement, and Copy CLI Command waits until every target has
  results. A JSON file that could not be saved now shows a message instead of failing silently.
- **Schedules.** The editor now warns when one run of a schedule needs more tests than the hourly allowance, such as a
  daily run on 500 probes and two targets, which spends credits or is refused even though the hourly average fits.
- **History.** When Globalping can't open the history on this Mac, History and Schedules now say so, and that
  measurements and schedules added until you quit won't be kept, instead of showing empty as if everything was deleted.
- **Schedules.** When Globalping can't read your saved sign-in from the keychain, such as after denying it access,
  schedules wait for you to sign in again or sign out, with one notification, instead of running without your account
  and pausing those over its probe limit. The Account screen now offers Sign Out in that state.
- **Schedules.** A run whose probes could not measure packet loss, latency or HTTP status (for example every probe
  failed, or a ping lost every packet so there is no latency), or whose compared second target could not be measured,
  no longer announces that the schedule is back to normal: those alerts stay as they were.
- **Schedules.** "DNS answers changed" no longer alerts when a schedule moves to new probes after some were offline,
  or when the compared second target could not be measured: new probes start a new baseline, and a run that missed a
  target keeps the previous verdict.
- **Schedules.** A schedule made from an HTTP comparison keeps each target's own URL, so both targets no longer run
  with the first one's protocol, port, path and query.
- **Sharing.** The CLI command of an HTTP comparison gives each target its own URL, and the Markdown keeps both targets
  of a comparison even on the same host, titling each with its URL.
- **New Measurement.** An HTTP target given as a URL with an IP address no longer offers an IP version, which the API
  rejects for IP targets.
- **Schedules.** Saving a schedule now refuses a packet loss threshold above 99 %, which could never alert, a latency
  threshold below 1 ms, which would alert on every run, and a custom interval outside 5 minutes to 24 hours, with a
  message below the field. The custom interval's arrows now stop at 24 hours.
- **Number fields.** Pasting a huge number into a number field, such as the probe count, no longer crashes Globalping.
- **History.** Choosing a shorter "Keep measurements" period on a large history no longer freezes Globalping while the
  older measurements are deleted.
- **Accessibility.** When Run or saving a schedule is refused because of a field, VoiceOver now reads out the first
  field's problem with the field's name, and each field reads its problem along with its name, instead of saying
  nothing.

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

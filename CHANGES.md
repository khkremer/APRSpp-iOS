# Release notes

APRS++ for iOS, by build. Each build is tagged in git (`build-<version>-<build>`), so the source of any build
given out can be found. Upstream changes are in APRS++'s release notes on https://aprs.linology.tech.

## 0.2.0 (9), not uploaded yet

- Swiping the app away now keeps it off. iOS could start the app again by itself later, probably because its location
  session was still open; the app then ran in short wake-ups and asked to be opened. It now ends the session when it's
  closed, and if iOS starts it all the same, it turns nothing on until you open it. After a phone restart or an app
  update it still asks to be opened. An emergency beacon isn't stopped by this.
- After Quit the app stays stopped until you tap Start APRS++. Before, opening it started everything again when iOS
  had ended the app in the meantime, also by a stray tap on the icon or the widget.
- The note "Radio didn't answer the device-info request; is its KISS TNC still on?" no longer appears when the
  connection had just dropped.
- Diagnostics report: the widget line shows since when it counts and what the updates were for.

## 0.2.0 (8), TestFlight public beta, 2026-12-23

Follows APRS++ 1.0.12 (which includes 1.0.11).

- Weather stations show what the weather is doing there (rain, snow, storm, wind, fog, freezing, hot, night,
  sun) on the map, the station list, the status line and the widget. Station pages: touch a weather chart to see
  that report; a rain chart; sunlight and snow from stations that send them. (APRS++ 1.0.12)
- A TNC on the network (KISS over TCP: Dire Wolf, Graywolf) as the radio. (APRS++ 1.0.12)
- Keep the screen on, and map colors (keep the map light or dark apart from the phone). (APRS++ 1.0.11, 1.0.12)
- The station list remembers its sort and filter. (APRS++ 1.0.12)
- Objects can be sent a set number of times (once, twice…). (APRS++ 1.0.12)
- New widget: the nearest weather, friends with distance and when they were heard, a large size; the
  emergency button is now only in the app. (APRS++ 1.0.11)
- After iOS restarted the app in the background (a phone restart, for example), the app took itself to be on
  screen and updated the widget far too often. Fixed.
- The app asked iOS to redraw the widget about every 30 seconds in the background, also when nothing had changed,
  which can use up what iOS allows in a day (0.1.1 and earlier too). Fixed.
- Widget: with weather, a message and several friends the medium size was too full and lost its status line; it
  now lists as many friends as fit.
- When iOS restarted the app in the background, a notification asks to open it once: until then iOS doesn't let it
  use location, so beacons stop and messages come late.
- Settings and the Diagnostics report show the build number with the version.
- Behind the scenes: history, widget and memory log moved out of the engine; the minute history save no longer
  redraws the map.

## 0.1.1 (4), TestFlight public beta, 2026-12-21

Follows APRS++ 1.0.10, like build 3.

- Receiving with Bluetooth radios in radio protocol mode (UV-PRO, GA-5WB, VR-N76 and relatives): the app never
  asked the radio to pass on what it hears, as APRS++ does when it connects. With a GA-5WB no received packet
  reached the app. Fixed.
- The Radio screen and the Diagnostics report warn when the radio's KISS TNC is on but Connection is set to Radio
  protocol, which needs it off.
- Settings changed on the radio while it's connected now show in the app within a minute, and choosing an APRS
  channel in the app no longer sets them back.
- Show on map could open in the middle of the ocean, zoomed out to the whole world, when a tracker had sent 0,0
  (no GPS fix) or another wrong position within the last day. It now centers on the station, and 0,0 isn't added
  to tracks. It also shows the station when the map's filters would hide it.
- Map: Heard direct draws lines only to stations heard in the last half hour, and is on by default, as in APRS++
  for Android.
- "Heard direct" was sometimes wrong, on the map and on station pages, after the same station was also reported
  over the internet. Fixed.
- Settings > History > Show stations heard in the last (15 minutes to 3 days, or everything kept): older stations
  drop off the map and the list without being deleted; friends always show. As in APRS++ for Android.
- About links to the source code on GitHub (https://github.com/khkremer/APRSpp-iOS).

## 0.1.0 (3), TestFlight internal, 2026-12-17

Follows APRS++ 1.0.10.

- Quit: the power button at the right end of the status line, or Settings → Quit APRS++…, stops the radio,
  the internet, GPS, beacons, message retries and notifications. It asks first and warns about undelivered
  messages and a running emergency beacon (quitting ends it). iOS apps can't close themselves, so a stopped
  screen with Start APRS++ follows. (APRS++ 1.0.10)
- Station icons from the alternate symbol table are now right: LoRa APRS iGates show as iGates instead of
  ambulances, for example. (APRS++ 1.0.10)
- The user guide links to Michael's APRS++ guide and describes Quit.

## 0.1.0 (2), TestFlight internal, 2026-12-16

- The widget kept falling behind in TestFlight builds, because iOS allows a widget only a limited number of
  refreshes a day and the widget used them up on a 15-minute timer. It now refreshes when something changes
  (status, messages, friends on the air), and its "ago" time counts by itself.
- The Diagnostics report shows when the widget was last updated and how often, and any error writing its data.

## 0.1.0 (1), TestFlight internal, 2026-12-16

First build on TestFlight. Follows APRS++ 1.0.9. Changes from the builds run from Xcode before it:

- Memory: the app could use several GB in the background (iOS ended it while driving with CarPlay). The map
  no longer redraws on every message-queue check or while the app is off screen, and trails keep at most one
  point every 15 seconds (2,000 per station).
- A small status log (memory use, counts, connection state) for the Diagnostics report.
- When nothing can be sent, the Beacon button says why (APRS-IS state, callsign, the Send on setting).
- Privacy manifest for the App Store.

# APRS++ for iOS

An iOS port of [APRS++](https://aprs.linology.tech/source.html) by Michael N4MAH, an Android APRS app.
Ported by Karl Heinz Kremer, K5KHK.
On the phone the app is called APRS++.

Licensed under the GNU GPL version 3 or later, like APRS++ (see `LICENSE`), with an additional
permission from Michael N4MAH under section 7 to distribute it through the App Store and TestFlight
(see `NOTICE`). The conditions: the app is free, with no in-app purchases, subscriptions or advertising;
the source stays available under the GPL with that permission; and the About screen links to
aprs.linology.tech.

Michael keeps `core/` shared between Android, Ubuntu and iOS: send fixes to the ported core
(`Sources/APRSCore/`) back to him as changes to upstream `core/`.

## Layout

- `Sources/APRSCore/`: the APRS protocol layer, ported from APRS++ `core/` (Kotlin → Swift; 1.0.12 changed only the weather parser):
  AX.25, KISS, APRS parsing and building, Mic-E, messaging, SmartBeaconing, digipeating, weather and
  telemetry, service bots (Winlink, QRX, OTA, APSPOT, APRS2SOTA), the 1200-baud AFSK modem, and the
  BTECH/Benshi radio protocol (UV-PRO and relatives). No UIKit; it builds and tests on the Mac.
- `Tests/APRSCoreTests/`: the upstream unit tests, ported one for one, plus the upstream UV-PRO audio recording.
- The app follows APRS++ 1.0.12 (1.0.11 was never published as source; 1.0.12 includes it). The upstream releases are kept next to this repo in a local git repo,
  `../upstream/aprsplus` (one commit and tag per source tarball, from 1.0.6, the first version ported; not
  published). `docs/upstream-map.md` says where each upstream file ended up here.

## Following upstream

When a new APRS++ release comes out, download its source tarball from aprs.linology.tech/source.html, then:

    tools/upstream.sh import aprsplus-1.0.13-source.tar.gz   # commit + tag v1.0.13, then list what to check
    tools/upstream.sh diff v1.0.12 v1.0.13 core/              # the upstream diff (any upstream path)
    tools/upstream.sh check                                   # the map covers every upstream file

`changes` lists each changed upstream file with the files here that took it over. Port `core/` changes first and
run `swift test`. When done, set the `Ported:` line in `docs/upstream-map.md`, and add a row there for any new
upstream file.

## Build and test

    swift test                 # APRSCore and its tests, on the Mac
    xcodegen generate          # after adding or removing files in App/ (the .xcodeproj is not in git)
    xcodebuild -project APRSpp.xcodeproj -scheme APRSpp -destination 'generic/platform=iOS Simulator' build

The app: target `APRSpp`, shown on the phone as "APRS++", bundle ID `radio.k5khk.aprspp`. Sources are in `App/`;
the home-screen widget is the `APRSWidget` extension in `Widget/` (sharing `Shared/` through the App Group
`group.radio.k5khk.aprspp`). Our packets use the tocall APZKHK (APZ = experimental), not APRS++'s APZMHA.

What it does, as APRS++ does:
- Links: APRS-IS; Bluetooth LE radios and TNCs (KISS, or the BTECH/Radioddity/Vero radio protocol with battery,
  channels, the APRS channel, the radio's GPS); a Digirig or other USB audio interface as a sound-card modem (VOX).
  Routing (radio and/or APRS-IS), path, fill-in or wide digipeater.
- Messages: acks, retries, long messages, reply-acks, groups (ANSRVR), bulletins, RF groups, services with guided
  panels (Winlink with Keychain password, QRX, MAIL, OTA, spotting), nets, templates, tactical names, mute and block,
  notification reply and retry actions; messages to friends wait until they're heard.
- Friends: on-the-air and proximity alerts, followed over APRS-IS anywhere.
- Beacons: Mic-E, compressed or plain; by hand, fixed or smart (presets or custom speeds and rates, with GPS jitter
  ignored while standing still); position from the phone, the radio's GPS or a spot set on the map; emergency mode;
  who repeated the last beacon; objects placed on the map.
- Units: miles/°F or kilometres/°C, automatic from the phone's region or chosen in Settings.
- Stations: map with trails, routes and filters; a Stations list; station pages with track, weather charts, telemetry
  and packets; history kept for a set number of days (Application Support: history.json, messages.json, friends.json,
  objects.json).
- Background operation (location session, bluetooth-central with state restoration, audio for the modem), a widget,
  a diagnostics report.

What to check on the phone is listed in `TESTING.md`.

## Notes on the port

- An info field is kept as bytes (`[UInt8]`), and parsed as a Latin-1 string (one scalar per byte), as upstream
  does, so packets go back out byte for byte. `Sources/APRSCore/Text.swift` holds the small helpers that let the
  Kotlin string code port almost line for line (`sub`, `ktTrim`, `Rx` for regexes).
- `Ax25Frame.encode()` throws on a bad callsign (upstream throws IllegalArgumentException).
- `Aprs.objectInfo` takes a `Date`, not milliseconds.
- `Messaging.split` counts Unicode scalars where upstream counts UTF-16 units (they differ only for emoji).
- The test noise generator is SplitMix64 rather than java.util.Random, so the noise test uses different noise.

## iOS limits (versus Android)

Not possible on iOS: Bluetooth Classic (SPP) radios and TNCs, and Digirig PTT over the serial RTS line or the CM108 GPIO.
Works: APRS-IS, Bluetooth LE to the UV-PRO (radio protocol) and to BLE KISS TNCs, and a Digirig as a sound card with VOX
(or the Digirig Lite's VOX tone).
Not ported: offline maps (upstream draws Mapsforge files with osmdroid; SwiftUI's MapKit can't show other tiles, so this
would need an MKMapView rewrite with MBTiles), and the update check (it fetches upstream's Android APK version).

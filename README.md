# APRS-iOS

An iOS port of [APRS++](https://aprs.linology.tech/source.html) by Michael N4MAH, an Android APRS app.
Shown on the phone as APRS++ for now; the name may change.

Licensed under the GNU GPL version 3 or later, like APRS++ (see `LICENSE`).
For personal use only until the APRS++ author has been asked about App Store distribution.

## Layout

- `Sources/APRSCore/` — the APRS protocol layer, ported from APRS++ 1.0.6 `core/` (Kotlin → Swift):
  AX.25, KISS, APRS parsing and building, Mic-E, messaging, SmartBeaconing, digipeating, weather and
  telemetry, service bots (Winlink, QRX, OTA, APSPOT, APRS2SOTA), the 1200-baud AFSK modem, and the
  BTECH/Benshi radio protocol (UV-PRO and relatives). No UIKit; it builds and tests on the Mac.
- `Tests/APRSCoreTests/` — the upstream unit tests, ported one for one, plus the upstream UV-PRO audio recording.
- The upstream source is kept next to this repo, in `../upstream/aprsplus-1.0.6/` (not in git).

## Build and test

    swift test                 # APRSCore and its tests, on the Mac
    xcodegen generate          # after adding or removing files in App/ (the .xcodeproj is not in git)
    xcodebuild -project APRSpp.xcodeproj -scheme APRSpp -destination 'generic/platform=iOS Simulator' build

The app: target `APRSpp`, shown on the phone as "APRS++", bundle ID `radio.k5khk.aprspp`. Sources are in `App/`.
So far it works as an APRS-IS station: it receives (range filter on the phone's position), shows stations on a
map and packets in a list, and with sending turned on it messages (acks, retries, splitting long messages,
notifications) and beacons its position (Mic-E, compressed or plain; by hand, every N minutes or by smart
beaconing). Beacons only go out while the app is open, for now. Messages are kept in Application Support/messages.json.
Bluetooth LE radios (Settings → Radio): KISS (KissTNC, Mobilinkd, or a radio with its KISS TNC on) or the radio's own
protocol (BTECH UV-PRO, Radioddity GA-5WB, Vero VR-N76: packets plus battery, channels and the APRS channel).
Messages and beacons go out on the radio and/or APRS-IS (routing setting); our packets heard back through a
digipeater are noted. Bluetooth Classic radios and TNCs can't be used from iOS.
Background: with "Keep running in the background" on, location updates keep the app (APRS-IS, beacons,
retries) running; otherwise a connected radio still wakes it for packets (bluetooth-central, with state
restoration).
Our packets use the tocall APZKHK (APZ = experimental), not APRS++'s APZMHA.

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
Works: APRS-IS, Bluetooth LE to the UV-PRO (radio protocol) and to BLE KISS TNCs, and a Digirig as a sound card with VOX.

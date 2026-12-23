# TestFlight texts

Text to paste into App Store Connect (TestFlight tab) for the public beta. Fields in brackets are yours to fill in.
Each App Store Connect field allows 4,000 characters; these are well under.

## Steps

Internal testing (you and up to 100 team members; no review):
1. App Store Connect → Apps → + → New App: iOS, name "APRS++ for iOS", language English (U.S.), bundle ID
   radio.k5khk.aprspp, SKU APRSpp, full access. Then Pricing and Availability → untick China mainland (done
   2026-12-16): it needs a Security Assessment and an AIGC declaration filed in China, not practical for this app.
2. Xcode: scheme APRSpp, destination "Any iOS Device (arm64)", Product → Archive. In the Organizer: Distribute App →
   App Store Connect → Upload (automatic signing makes the distribution certificate and profiles).
3. Wait for the email that the build has processed (5 to 30 minutes). Export compliance is answered by
   ITSAppUsesNonExemptEncryption = NO in Info.plist.
4. TestFlight tab → Internal Testing → + group, add yourself, add the build. Install it with the TestFlight app.

Public beta (external testers, public link):
5. Do the list below first (source public, link in About, new build).
6. TestFlight tab → Test Information: paste the texts below (description, feedback email, URLs, review info).
7. External Testing → + group (e.g. "Public beta") → add the build → What to Test → Submit for Review
   (the first build takes a day or two; later builds of the same version are usually approved quickly).
   Submitted 2026-12-17 with build 3 (0.1.0 (3)); approved 2026-12-18.
   0.1.1 (4) submitted and approved 2026-12-21.
   0.2.0 (8) submitted 2026-12-23.
8. Once approved: in the group, Enable Public Link, set a tester limit, and share the link.
   Done 2026-12-18: https://testflight.apple.com/join/HM2pxR2m (limit 100 testers).

For 0.2.0 (8), a new version, so Apple reviews it again:
1. Xcode, on master: Product → Archive; check that the Organizer shows 0.2.0 (8), then Distribute App → App Store
   Connect → Upload.
2. TestFlight tab → Test Information: replace the Beta App Description and the review notes with the texts below. New
   in both: the TNC on the network, which is also why iOS now asks for the local network.
3. External Testing → Public beta → add build 0.2.0 (8) → paste What to Test for 0.2.0 (8) → Submit for Review.
4. Tag the uploaded commit `build-0.2.0-8`, then raise `CURRENT_PROJECT_VERSION` to 9. Steps 1 to 4 done 2026-12-23.
5. Once approved: `tools/update_web.sh` (the guide describes 0.2.0, so not earlier). The public link stays the same.

Before the first external build:
- Done (2026-12-17): the source is public at https://github.com/khkremer/APRSpp-iOS and linked from the About screen
  (N4MAH's permission requires the source to stay available under the GPL; see `NOTICE`).
- Done: the user guide and privacy policy are online at https://khk.net/apps/aprspp/ (from `docs/site/`;
  republish after changes with `tools/update_web.sh`, which is not in git). Their contact address is aprspp@khk.net (alias set up 2026-12-17).
- Raise `CURRENT_PROJECT_VERSION` in `project.yml` after every upload, then `xcodegen generate`; tag the uploaded
  commit `build-<version>-<build>` and add the build to `CHANGES.md` (its notes are the start of What to Test).
- Once the app is on the App Store (or the public TestFlight link is open), send Michael N4MAH the link: he offered to
  put it on aprs.linology.tech.

---

## Test Information → Beta App Description

APRS++ for iOS is a free APRS station for iPhone: messages that tell you they arrived, friends, a map of the
stations around you, position beacons and objects, and services such as Winlink email and store-and-forward.
It works through a radio and/or the internet (APRS-IS):

- Bluetooth LE radios with the BTECH/Benshi protocol: BTECH UV-PRO, Radioddity GA-5WB, Vero VR-N76 and relatives
- Bluetooth LE KISS TNCs
- KISS TNCs on your network, such as Dire Wolf or Graywolf on a Raspberry Pi
- Any radio through a Digirig or other USB audio interface (VOX keying)
- APRS-IS over the internet, with no radio at all

It is the iOS port of APRS++ for Android by Michael N4MAH, ported by Karl Heinz Kremer, K5KHK. It is free software
under the GNU GPL, published with Michael's permission. The app costs nothing and has no ads, in-app purchases,
account or tracking.

Listening needs no licence: leave the callsign empty and the app shows a receive-only feed from APRS-IS.
Sending, on the radio or through the internet, needs an amateur radio licence.

User guide: https://khk.net/apps/aprspp/
Source code: https://github.com/khkremer/APRSpp-iOS

## Test Information → Feedback Email

aprspp@khk.net

## Test Information → Marketing URL (optional)

https://khk.net/apps/aprspp/

## Test Information → Privacy Policy URL

https://khk.net/apps/aprspp/privacy.html

## Beta App Review Information

- Sign-in required: No
- Contact: Karl Heinz Kremer, aprspp@khk.net, phone: enter it in App Store Connect only (this file is public)

Review notes:

    APRS++ is an amateur radio APRS app (Automatic Packet Reporting System). Sending needs an amateur radio
    licence, but the app can be reviewed without a licence or a radio:

    1. Open the app and allow location ("While Using").
    2. Leave the callsign in Settings empty. Under Settings > APRS-IS, "Connect to APRS-IS" is on by default;
       Status shows "Connected" after a few seconds. This is a receive-only feed from the public APRS-IS
       network (rotate.aprs2.net, TCP port 14580).
    3. The Map tab shows nearby stations (cars, homes, weather stations, digipeaters); tap one for its details,
       track, weather and packets. The Stations and Packets tabs list what was received.

    Messaging, beacons and the radio need a licensed callsign and are not needed for the review. Bluetooth is
    used only to connect to the user's own radio or TNC; the local network only if the user enters the address
    of their own TNC (Settings > Radio > Radio type > TNC on the network); the microphone only for a USB
    audio interface (Digirig) connected to a radio. Location is used to show nearby stations and, only when
    the user turns beaconing on, to send the user's position to the APRS network, which is public.

    Background modes: "location" keeps the station running with the screen off (receiving, message retries,
    position beacons while driving) when the user turns on Settings > Keep running in the background; it
    uses "While Using" permission with the blue location indicator. "bluetooth-central" keeps the connection
    to the user's radio. "audio" is for the audio interface: the app decodes and sends packets as audio
    tones through a cable to the radio (Digirig), also with the screen off.

    The app is free, with no purchases, ads or accounts. It is the iOS port of the GPL-licensed Android app
    APRS++ (https://aprs.linology.tech), published with the author's permission.

## Export compliance

`ITSAppUsesNonExemptEncryption` is false in Info.plist, so App Store Connect doesn't ask.

---

## What to Test (per build)

0.2.0 (8) (public beta):

    This version adds the features of APRS++ 1.0.11 and 1.0.12 for Android.

    New:
    - Weather stations show a picture of their weather (rain, snow, wind, sun...) on the map and in the
      station list. On a station's page, touch a weather chart to see that report.
    - Use a TNC on your network as the radio: Settings > Radio > Radio type > TNC on the network (KISS over
      TCP, for example Dire Wolf or Graywolf). iOS asks for access to your local network the first time.
    - Settings > Map and screen: keep the screen on, and keep the map light or dark.
    - Objects can be sent once, a set number of times, or until you remove them.
    - The Stations tab remembers its sort order and filter.
    - The Home Screen widget shows the nearest weather and friends with their distance, and has a large size.
      The emergency button is now only in the app.
    - After your phone restarts, a notification asks you to open the app once. Until then iOS does not let it
      send beacons, and messages can come late.
    - Settings and the diagnostics report show the build number.

    Fixed:
    - The widget asked iOS for far too many updates and could stop updating later in the day.

    Please try:
    - The widget in all three sizes. Is anything cut off? Does it still update in the evening?
    - Weather pictures: do they match the weather outside, also at night?
    - Place an object that is sent 2 times, and one that is sent until you remove it. Does each do that?
    - With Settings > Keep running in the background on, restart your phone with the radio on, unlock it and
      wait a few minutes. Does the notification appear? iOS only starts the app by itself if it was connected
      to a Bluetooth radio.
    - If you have Dire Wolf, Graywolf or another KISS TNC on your network: does the app connect, and does it
      reconnect after you restart the TNC?

    To send feedback, take a screenshot in the app and share it through TestFlight, or write to
    aprspp@khk.net. For radio problems, please include the diagnostics report (Settings > Diagnostics report >
    Share). It contains your callsign and position.

0.1.1 (4) (public beta):

    If you use a UV-PRO, GA-5WB, VR-N76 or a related radio over Bluetooth, please install this build: with
    Connection set to Radio protocol, build 3 could miss everything the radio received.

    Fixed:
    - Receiving with these radios in Radio protocol mode.
    - "Show on map" could open in the middle of the ocean, zoomed out to the whole world.
    - "Heard direct" was sometimes shown for stations that were not heard directly.

    New:
    - The Radio screen warns if the radio's KISS TNC is on while Connection is set to Radio protocol. The two
      have to match.
    - Settings > History > "Show stations heard in the last": hides older stations without deleting them.
    - Heard direct is now on by default. It draws a green line to each station your radio heard without a
      digipeater in the last 30 minutes. It does not hide any stations.

    Please try:
    - Your Bluetooth radio: do packets from other stations show up in Packets, marked RF? Please tell us your
      radio model and whether Connection is set to Radio protocol or KISS, also if everything works.
    - Turn the radio off and on again. Does it reconnect, and does it still receive afterwards?
    - Change a setting on the radio, then choose another APRS channel in the app (Settings > Radio). Does the
      radio keep your setting?
    - Open a moving station and tap Show on map. Does the map center on the station?

    To send feedback, take a screenshot in the app and share it through TestFlight, or write to
    aprspp@khk.net. For radio problems, please include the diagnostics report (Settings > Diagnostics report >
    Share). It contains your callsign and position.

Build 3 (internal):

    New in this build (from APRS++ 1.0.10):
    - Quit: the power button at the right end of the status line, or Settings > Quit APRS++... It asks
      first, then stops the radio, the internet, GPS and beacons and shows a Start button. Does the radio
      disconnect and the blue location indicator go away? Does Start bring everything back?
    - Station icons from the alternate symbol table: LoRa iGates should no longer show as ambulances.


First external build:

    Thanks for testing APRS++ for iOS! To send feedback, take a screenshot in the app and TestFlight offers to
    send it with your comment. When something isn't working, also email the diagnostics report to
    aprspp@khk.net (Settings > Diagnostics report > Share).

    Please try:
    - Setup: your callsign with SSID, "Allow sending", and APRS-IS. Does the status line show what's connected?
    - Your radio over Bluetooth (UV-PRO, GA-5WB, VR-N76 and relatives, or a KISS TNC): connecting, reconnecting
      after the radio is switched off and on, battery, the APRS channel, the radio's GPS.
    - A Digirig or other USB audio interface with VOX: receiving, and sending without clipped packets.
    - Messages: sending, delivery ticks, retries, replying from the notification, groups and bulletins.
    - Beacons: fixed, smart and custom. After tapping Beacon on the map, does it list the digipeaters that
      repeated you?
    - Running in the background with the screen locked: are messages still received and beacons still sent?
    - The Home Screen widget.
    - The map: trails, tapping stations, long-press to set your position or place an object.

    Known gaps: no offline maps (the map uses Apple Maps), no Bluetooth Classic radios or TNCs, and a Digirig
    keys the radio by VOX only.

## Public link: text to post (forums, groups.io, club lists)

Until 0.2.0 is approved, leave out "KISS TNCs on your network (Dire Wolf, Graywolf)": 0.1.1 doesn't have it.

    APRS++ for iOS public beta

    APRS++, N4MAH's free APRS app for Android, now has an iPhone version, and the public beta is open on
    TestFlight. It works with Bluetooth LE radios (BTECH UV-PRO, Radioddity GA-5WB, Vero VR-N76 and relatives),
    Bluetooth LE KISS TNCs, KISS TNCs on your network (Dire Wolf, Graywolf), a Digirig, or just the internet
    (APRS-IS). It's free and open source, with no ads and no account.

    Join from your iPhone: https://testflight.apple.com/join/HM2pxR2m
    User guide: https://khk.net/apps/aprspp/
    Source code: https://github.com/khkremer/APRSpp-iOS

# TestFlight texts

Text to paste into App Store Connect (TestFlight tab) for the public beta. Fields in brackets are yours to fill in.
Each App Store Connect field allows 4,000 characters; these are well under.

Before the first external build:
- Make the GitHub repository public and add its link to the About screen (N4MAH's permission requires the source
  to stay available under the GPL; see `NOTICE`).
- Put the privacy policy and the user guide online and enter their URLs below. The pages are in `docs/site/`
  (same style as the QuiskRemote pages at khk.net/apps/); upload the whole folder, for example to
  khk.net/apps/aprspp/. Their contact address is aprspp@khk.net.
- Raise `CURRENT_PROJECT_VERSION` in `project.yml` for every upload, then `xcodegen generate`.
- Once the app is on the App Store (or the public TestFlight link is open), send Michael N4MAH the link: he offered to
  put it on aprs.linology.tech.

---

## Test Information → Beta App Description

APRS++ for iOS is a free APRS station for iPhone: messages that tell you they arrived, friends, a map of the
stations around you, position beacons and objects, and services such as Winlink email and store-and-forward.
It works through a radio and/or the internet (APRS-IS):

- Bluetooth LE radios with the BTECH/Benshi protocol: BTECH UV-PRO, Radioddity GA-5WB, Vero VR-N76 and relatives
- Bluetooth LE KISS TNCs
- Any radio through a Digirig or other USB audio interface (VOX keying)
- APRS-IS over the internet, with no radio at all

It is the iOS port of APRS++ for Android by Michael N4MAH, ported by Karl Heinz Kremer, K5KHK. Free software
under the GNU GPL, published with Michael's permission. Free, with no ads, no in-app purchases, no account and no tracking.

Listening needs no licence: leave the callsign empty and the app shows a receive-only feed from APRS-IS.
Sending, on the radio or through the internet, needs an amateur radio licence.

User guide: [USER GUIDE URL]
Source code: [GITHUB URL]

## Test Information → Feedback Email

[YOUR EMAIL]

## Test Information → Marketing URL (optional)

[USER GUIDE URL, or leave empty]

## Test Information → Privacy Policy URL

[PRIVACY POLICY URL]

## Beta App Review Information

- Sign-in required: **No**
- Contact: [YOUR NAME, PHONE, EMAIL]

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
    used only to connect to the user's own radio or TNC; the microphone only for a USB audio interface (Digirig)
    connected to a radio. Location is used to show nearby stations and, only when the user turns beaconing on,
    to send the user's position to the APRS network, which is public.

    The app is free, with no purchases, ads or accounts. It is the iOS port of the GPL-licensed Android app
    APRS++ (https://aprs.linology.tech), published with the author's permission.

## Export compliance

`ITSAppUsesNonExemptEncryption` is false in Info.plist, so App Store Connect doesn't ask.

---

## What to Test (per build)

Build 1:

    Thanks for testing APRS++ for iOS! Send feedback with a screenshot from TestFlight (take a screenshot in the
    app), or send the report from Settings > Diagnostics report > Share when something isn't working.

    Please try:
    - Setup: your callsign with SSID, "Allow sending", and APRS-IS. Does the status line show what's connected?
    - Your radio over Bluetooth (UV-PRO, GA-5WB, VR-N76 and relatives, or a KISS TNC): connecting, reconnecting
      after the radio is switched off and on, battery, the APRS channel, the radio's GPS.
    - A Digirig or other USB audio interface with VOX: receiving, and sending without clipped packets.
    - Messages: sending, delivery ticks, retries, replying from the notification, groups and bulletins.
    - Beacons: fixed, smart and custom; "who heard you".
    - Running in the background with the screen locked: are messages still received and beacons still sent?
    - The home-screen widget.
    - The map: trails, tapping stations, long-press to set your position or place an object.

    Known gaps: no offline maps (the map uses Apple Maps), no Bluetooth Classic radios or TNCs, and a Digirig
    keys the radio by VOX only.

## Public link: text to post (forums, groups.io, club lists)

    APRS++ for iOS public beta

    APRS++, N4MAH's free APRS app for Android, now has an iPhone version, and the public beta is open on
    TestFlight. It works with Bluetooth LE radios (BTECH UV-PRO, Radioddity GA-5WB, Vero VR-N76 and relatives),
    Bluetooth LE KISS TNCs, a Digirig, or just the internet (APRS-IS). Free, no ads, no account, open source.

    Join from your iPhone: [PUBLIC LINK]
    User guide: [USER GUIDE URL]

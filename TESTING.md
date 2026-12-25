# Things to test on the phone

What the unit tests (`swift test`) can't check: the app on a phone, with real radios and real APRS traffic. Tick items
off as they're confirmed; note anything odd beside the item. Newest features are at the end of each section.

Run `xcodegen generate` before building whenever files were added.

## Basics
- [ ] Settings: callsign with SSID survives leaving and coming back to Settings, and an app restart
- [ ] APRS-IS connects; status bar shows "Connected (verified)" with your passcode, "receive only" without
- [ ] Stations appear on the map around you; tapping one shows its details
- [ ] Packets tab lists traffic; search and the raw-line switch work
- [ ] Range change in Settings changes what arrives (filter updated without reconnecting)

## Messages (APRS-IS)
- [ ] Send a message to another station; it shows "sent", then "delivered ✓" when acked
- [ ] A message to an unreachable station retries (try 1…6), then "not delivered"; hold → Send again works
- [ ] "Stop trying" from the hold menu
- [ ] Incoming message: notification when the app is in the background or another conversation is open; badge count
- [ ] Tapping the notification opens the conversation
- [ ] "?APRSP" from another station is answered with a beacon (if "Answer position requests" is on)
- [ ] Long text splits into parts "(1/2)" and they arrive in order
- [ ] Swipe to delete a conversation

## Beacons
- [ ] Beacon button sends a position (check on aprs.fi): Mic-E, compressed and plain formats
- [ ] Symbol and comment show correctly on aprs.fi
- [ ] Fixed-interval beacons go out at the set interval
- [ ] Smart beaconing while driving: faster at speed, extra beacons on turns, slow when parked

## Bluetooth radio: GA-5WB (radio protocol)
- [ ] Choose radio lists the GA-5WB (without "Show all"); note the name it shows
- [ ] First connection with the radio in pairing mode; iOS asks to pair; status becomes Connected
- [ ] Log shows "firmware …, N channels, battery …%"; status bar shows battery
- [ ] Radio screen shows firmware, battery, the radio's own beacon, the channel list
- [ ] APRS channel picker: choose a channel; log says "APRS now goes out on …"; the radio really uses it
- [x] 2026-12-21: Packets heard on RF appear with "RF" (map, Packets)
- [ ] Beacon on RF: the radio transmits; a digipeater repeats it; Beacon alert says "Repeated by …"
- [ ] Message on RF: shows "heard digipeated" when a digi repeats it, "delivered ✓" on the ack
- [ ] Incoming RF message is acked on RF
- [ ] Note in the log about INCORRECT_STATE (expected once) — and the packet still goes out
- [ ] Routing: "Radio only", "APRS-IS only", "Radio first" each send where they say
- [ ] Path setting (e.g. WIDE1-1 only) appears in the sent packet

## Bluetooth radio: KISS
- [ ] KissTNC is listed as "KISS TNC" and connects with KISS
- [ ] GA-5WB with its KISS TNC on, connection set to KISS: receives and sends
- [ ] Choosing the wrong type gives a clear log message ("no … Bluetooth service; try …")

## Radio connection life
- [ ] Turn the radio off: status "Waiting for the radio"; turn it on: reconnects by itself
- [ ] Same with the app in the background (lock the phone), then check the log
- [ ] Radio's own app open at the same time: what happens (expected: one app at a time)

## Background
- [ ] "Keep running in the background" on: blue location pill; APRS-IS messages still arrive with the phone locked
- [ ] Timed/smart beacons continue with the phone locked (check aprs.fi)
- [ ] Setting off: no pill; an RF message via the radio still wakes the app and notifies
- [x] 2026-12-21, seen with an iOS update at about 22:30: after the phone restarted, iOS started the app in the background by itself and the radio and APRS-IS reconnected
- [ ] But until the app was opened (05:32) it only ran in short wake-ups, 3 to 21 minutes apart: no beacons (the iGate heard none from 22:14 to 05:32), no position. With "While Using" location permission iOS doesn't let it start location in the background. Now a notification asks to open the app
- [x] Simulator, 2026-12-22 (background start imitated): the notification appears after 5 s, silent, with sound during an emergency beacon; opening the app removes it; none after a normal launch, after leaving the app within 5 s, or with "Keep running" off
- [x] 2026-12-22, build 6 on the phone: after a restart iOS started the app by itself and the notification came; 10 s after opening the app the iGate heard a beacon
- [x] 2026-12-21: before the update, 6 hours without a restart: APRS-IS stayed connected, memory level (about 290 MB; 147 MB after the restart), the radio reconnected by itself in the background (21:23), beacons every 10 minutes on the iGate
- [x] 2026-12-22, build 6, 2 hours in the background, walking in and out of Bluetooth range: no restart, APRS-IS connected all the time, radio connected 101 of 116 minutes and back by itself after all five dropouts; all 23 packets the iGate heard from two other radios while the radio was connected arrived (2 more fell into dropouts); memory 142-231 MB in the background

## Groups, bulletins, RF groups
- [ ] Join an ANSRVR group (e.g. a test group); "J GROUP" is sent and acked by ANSRVR; member time shows
- [ ] Post in the group: goes out as "CQ GROUP text"; others' posts arrive in the group room with their callsign
- [ ] "Who's in it" (roll call) and Leave
- [ ] Bulletins heard nearby collect under Bulletins (no notification); repeats not duplicated
- [ ] RF group: add your club's name; posts to that name on RF appear; your post goes out twice on RF only
- [ ] Mute a conversation: no notifications; bell-slash in the list
- [ ] Block a station: its messages ignored; unblock in Settings → Messages
- [ ] Long messages "Automatic": after a station sends you a long one, your counter shows /200 for it

## Services, nets, templates
- [ ] Messages menu (☰) → Services: tapping an example opens the conversation with it in the box
- [ ] Service conversations show their name in the title (e.g. "WXBOT · Weather forecast")
- [ ] WXBOT / REPEAT / WHO-IS answer (sanity check that services reply over APRS-IS and RF)
- [ ] Winlink panel: Set password → Log in: the challenge is answered automatically and mail is listed
- [ ] Winlink: Read 1, New email (lines arrive in order, /EX last), One-line email, Log out
- [ ] Winlink wrong password: a log note, no repeated automatic answers
- [ ] QRX panel: Register, Check; with "Deliver automatically" on, "RLY ALL" goes when QRX says messages wait
- [ ] MAIL panel: leave a message for a callsign; "Check my mail"; automatic delivery adds APMAIL to the beacon comment
- [ ] OTA panel: Who's on the air; Chase a host → the bot asks for a position and the app beacons by itself
- [ ] Spot yourself: POTA test spot (Test only on) gets APSPOT's answer
- [ ] Nets: #APRSThursday opens the HOTG group room with "hello from <grid>"
- [ ] Templates button (left of the text box): built-in and your own templates (Edit my templates)

## Friends, tactical names, emergency
- [ ] Add a friend (☰ → Friends → +): base call follows all SSIDs; "only this callsign" follows one
- [ ] Friend list shows on-air dot, last heard, how (radio/internet), distance
- [ ] Friends are followed over APRS-IS wherever they are (b/ filter): a distant friend appears
- [ ] "Friend on the air" notification after the silence time (Settings → Friends); bell off silences one friend
- [ ] Proximity: "Friend nearby" when a friend comes within the chosen miles (once, re-armed after they leave)
- [ ] Station page: Friend switch, "Ask for its position now" (sends ?APRSP; their beacon arrives)
- [ ] Message to a friend that runs out of tries: "goes again when they're heard", and it does
- [ ] Failed message to a non-friend: notification; re-sent when heard (Settings → Messages switch)
- [ ] Tactical name on a station's page: shows on the map page title, in Messages and notifications
- [ ] Settings → Friends → Tactical names → Share: TACTICAL message goes out; another APRS++ offers to use them
- [ ] Emergency (Settings): confirmation, red banner on the map, Mic-E EMERGENCY beacons each minute (check aprs.fi); tap the banner to end → a normal beacon
- [ ] Another station's emergency beacon: "🚨 Emergency" notification (at most every 10 minutes per station)

## Stations, history, map
- [ ] Stations tab: search, Newest/Nearest, Radio/Weather filters; friends ⭐ at the top
- [ ] Station page tabs: Overview (route "Via …", grid, distance, status), Track, Weather charts, Telemetry, Packets
- [ ] Station page: Show on map (switches to Map and zooms to the track), Navigate, QRZ, aprs.fi links
- [ ] Weather station: wind/temperature/pressure charts fill in over a few hours
- [ ] A telemetry station (with PARM/UNIT/EQNS): named, scaled values
- [ ] (Heard direct seen working 2026-12-21) Map chips: Trails (blue lines for moving stations), Heard direct (on by default: green lines to RF stations heard direct in the last half hour; nothing is hidden), Radio only
- [ ] Tapping a station draws its route (orange dashes): through the digipeaters to you, or to its iGate
- [ ] Quit and relaunch: stations, tracks and the packet list are still there
- [ ] Settings → History: keep-days stepper; Clear stations and packets / everything

## Position source, digipeater, objects
- [ ] Long-press the map → "Set my location here": purple pin; Settings → Position shows "Set on the map"; beacons use that spot
- [ ] Settings → Position → Phone GPS goes back to GPS
- [ ] Radio GPS (radio protocol): Settings → Radio → "Radio's GPS" switch turns it on/off (check the radio's menu); "GPS fix" shows locked outdoors
- [ ] Position source "Radio GPS": beacons use the radio's fix (move the phone away from the radio's spot, or compare on aprs.fi); falls back to the phone without a fix
- [ ] Digipeater Fill-in: a handheld with WIDE1-1 nearby gets relayed (Packets shows TX RF with your call in the path); relay count rises
- [ ] Digipeater doesn't relay the same packet twice, nor our own
- [ ] Long-press → Place an object: appears on aprs.fi as an object; orange-ringed on our map; re-sent at the interval
- [ ] Objects chip → swipe Remove: killed reports go out (3, 30 s apart) and it disappears from aprs.fi
- [ ] Object with an expiry: removed by itself at that time

## Notifications, retries, weather bar, diagnostics
- [ ] Long-press an incoming-message notification → Reply: the reply is sent and the conversation is marked read
- [ ] "Not delivered" notification buttons: Retry now / Retry when heard / Stop each do what they say
- [ ] Settings → Messages: first-retry wait (10/30/60 s) and copies (3/6/10) change the retry timing
- [ ] Status bar weather line: nearest report (temperature, wind, distance, age); off in Settings → History
- [ ] Settings → Diagnostics report: Run, Copy, Share; radio section filled when the GA-5WB is connected
- [ ] Settings → About: links open

## Sound-card modem (Digirig)
- [ ] Settings → Radio → Radio type "Audio interface (Digirig)": microphone permission asked; log names the audio route (USB device → USB device)
- [ ] Input level meter moves with the radio's audio; "packet" shows while one is heard; packets appear with "RF"
- [ ] Radio on VOX: a beacon keys the radio and is heard (another radio, or aprs.fi through an iGate); adjust TX delay if the start is cut
- [ ] Digirig Lite with "VOX (tone on the right channel)": keys without the radio's VOX
- [ ] Test tone: 3 s alternating tones; set the transmit level for a clean signal
- [ ] Unplug/replug the interface: the modem restarts on the new route
- [ ] Phone locked: still receives (audio background mode)

## Widget
- [x] Building to the phone: Xcode's automatic signing registers the App Group (group.radio.k5khk.aprspp) for both targets. If it says "PLA Update available", accept the new Program License Agreement at developer.apple.com, then restart Xcode
- [ ] Add the APRS++ widget (small and medium): radio/internet dots, last message, unread count, friends on the air (medium)
- [ ] Tapping the message opens that conversation; "Emergency…" opens the app's confirmation (never starts by itself)
- [ ] Widget updates within a few seconds of a new message or the radio connecting
- [ ] Radio screen warnings (GA-5WB): TX delay, noise suppression, squelch 0, narrow or non-APRS channel, BSS beacon format — each shows when it applies

## Offline map (does MapKit use Apple Maps' offline downloads?)
- [ ] Download an area in Apple Maps; pick a control area far outside it that you haven't looked at in APRS++
- [ ] Airplane mode (Bluetooth back on if the radio is in use); in APRS++ zoom to street level in parts of the downloaded area not viewed before, then in the control area
- [ ] Result: downloaded area sharp and control blank → offline downloads work; both blank → they don't; both sharp → cache, pick a farther control
- [ ] Home Screen shows the APRS++ icon (teal, signal arcs, "APRS++")

## APRS++ 1.0.7–1.0.9 changes
- [ ] Settings → Units: Automatic shows miles/°F on a US-region phone; switching to Kilometres, °C changes the station page (distance, speed, weather charts), Friends, the status-bar weather, the APRS-IS range labels and the widget's friend distances right away
- [ ] Friend alert distance: offered as 1/5/10/25 mi or 2/5/10/25 km; an alert set before this update (in miles) is kept and still selected (in km units it shows as an extra choice, e.g. 8 km for 5 mi)
- [ ] "Friend nearby" notification gives the distance in the chosen units
- [ ] Smart beaconing → Moving by → Custom: the fields start from the preset that was chosen; changing the speeds and rates changes the summary line and the beacon timing; a fast speed below the slow one shows the red warning
- [ ] Phone lying still on a desk with smart beaconing on: no beacons more often than the "Stopped" rate (GPS jitter no longer counts as walking); walking off starts faster beacons
- [ ] Two messages in a row to the same person go out at once (both "sent", each with its own retries); two Winlink commands still go one after the other
- [ ] Choose radio → Show all Bluetooth devices: list in A–Z order with radios first; the search box filters by name

## Memory (iOS killed the app at 3.5 GB on 2026-12-16, in the background during CarPlay)
- [ ] Drive with the app in the background (CarPlay or another app in front) for an hour or more: no kill; `tools/crashlogs.sh` shows no "KILLED" line for APRSpp
- [ ] Settings → Diagnostics report → Memory: one line a minute, "bg" lines show "map 0" and memory stays roughly level (a few hundred MB)
- [ ] A station beaconing every few seconds: its trail keeps no more than one point every 15 s (at most 2,000)
- [ ] Map still updates normally when brought back to the screen (stations, trails, your position)

## TestFlight build (0.1.0 (1), internal)
- [x] Uploaded, processed, installed with the TestFlight app (2026-12-16)
- [ ] Settings, friends, messages and history from the Xcode build are still there
- [x] Widget shows radio/internet state and the last message (App Group works with distribution signing), but slowly in build 1
- [ ] Build 2+: with the app in the background, the widget follows radio/internet changes and new messages within a minute or so; "· 5 min ago" after the sender counts up by itself; Diagnostics → "Widget: … written …, N updates" stays well under ~50 a day
- [ ] Radio connects over Bluetooth; reconnects after the radio is switched off and on
- [ ] Background: with Keep running on, messages still arrive and notify with the screen off
- [ ] Settings → Diagnostics report shows version 0.1.0 and the Memory section
- [ ] TestFlight feedback: take a screenshot in the app → Share Beta Feedback reaches App Store Connect (TestFlight → Feedback)

## APRS++ 1.0.10 changes
- [ ] Power button (right end of the status line on Map, Packets and station pages) and Settings → Quit APRS++… both ask "Quit APRS++?"; Cancel changes nothing
- [x] Quit (Xcode build, 2026-12-17): the stopped screen appears; the blue location pill goes away; the radio disconnects (its Bluetooth icon); the iGate log shows nothing more from your call; the widget shows radio and internet off
- [ ] With a message not yet delivered, the question says it waits; after Start APRS++ it goes out
- [ ] With the emergency beacon on, the question says quitting stops it; after Quit a normal beacon went out (aprs.fi shows no emergency) and it stays off after Start
- [x] Start APRS++: APRS-IS connects, the radio reconnects, GPS and beacons resume
- [x] Quit, leave the app, open it again from the Home Screen: still stopped (build 9: also when iOS closed it in the meantime)
- [ ] Stations with alternate-table symbols show their own icons: LoRa iGates ("La") as 📶, not 🚑; \n as 🔺, \s as 🚢

## Engine split (0.2.0: history, widget and memory log moved out of Engine.swift)
- [x] Simulator, 2026-12-17: saved history loads (422 stations, 24k track points), is saved every minute, and the memory log keeps writing; map redraws about one per packet in the foreground (as before) and none in the background
- [x] 2026-12-21: Phone: stations, messages and friends still there after updating from the master build
- [ ] Phone: map, station pages (track, weather, telemetry), Packets and the Stations list look as before after a restart
- [ ] Settings → Clear history empties the map and lists; with messages, the conversations too
- [ ] Widget: still follows radio/internet status and new messages in the background; Diagnostics shows "Widget: … N updates"
- [ ] Diagnostics "== Memory ==" lines still list stations, track points and packets

## APRS++ 1.0.11-1.0.12 changes (0.2.0)
- [x] 2026-12-21: Weather stations on the map and in the station list show a weather picture (🌧️ 🌨️ 💨 🌙 ☀️ …) when their report is under 2 h old; older ones the plain weather symbol
- [ ] At night, a calm dry weather station shows 🌙; by day 🌤️ (or ☀️/⛅/☁️ for stations that report sunlight)
- [ ] Status line: the weather picture and "rain … /h" when it rains
- [x] 2026-12-21: Station page → Weather: touching or sliding on a chart shows "Report at …" on top and a marker in every chart; Clear goes back; the rain chart shows when it rains
- [x] 2026-12-21: Settings → Map and screen → Map colors: Always light / Always dark / Match the app change only the map
- [x] 2026-12-21: Keep the screen on: the phone doesn't lock while APRS++ is in front; it does in another app
- [x] 2026-12-21: Stations tab: Nearest and Weather stay selected after leaving the tab and after restarting the app
- [x] 2026-12-21: Place an object: "Once" sends it once (Objects list says "Done sending"); the iGate log shows one packet, then three when it was removed
- [ ] Place an object: "2 times" every 2 min sends two; "Until it's removed" keeps sending
- [x] 2026-12-21: Widget (small, medium, large): weather line, last message, friends with distance and "… minutes ago"; tapping a friend opens their conversation; red line while the emergency beacon is on; no emergency button
- [x] 2026-12-22: Widget too full (medium: weather, message, 4 friends; seen on the phone): fixed; checked all sizes in the simulator, also with an emergency, large text and the size of a small phone
- [x] 2026-12-22: Phone, build 7: medium widget with several friends on the air shows the status line and whole rows
- [x] 2026-12-22, build 7: 20 widget updates in 35 minutes, several of them with the app open (build 6: 289 in 2 hours)
- [x] 2026-12-22: messages both ways with an FTX-1 over the radio, each acknowledged
- [x] Widget keeps up in the background (Diagnostics "Widget: … N updates" stays reasonable over a few hours). 2026-12-22: 468 updates overnight, because after iOS started the app in the background it counted as on screen; fixed. Build 6: still 289 in 2 hours, because the check for changes compared JSON whose field order varies; fixed in build 7 (simulator: 11 a minute before, 0 after with nothing changing). 2026-12-23, 0.2.0 (8): 300 updates in 16 hours in the background, the widget still worked in the evening
- [x] 2026-12-23, 0.2.0 (8), 16 hours without a restart: APRS-IS connected from 07:00 on, memory 150-270 MB in the background, beacons at the iGate 5-6 times an hour (every 10 min), over APRS-IS while the radio was out of range; packets from another station heard over the radio
- [x] 2026-12-22 17:00: the app was swiped away to save battery. iOS started it again at 21:47 all the same, in short wake-ups and without beacons, until it was opened at 06:34
- [x] KISS over TCP, Mac test 2026-12-18: connects, decodes frames from a KISS server, reports a hang-up and a refused connection
- [x] 2026-12-21: KISS over TCP on the phone, with Dire Wolf on the iGate (KISSPORT 8001): packets appear with via RF; after Dire Wolf was down for 20 s the app reconnected by itself, about 17 s after it was back

## 0.2.0 (9)
- [x] 2026-12-23, simulator: started in the background after being closed: stops, and opening it starts everything again; after a phone restart or an app update since then, or when it wasn't closed: goes on as before
- [x] 2026-12-23, simulator: after Quit a new launch stays stopped, also in the background; Start turns everything on, and the launch after that is normal
- [x] 2026-12-24, phone, first build 9: swiped away at 07:04; iOS started the app at 07:18 and again at 07:38. Each time it ran for five seconds and stopped; no beacon at the iGate until it was opened at 10:57. Not good enough: the blue location symbol appeared
- [x] 2026-12-24, simulator, second build 9 (ends the location session when closed, turns nothing on after a start by iOS): started in the background after being closed, nothing runs for 70 s; opening it starts everything; Quit, a phone restart since then, and not having been closed work as before
- [x] 2026-12-24, phone, second build 9: swiped away at 11:13, off until 19:15: nothing in the memory log after "closed while running", no beacon at the iGate. iOS had started it once more, some time in the afternoon, and suspended it within 5 s, before it could log that; nothing was turned on. Opened at 19:17: radio and internet back within 5 s. Such a start is now logged right away ("launched after being closed by you")
- [ ] Same, but restart the phone after swiping: the notification does appear if iOS starts the app
- [ ] Quit (power button), then leave the phone overnight: iOS doesn't start the app again. 2026-12-23, build 8: off for an hour after Quit (18:41 to 19:42, no beacons at the iGate, not started by iOS) until it came on screen again, which started everything. 2026-12-23 22:15 to 07:02, still build 8: off all night, the app stayed in memory. Not yet done with build 9
- [x] 2026-12-24: Quit, swipe the app away, open it again: "APRS++ is stopped"; Start APRS++ turns everything on (radio and internet back within 5 s)
- [ ] Diagnostics after some hours: "Widget: … updates since … (friends …, radio …)"; what causes most of them?
- [ ] Radio at the edge of its range: a dropped connection no longer asks about the KISS TNC

## Show stations heard in the last (APRS++ setting)
- [ ] Settings → History → "Show stations heard in the last" 15 minutes: older stations and their trails leave the map, the Stations list and the counts; friends stay; "Everything kept" brings them back
- [ ] With it set, a station leaves by itself when its time is up, also when nothing new is heard
- [ ] Show on map from a friend or message shows the station even with Radio only on

## Tester reports (TestFlight build 3)
- [x] 2026-12-18: BTECH UV-PRO, VGC VR-N7500, and Kenwood TH-D74 through a homemade BB Link: messages, beacons and objects on RF only (APRS-IS not used)
- [x] 2026-12-18: Mobilinkd TNC4: works, and handles the radio going out of range well
- [x] 2026-12-21: GA-5WB, radio protocol: no packets from nearby stations (FTX-1, UV-K1 with APRS-TX) reached the app, while the HT app showed at least one. The app never sent REGISTER_NOTIFICATION as upstream does. Turning the radio's KISS TNC off didn't help by itself; with the fix, packets arrive
- [ ] Radio protocol with the radio's KISS TNC left on (upstream says the two must match): do packets arrive or not?
- [x] 2026-12-21, 0.1.1 (4): packets from the FTX-1 arrive over the GA-5WB (radio protocol)
- [x] 2026-12-21: KISS TNC on with Connection set to Radio protocol: the Radio screen and the Diagnostics report warn; turning it off on the radio clears the warning (on opening the Radio screen, or within a minute)
- [ ] Change a setting on the radio while connected, then pick another APRS channel in the app: the radio keeps the setting
- [ ] 2026-12-19: Show on map for a mobile station opened the middle of the world map (other stations were fine). The map was centered on the middle of the track, so one wrong point moved it; now centered on the station. To confirm by the tester in build 4
- [ ] From those testers, not yet known: UV-PRO and VR-N7500 with the radio protocol or KISS; battery, channel list and radio GPS shown

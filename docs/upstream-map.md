# Upstream map

Where each file of APRS++ (Android, by Michael N4MAH) ended up in this port. `tools/upstream.sh` reads the
tables below to list the Swift files to check after an upstream release, so keep one upstream file per row.

Ported: v1.0.12

The upstream releases are in a local git repo next to this one, `../upstream/aprsplus` (one commit and tag per
source tarball from aprs.linology.tech/source.html). It isn't published: upstream has no public git repo, and the
tarballs are the official source.

Short names: `core/` is `core/src/main/kotlin/com/michael/aprs/core/`, `core-test/` is
`core/src/test/kotlin/com/michael/aprs/core/`, `app/` is `app/src/main/java/com/michael/aprs/` and `app-test/` is
`app/src/test/java/com/michael/aprs/`. A name ending in `/` covers everything under it. In the second column, `-`
means the file has no counterpart here (the reason follows).

## Shared core (APRSCore package)

Fixes here should also go back to Michael, so core stays the same on Android, Ubuntu and iOS.

| Upstream | Port |
|---|---|
| `core/Afsk.kt` | Sources/APRSCore/Afsk.swift |
| `core/Aprs.kt` | Sources/APRSCore/Aprs.swift |
| `core/Ax25.kt` | Sources/APRSCore/Ax25.swift |
| `core/Benshi.kt` | Sources/APRSCore/Benshi.swift |
| `core/BenshiData.kt` | Sources/APRSCore/BenshiData.swift |
| `core/Bots.kt` | Sources/APRSCore/Bots.swift |
| `core/Digipeater.kt` | Sources/APRSCore/Digipeater.swift |
| `core/Friends.kt` | Sources/APRSCore/Friends.swift |
| `core/Kiss.kt` | Sources/APRSCore/Kiss.swift |
| `core/Messaging.kt` | Sources/APRSCore/Messaging.swift |
| `core/MicE.kt` | Sources/APRSCore/MicE.swift |
| `core/Path.kt` | Sources/APRSCore/Path.swift |
| `core/SmartBeacon.kt` | Sources/APRSCore/SmartBeacon.swift |
| `core/Weather.kt` | Sources/APRSCore/Weather.swift |
| `core-test/AfskTest.kt` | Tests/APRSCoreTests/RadioTests.swift |
| `core-test/BenshiTest.kt` | Tests/APRSCoreTests/RadioTests.swift |
| `core-test/BenshiDataTest.kt` | Tests/APRSCoreTests/RadioTests.swift |
| `core-test/SettingsFieldsTest.kt` | Tests/APRSCoreTests/RadioTests.swift |
| `core-test/AprsTest.kt` | Tests/APRSCoreTests/AprsTests.swift |
| `core-test/ObjectTest.kt` | Tests/APRSCoreTests/AprsTests.swift |
| `core-test/PathTest.kt` | Tests/APRSCoreTests/AprsTests.swift |
| `core-test/Utf8Test.kt` | Tests/APRSCoreTests/AprsTests.swift |
| `core-test/BeaconTest.kt` | Tests/APRSCoreTests/BeaconTests.swift |
| `core-test/BotsTest.kt` | Tests/APRSCoreTests/BeaconTests.swift |
| `core-test/DigipeaterTest.kt` | Tests/APRSCoreTests/BeaconTests.swift |
| `core-test/FriendsTest.kt` | Tests/APRSCoreTests/BeaconTests.swift |
| `core-test/MessagingTest.kt` | Tests/APRSCoreTests/BeaconTests.swift |
| `core-test/WeatherTest.kt` | Tests/APRSCoreTests/BeaconTests.swift |
| `core/src/test/resources/` | Tests/APRSCoreTests/Resources/ |

Sources/APRSCore/Text.swift has no upstream file: it holds the helpers that let Kotlin string code port line for line.

## App

The Android app's code is spread differently here; several Swift files take parts of one Kotlin file. App/Engine.swift
follows upstream's Engine.kt section by section; keep it that way, so upstream changes land in the same place. What
Android does outside Engine.kt stays outside it here too: the database (App/History.swift), the widget
(App/WidgetPublisher.swift), and the iOS-only memory log (App/MemoryLog.swift).

| Upstream | Port |
|---|---|
| `app/data/Db.kt` | App/Engine.swift (Station), Sources/APRSCore/MessageBook.swift (Message), App/Friends.swift, App/MyObjects.swift, App/History.swift (HistoryStore: stations, tracks, weather, telemetry, packets) |
| `app/data/Secrets.kt` | App/Keychain.swift |
| `app/data/Settings.kt` | App/Config.swift |
| `app/data/Tactical.kt` | Sources/APRSCore/Tactical.swift |
| `app/data/Units.kt` | App/Units.swift |
| `app/data/Backup.kt` | - backup and restore to a file (1.0.11); iPhone backups and Quick Start cover moving to a new phone |
| `app/data/Updates.kt` | - update check for the Android APK |
| `app/maps/` | - offline maps (see README) |
| `app/radio/AprsService.kt` | App/Engine.swift (background, Quit), App/APRSppApp.swift (notifications) |
| `app/radio/AudioModem.kt` | App/AudioModem.swift |
| `app/radio/Engine.kt` | App/Engine.swift, Sources/APRSCore/MessageBook.swift, Sources/APRSCore/Beacon.swift, Sources/APRSCore/AprsIs.swift (isFilter) |
| `app/radio/Links.kt` | Sources/APRSCore/RadioLink.swift (RadioLink), App/AprsIsLink.swift, Sources/APRSCore/AprsIs.swift (AprsIsLink) |
| `app/radio/MessageActionReceiver.kt` | App/Engine.swift (notification actions), App/APRSppApp.swift |
| `app/radio/Transport.kt` | App/Bluetooth.swift (BleTransport; Bluetooth Classic isn't open to iOS apps), App/TcpTnc.swift (TcpTransport) |
| `app/ui/AprsWidget.kt` | Widget/APRSWidget.swift, Shared/WidgetSnapshot.swift, App/WidgetPublisher.swift |
| `app/ui/Friends.kt` | App/FriendsScreen.swift |
| `app/ui/Gps.kt` | App/RadioScreen.swift (RadioGpsSwitch); GpsDot, the GPS status in the top bar, is not ported |
| `app/ui/Guided.kt` | App/ServicesScreens.swift |
| `app/ui/MainActivity.kt` | App/APRSppApp.swift |
| `app/ui/MapScreen.kt` | App/MapScreen.swift |
| `app/ui/Objects.kt` | App/MyObjects.swift, App/MapScreen.swift |
| `app/ui/Rooms.kt` | App/GroupsScreen.swift, App/MessagesScreen.swift, Sources/APRSCore/Services.swift (SERVICES) |
| `app/ui/Screens.kt` | App/APRSppApp.swift (status line, Quit), App/MessagesScreen.swift, App/PacketsScreen.swift |
| `app/ui/Setup.kt` | App/SettingsScreen.swift, App/RadioScreen.swift, Sources/APRSCore/AprsIs.swift (Symbols) |
| `app/ui/Station.kt` | App/StationScreen.swift |
| `app/ui/WxIcon.kt` | App/WxIcon.swift |
| `app/ui/WxStatus.kt` | App/Engine.swift (nearestWeather), App/APRSppApp.swift |
| `app-test/radio/RadioLinkTest.kt` | Tests/APRSCoreTests/RadioLinkTests.swift |
| `app-test/ui/GpsSummaryTest.kt` | - tests GpsDot, not ported |
| `app-test/ui/WxStatusTest.kt` | - no test yet for nearestWeather |
| `app/src/main/res/` | UI text lives in the matching screen; widget layout in Widget/APRSWidget.swift |
| `app/src/main/AndroidManifest.xml` | project.yml (permissions, background modes) |
| `app/build.gradle.kts` | - version and Android dependencies; this port has its own version in project.yml |
| `app/schemas/` | - Room database schema; the port keeps JSON files |
| `app/proguard-rules.pro` | - Android build |

## Project files

| Upstream | Port |
|---|---|
| `README.md` | README.md, docs/site/index.html (features worth mentioning) |
| `LICENSE` | LICENSE |
| `LICENSE-EXCEPTION.md` | NOTICE (keep the permission text verbatim) |
| `.gitignore` | - |
| `build.gradle.kts` | - Android build |
| `settings.gradle.kts` | - Android build |
| `gradle.properties` | - Android build |
| `gradlew` | - Android build |
| `gradlew.bat` | - Android build |
| `gradle/` | - Android build |
| `core/build.gradle.kts` | - Android build |
| `tools/` | - Android icon script |
| `art/` | - Android icon art; the iOS icon is in App/Assets.xcassets |

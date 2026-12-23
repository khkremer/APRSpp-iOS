import CoreLocation
import UIKit
import UserNotifications

/// iOS can start the app by itself, without a screen, to give it back its radio: after the phone restarted (an iOS
/// update at night, say) or after iOS ended the app. With "While Using" location permission it then can't start the
/// location updates that keep it running, so it only gets a few seconds at a time: no beacons, and messages come
/// late. Opening the app once puts everything right, so ask for that.
///
/// iOS also does this after the user swiped the app away (seen 2026-12-22, five hours later). Then it's meant to be
/// off: stop, which also gives up the radio connection, so iOS has no reason to start the app once more.
extension Engine {
    private static let restartNotice = "restarted"

    /// Called at launch. Waits a moment: a launch by the user is on screen by then.
    func watchForBackgroundStart() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.startedWithoutScreen else { return }
            MemoryLog.write("started by iOS in the background")
            self.note("Started by iOS in the background")
            if ClosedByUser.applies && !self.config.emergency {
                self.stoppedAfterClose = true
                self.shutDown("Closed by you before")
                return
            }
            guard let text = self.restartText else { return }
            let c = UNMutableNotificationContent()
            c.title = text.title
            c.body = text.body
            // Often in the middle of the night: silent, except for an emergency.
            if self.config.emergency { c.sound = .default }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.restartNotice, content: c, trigger: nil))
            // Opened in the meantime.
            if self.wasOnScreen { self.removeRestartNotice() }
        }
    }

    /// The app came on screen: location, and so everything else, runs again.
    func cameOnScreen() {
        #if DEBUG
        // "-backgroundStart": the simulator's first time on screen doesn't count, the next one does.
        if ProcessInfo.processInfo.arguments.contains("-backgroundStart"), !wasOnScreen { wasOnScreen = true; return }
        #endif
        wasOnScreen = true
        removeRestartNotice()
        ClosedByUser.clear()
        if stoppedAfterClose {
            stoppedAfterClose = false
            resume()
        }
    }

    /// The app is about to end while running: remember it, for when iOS starts it again.
    func closedByUser() {
        ClosedByUser.save()
        MemoryLog.write("closed while running  mem \(MemoryLog.footprintMB()) MB")
        MemoryLog.flush()
    }

    private func removeRestartNotice() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.restartNotice])
    }

    private var startedWithoutScreen: Bool {
        #if DEBUG
        // To see the notification in the simulator, which can't start an app in the background.
        if ProcessInfo.processInfo.arguments.contains("-backgroundStart") { return true }
        #endif
        return !wasOnScreen && UIApplication.shared.applicationState == .background
    }

    /// What to say; nil when there is nothing to put right: the app isn't meant to keep running in the background,
    /// or may use location there at any time.
    private var restartText: (title: String, body: String)? {
        guard config.keepRunning, location.authorization != .authorizedAlways else { return nil }
        if config.emergency {
            return ("Emergency beacon stopped", "APRS++ was restarted in the background. Open it now to go on sending your emergency beacon.")
        }
        let beacons = canSend && config.beaconMode != "off"
        return ("APRS++ was restarted", beacons ? "Open it once to resume your beacons and receive messages without delay."
                                                : "Open it once to receive messages without delay.")
    }
}

/// Remembers that the user swiped the app away. iOS may also end a running app for a phone restart or an app update,
/// where it should go on afterwards: so this only counts with the phone still running since, and the same build.
@MainActor private enum ClosedByUser {
    private static let key = "closedByUser"

    static func save() {
        UserDefaults.standard.set(["boot": bootTime, "build": Engine.versionAndBuild] as [String: Any], forKey: key)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    static var applies: Bool {
        guard let d = UserDefaults.standard.dictionary(forKey: key), let boot = d["boot"] as? Double, boot > 0,
              let build = d["build"] as? String else { return false }
        // The boot time moves a little when the clock is set.
        return build == Engine.versionAndBuild && abs(boot - bootTime) < 60
    }

    /// When the phone was started (seconds since 1970); 0 if unknown.
    private static var bootTime: Double {
        var t = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &t, &size, nil, 0) == 0 else { return 0 }
        return Double(t.tv_sec)
    }
}

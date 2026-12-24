import SwiftUI
import UserNotifications

@main
struct APRSppApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(appDelegate.engine)
                .onOpenURL { appDelegate.engine.open(url: $0) }
                // Keep the screen on (APRS++ 1.0.12): iOS only honors it while the app is in front.
                .onChange(of: appDelegate.engine.config.keepScreenOn, initial: true) { _, on in
                    UIApplication.shared.isIdleTimerDisabled = on
                }
                .onChange(of: scenePhase, initial: true) { old, phase in
                    appDelegate.engine.appActive = phase == .active
                    MemoryLog.write("scene \(phase == .active ? "active" : phase == .background ? "background" : "inactive")  mem \(MemoryLog.footprintMB()) MB")
                    if phase != .background { appDelegate.engine.cameOnScreen() }
                    if phase == .active { appDelegate.engine.becameActive() }
                    if phase == .background, old != phase { appDelegate.engine.saveHistory(force: true) }
                }
        }
    }
}

/// Owns the engine and starts it at launch, also when iOS relaunches the app in the background for the radio
/// (no screen then). Shows message notifications while the app is open, and opens the conversation when one is tapped.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let engine = Engine()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [], textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        let retry = UNNotificationAction(identifier: "retry", title: "Retry now")
        let wait = UNNotificationAction(identifier: "wait", title: "Retry when heard")
        let stop = UNNotificationAction(identifier: "stop", title: "Stop", options: .destructive)
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "message", actions: [reply], intentIdentifiers: []),
            UNNotificationCategory(identifier: "failed", actions: [retry, wait, stop], intentIdentifiers: []),
            UNNotificationCategory(identifier: "failed-waiting", actions: [retry, stop], intentIdentifiers: []),
        ])
        if let keys = launchOptions?.keys, !keys.isEmpty {
            engine.launchReason = keys.map { $0.rawValue.replacingOccurrences(of: "UIApplicationLaunchOptions", with: "") }.sorted().joined(separator: ", ")
        }
        engine.start()
        return true
    }

    /// Swiped away in the app switcher while running (iOS doesn't call this for a suspended app).
    func applicationWillTerminate(_ application: UIApplication) {
        engine.closedByUser()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let peer = info["peer"] as? String else { return }
        let messageId = (info["messageId"] as? String).flatMap(UUID.init(uuidString:))
        let text = (response as? UNTextInputNotificationResponse)?.userText
        await MainActor.run {
            switch response.actionIdentifier {
            case "reply": if let text { engine.sendMessage(to: peer, text: text); engine.markRead(peer) }
            case "retry", "wait", "stop": if let messageId { engine.messageAction(messageId, response.actionIdentifier) }
            default: engine.showPeer = peer
            }
        }
    }
}

struct ContentView: View {
    @Environment(Engine.self) private var engine
    enum Tab { case map, messages, stations, packets, settings }
    @State private var tab = Tab.map
    @State private var messagePath: [String] = []
    #if DEBUG
    @State private var debugSheet: String?
    private struct DebugSheet: Identifiable { let id: String }
    #endif

    var body: some View {
        TabView(selection: $tab) {
            MapScreen(openMessages: openMessages)
                .tabItem { Label("Map", systemImage: "map") }.tag(Tab.map)
            MessagesScreen(path: $messagePath)
                .tabItem { Label("Messages", systemImage: "bubble.left.and.bubble.right") }.tag(Tab.messages)
                .badge(engine.book.unread())
            StationsScreen(message: openMessages)
                .tabItem { Label("Stations", systemImage: "list.bullet") }.tag(Tab.stations)
            PacketsScreen()
                .tabItem { Label("Packets", systemImage: "list.bullet.rectangle") }.tag(Tab.packets)
            SettingsScreen()
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(Tab.settings)
        }
        .alert("Use these tactical names?", isPresented: Binding(get: { engine.tacticalOffer != nil }, set: { if !$0 { engine.answerTacticalOffer(false) } })) {
            Button("Use them") { engine.answerTacticalOffer(true) }
            Button("No", role: .cancel) { engine.answerTacticalOffer(false) }
        } message: {
            if let o = engine.tacticalOffer {
                Text("\(o.from) shared: " + o.names.sorted { $0.key < $1.key }.map { "\($0.value) = \($0.key)" }.joined(separator: ", "))
            }
        }
        .onChange(of: engine.mapFocus) { _, call in if call != nil { tab = .map } }
        .alert("Quit APRS++?", isPresented: Binding(get: { engine.askQuit }, set: { engine.askQuit = $0 })) {
            Button("Quit", role: .destructive) { engine.quit() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(quitMessage)
        }
        .overlay { if engine.stopped && !engine.stoppedAfterClose { StoppedScreen() } }
        .confirmationDialog("Send emergency beacons?", isPresented: Binding(get: { engine.askEmergency }, set: { engine.askEmergency = $0 }), titleVisibility: .visible) {
            Button("Start emergency beacons", role: .destructive) { engine.setEmergency(true); tab = .map }
        } message: {
            Text("Your position goes out every minute with the Mic-E EMERGENCY status, and every station and APRS client nearby is alerted. Use it only when life or property is in danger.")
        }
        #if DEBUG
        .onChange(of: engine.show) { _, s in
            guard let s else { return }
            debugSheet = nil
            switch s {
            case "map": tab = .map
            case let m where m.hasPrefix("focus/"):
                let call = String(m.dropFirst(6))
                Task { try? await Task.sleep(for: .seconds(3)); engine.mapFocus = call }
            case let m where m.hasPrefix("map/"): tab = .map; engine.showMapKm = Double(m.dropFirst(4))
            case "messages": tab = .messages; messagePath = []
            case "stations": tab = .stations
            case "packets": tab = .packets
            case "settings": tab = .settings
            default: debugSheet = s
            }
            engine.show = nil
        }
        .sheet(item: Binding(get: { debugSheet.map(DebugSheet.init) }, set: { debugSheet = $0?.id })) { d in
            if d.id.hasPrefix("station/") {
                StationScreen(call: String(d.id.dropFirst(8))) { _ in }
            } else if d.id == "radio" {
                NavigationStack { RadioScreen() }
            }
        }
        #endif
        .onChange(of: engine.showPeer) { _, peer in
            guard let peer else { return }
            openMessages(peer)
            engine.showPeer = nil
        }
    }

    private func openMessages(_ peer: String) {
        tab = .messages
        messagePath = [peer]
    }
}

/// A one-line connection status, shown over the map and the packet list.
extension ContentView {
    /// What quitting cuts off: undelivered messages (they wait) and the emergency beacon.
    var quitMessage: String {
        var parts = ["This disconnects the radio and the internet and stops GPS, beacons and notifications until you start APRS++ again."]
        let n = engine.pendingCount
        if n == 1 { parts.append("1 message hasn't been delivered yet. It will go out when you start APRS++ again.") }
        if n > 1 { parts.append("\(n) messages haven't been delivered yet. They'll go out when you start APRS++ again.") }
        if engine.config.emergency { parts.append("The emergency beacon is on. Quitting stops it.") }
        parts.append("Just leaving the app keeps APRS++ listening.")
        // A word joiner between the plus signs: otherwise the alert may break "APRS++" after the first one.
        return parts.joined(separator: "\n\n").replacingOccurrences(of: "APRS++", with: "APRS+\u{2060}+")
    }
}

/// Shown after Quit, over everything. iOS apps can't close themselves, so this stays until Start.
struct StoppedScreen: View {
    @Environment(Engine.self) private var engine

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "power").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("APRS++ is stopped").font(.title2.bold())
            Text("The radio, the internet, GPS and beacons are off." + (engine.pendingCount > 0 ? " Messages not delivered yet wait until you start again." : ""))
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Start APRS++") { engine.resume() }.buttonStyle(.borderedProminent).padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

struct LinkStatusBar: View {
    @Environment(Engine.self) private var engine

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text("APRS-IS: " + engine.isState.label).lineLimit(1)
                Spacer()
                Text("\(engine.recentStations.count) stations").monospacedDigit()
                // Quit (APRS++ 1.0.10): always asks first.
                Button { engine.askQuit = true } label: {
                    Image(systemName: "power").font(.caption.bold()).padding(.leading, 4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Quit APRS++")
            }
            if engine.config.showWeather, let w = engine.nearestWeather {
                HStack(spacing: 6) {
                    Text(WxIcon.of(w.row, lat: engine.stations[w.call]?.lat, lon: engine.stations[w.call]?.lon) ?? "🌤").font(.caption2)
                    Text([w.row.tempF.map { Units.temp(f: $0) }, w.row.windMph.map { $0 == 0 ? "calm" : "wind " + (w.row.windDir.map { compass($0) + " " } ?? "") + Units.windNumber(mph: $0) },
                          w.row.rain1h.flatMap { $0 > 0 ? "rain " + Units.rain(hundredths: $0) + "/h" : nil }]
                            .compactMap { $0 }.joined(separator: " · ")).lineLimit(1)
                    Spacer()
                    Text([w.where, w.row.time.formatted(.relative(presentation: .numeric))].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                }
            }
            if engine.config.radioOn {
                HStack(spacing: 6) {
                    Circle().fill(radioColor).frame(width: 8, height: 8)
                    Text("Radio: " + engine.radioState.label).lineLimit(1)
                    Spacer()
                    if let pct = engine.radioInfo?.batteryPct { Text("🔋 \(pct)%").monospacedDigit() }
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(.bar)
    }

    private var radioColor: Color {
        switch engine.radioState {
        case .connected: return .green
        case .connecting, .waiting: return .yellow
        case .off: return .gray
        default: return .red
        }
    }

    private var color: Color {
        switch engine.isState {
        case .connected: return .green
        case .connecting: return .yellow
        case .failed: return .red
        case .off: return .gray
        }
    }
}

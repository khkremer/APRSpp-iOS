import Darwin
import Foundation

/// A small status log written in the background (Application Support/memlog.txt), to find out what the app was
/// doing when iOS killed it for using too much memory: such a kill leaves no crash report, only the memory figure
/// in the phone's JetsamEvent report. One line a minute, more while memory climbs.
/// Read it in Settings → Diagnostics report, or with `xcrun devicectl device copy from … --domain-type
/// appDataContainer --domain-identifier radio.k5khk.aprspp --source "Library/Application Support/memlog.txt"`.
enum MemoryLog {
    /// Memory iOS counts against the app's limit (the figure in Xcode's memory gauge), in MB.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_000_000) : -1
    }

    static func threadCount() -> Int {
        var list: thread_act_array_t?
        var n: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &n) == KERN_SUCCESS, let list else { return -1 }
        for i in 0..<Int(n) { mach_port_deallocate(mach_task_self_, list[i]) }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(n) * MemoryLayout<thread_t>.stride))
        return Int(n)
    }

    /// Virtual memory regions: about 900 normally. The kill on 2026-12-16 showed 90,000, so something was being
    /// allocated over and over in pieces of about 40 KB (image buffers, for example), not one list growing.
    static func regionCount(limit: Int = 200_000) -> Int {
        var addr: vm_address_t = 0
        var size: vm_size_t = 0
        var n = 0
        while n < limit {
            var info = vm_region_basic_info_data_64_t()
            var count = mach_msg_type_number_t(MemoryLayout<vm_region_basic_info_data_64_t>.size / MemoryLayout<Int32>.size)
            var object: mach_port_t = 0
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
                    vm_region_64(mach_task_self_, &addr, &size, VM_REGION_BASIC_INFO_64, $0, &count, &object)
                }
            }
            guard kr == KERN_SUCCESS else { break }
            n += 1
            addr += size
        }
        return n
    }

    private static let queue = DispatchQueue(label: "memlog", qos: .utility)
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("memlog.txt")
    }
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    /// Appends a line (time added) in the background. Keeps the file under about 400 KB (some days of lines).
    static func write(_ text: String) {
        let line = stamp.string(from: Date()) + "  " + text + "\n"
        queue.async {
            let u = url
            if let h = try? FileHandle(forWritingTo: u) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: Data(line.utf8))
                if let size = try? h.offset(), size > 400_000 {
                    try? h.close()
                    if let all = try? String(contentsOf: u, encoding: .utf8) {
                        let lines = all.split(separator: "\n", omittingEmptySubsequences: true)
                        try? (lines.suffix(lines.count / 2).joined(separator: "\n") + "\n").write(to: u, atomically: true, encoding: .utf8)
                    }
                }
            } else {
                try? Data(line.utf8).write(to: u)
            }
        }
    }

    /// Waits until everything is written: the app is about to end.
    static func flush() { queue.sync {} }

    /// The last [n] lines, newest last.
    static func tail(_ n: Int) -> [String] {
        queue.sync {
            guard let all = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            return all.split(separator: "\n").suffix(n).map(String.init)
        }
    }
}

/// How often the map was redrawn (its content rebuilt), for the memory log.
@MainActor enum RenderCount {
    static var map = 0
    static var mapInBackground = 0
    static func count(_ onScreen: Bool) -> Bool {
        map += 1
        if !onScreen { mapInBackground += 1 }
        return true
    }
}

/// Checked every 5 s: writes a memory log line each minute, and straight away when memory has grown 150 MB since
/// the last line (to catch a climb before iOS kills the app). Each line says what the app was doing.
@MainActor
final class MemoryMonitor {
    /// Location updates so far (counted by the engine).
    var locationCount = 0
    private var last = (mb: 0, loc: 0, rf: 0, inet: 0, map: 0, mapBg: 0)
    private var warned = false

    /// Returns a note for the user the first time memory passes 1 GB.
    func check(minute: Bool, engine e: Engine) -> String? {
        let mb = MemoryLog.footprintMB()
        let climbing = mb > last.mb + 150
        guard minute || climbing else { return nil }
        let trackPoints = e.tracks.values.reduce(0) { $0 + $1.count }
        let longest = e.tracks.max { $0.value.count < $1.value.count }
        let line = "\(e.appActive ? "fg" : "bg")  mem \(mb) MB  threads \(MemoryLog.threadCount())  regions \(MemoryLog.regionCount())"
            + "  since last: loc \(locationCount - last.loc) rf \(e.rfHeard - last.rf) inet \(e.isHeard - last.inet)"
            + " map \(RenderCount.map - last.map) (bg \(RenderCount.mapInBackground - last.mapBg))"
            + "  stations \(e.stations.count) trackpts \(trackPoints)" + (longest.map { " (most \($0.value.count) \($0.key))" } ?? "")
            + "  packets \(e.packets.count) log \(e.log.count) msgs \(e.book.messages.count)"
            + "  inet \(e.isState.label) radio \(e.radioState.label)" + (climbing && !minute ? "  CLIMBING" : "")
        MemoryLog.write(line)
        last = (mb, locationCount, e.rfHeard, e.isHeard, RenderCount.map, RenderCount.mapInBackground)
        guard mb > 1000 && !warned else { return nil }
        warned = true
        return "Memory use is high (\(mb) MB). Please send the Diagnostics report (Settings)."
    }
}

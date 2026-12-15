import Foundation

/// Tactical names ("Shelter 3" for KK4ABC-9), shared as the standard APRS "TACTICAL" message: "CALL=Label;CALL=Label".
public enum Tactical {
    public static let ADDRESSEE = "TACTICAL"

    /// Our names as TACTICAL message texts, packed into as few 67-character messages as fit.
    public static func messages(_ names: [String: String]) -> [String] {
        var parts: [String] = []
        for (call, label) in names.sorted(by: { $0.key < $1.key }) {
            let p = "\(call)=\(label.replacingOccurrences(of: ";", with: ","))"
            if let last = parts.last, last.count + 1 + p.count <= Messaging.STANDARD { parts[parts.count - 1] = last + ";" + p } else { parts.append(p) }
        }
        return parts
    }

    /// The names in a received TACTICAL message (valid callsigns only).
    public static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for e in text.split(separator: ";") {
            let kv = e.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2, !kv[1].isEmpty, Aprs.isValidCall(kv[0].uppercased()) else { continue }
            out[kv[0].uppercased()] = kv[1]
        }
        return out
    }
}
